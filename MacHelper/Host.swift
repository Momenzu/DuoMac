import AppKit
import Combine
import Network
import IOKit.pwr_mgt

/// Listens for the paired phone, streams the screen, and carries out what the phone asks.
/// All state lives on the main queue.
final class Host: ObservableObject {
    @Published var statusText = "Starting…"
    @Published var connected = false
    @Published var canCapture = CGPreflightScreenCaptureAccess()
    @Published var canControl = AXIsProcessTrusted()
    @Published private(set) var pairing: Pairing
    @Published var keepAwake: Bool {
        didSet { UserDefaults.standard.set(keepAwake, forKey: "keepAwake"); updateAwake() }
    }

    var hasTailscale: Bool { pairing.hosts.contains { Host.isTailscale($0) } }

    private var listener: NWListener?
    private var client: NWConnection?
    private var screen: ScreenSender?
    private let input = InputDriver()
    private let reader = ScreenReader()
    private var cursorTimer: Timer?
    private var checkTimer: Timer?
    private var checks = 0
    private var lastCursor = CGPoint(x: -1, y: -1)
    private var awakeToken: NSObjectProtocol?
    private var lastHeard = Date()
    private var watchTimer: Timer?
    private var watchBusy = false
    private var front = (app: "", window: "", dialog: "")
    private var events: [(at: Date, text: String)] = []

    init() {
        let secret = Vault.load("secret") ?? Pairing.newSecret()
        Vault.save(secret, "secret")
        pairing = Pairing(secret: secret, hosts: Host.addresses(), name: Foundation.Host.current().localizedName ?? "Mac")
        keepAwake = UserDefaults.standard.object(forKey: "keepAwake") as? Bool ?? true
        updateAwake()
        listen()
        checkTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        checkTimer?.tolerance = 0.5
    }

    // MARK: Permissions and pairing

    func askForCapture() {
        if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") }
    }

    func askForControl() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) { openPrivacy(Host.controlPane == "Accessibility" ? "Privacy_Accessibility" : "Privacy") }
    }

    /// Apple has renamed this page twice.
    static var controlPane: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    func resetPairing() {
        let secret = Pairing.newSecret()
        Vault.save(secret, "secret")
        pairing = Pairing(secret: secret, hosts: Host.addresses(), name: pairing.name)
        drop()
        listen()
    }

    private func check() {
        let capture = CGPreflightScreenCaptureAccess(), control = AXIsProcessTrusted()
        if capture != canCapture || control != canControl {
            canCapture = capture
            canControl = control
            sendStatus()
        }
        // Addresses rarely change, so there is no need to look every time.
        checks += 1
        if checks % 8 == 0 {
            let hosts = Host.addresses()
            if hosts != pairing.hosts { pairing.hosts = hosts }
        }
        // The phone pings every 2 seconds. Silence means it is gone, so let go of the mouse.
        if connected, Date().timeIntervalSince(lastHeard) > 10 { drop() }
    }

    private func updateAwake() {
        if let t = awakeToken { ProcessInfo.processInfo.endActivity(t); awakeToken = nil }
        if keepAwake || connected {
            awakeToken = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled, .userInitiated],
                reason: "Your iPhone or iPad may connect")
        }
    }

    // MARK: Connection

    private func listen() {
        listener?.cancel()
        do {
            let l = try NWListener(using: SecureLink.parameters(secret: pairing.secret),
                                   on: NWEndpoint.Port(rawValue: Wire.port)!)
            l.newConnectionHandler = { [weak self] c in self?.consider(c) }
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self, let l, l === self.listener else { return }
                switch state {
                case .ready:
                    if !self.connected { self.statusText = "Ready for your iPhone or iPad" }
                case .failed(let error):
                    self.statusText = "Couldn't listen: \(error.localizedDescription). Retrying."
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        guard let self, self.listener === l else { return }
                        self.listen()
                    }
                default: break
                }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            statusText = "Couldn't start: \(error.localizedDescription)"
        }
    }

    /// `.ready` arrives only after the encrypted handshake proves the caller knows the secret.
    private func consider(_ c: NWConnection) {
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .ready:
                self.awaitHello(c)
            case .failed, .cancelled:
                if c === self.client { self.drop() }
            default: break
            }
        }
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
            guard let c, c !== self?.client else { return }
            c.cancel()
        }
    }

    /// The phone tries several addresses at once and says hello only on the one it keeps.
    private func awaitHello(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: Wire.headerSize, maximumLength: Wire.headerSize) { [weak self] data, _, _, error in
            guard error == nil, let data, let (kind, n) = Wire.parseHeader(data),
                  kind == .client, n > 0, n < 10_000 else { c.cancel(); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body, _, _, error in
                guard let self, error == nil, let body,
                      let m = try? JSONDecoder().decode(ClientMessage.self, from: body),
                      m.kind == .hello else { c.cancel(); return }
                self.accept(c)
                self.handle(m)
            }
        }
    }

    private func accept(_ c: NWConnection) {
        // Tell the other device why, so the two don't keep taking the Mac back from each other.
        if client != nil { send(ServerMessage(.taken)) }
        drop()
        client = c
        connected = true
        lastHeard = Date()
        statusText = "Your device is connected"
        updateAwake()
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("DuoMac" as CFString, kIOPMUserActiveLocal, &id)
        sendStatus()
        receiveHeader(c)

        let s = ScreenSender { [weak self] kind, data, done in
            DispatchQueue.main.async {
                guard let self, self.client === c else { done(); return }
                c.send(content: Wire.frame(kind, data), completion: .contentProcessed { _ in done() })
            }
        }
        s.onError = { [weak self] text in
            DispatchQueue.main.async { self?.say(text, ok: false) }
        }
        screen = s
        s.start()

        lastCursor = CGPoint(x: -1, y: -1)
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            self?.reportCursor()
        }
        events = []
        front = ("", "", "")
        watchTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.watch() }
        watchTimer?.tolerance = 0.3      // lets the Mac save power
    }

    private func drop() {
        cursorTimer?.invalidate()
        cursorTimer = nil
        watchTimer?.invalidate()
        watchTimer = nil
        input.releaseAll()
        reader.rest()
        screen?.stop()
        screen = nil
        let old = client
        client = nil
        old?.cancel()
        if connected {
            connected = false
            statusText = "Ready for your iPhone or iPad"
            updateAwake()
        }
    }

    private func receiveHeader(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: Wire.headerSize, maximumLength: Wire.headerSize) { [weak self] data, _, _, error in
            guard let self, c === self.client else { return }
            guard error == nil, let data, let (kind, n) = Wire.parseHeader(data),
                  kind == .client, n > 0, n < 1_000_000 else { self.drop(); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body, _, _, error in
                guard let self, c === self.client else { return }
                guard error == nil, let body, body.count == n else { self.drop(); return }
                self.lastHeard = Date()
                if let m = try? JSONDecoder().decode(ClientMessage.self, from: body) { self.handle(m) }
                self.receiveHeader(c)
            }
        }
    }

    private func send(_ m: ServerMessage) {
        guard let c = client, let d = try? JSONEncoder().encode(m) else { return }
        c.send(content: Wire.frame(.server, d), completion: .contentProcessed { _ in })
    }

    private func say(_ text: String, ok: Bool = true, kind: ServerMessage.Kind = .result) {
        var m = ServerMessage(kind)
        m.text = text
        m.ok = ok
        send(m)
    }

    private func sendStatus() {
        var m = ServerMessage(.status)
        m.canCapture = canCapture
        m.canControl = canControl
        m.text = pairing.name
        send(m)
    }

    private func reportCursor() {
        let p = input.position, b = input.bounds
        guard p != lastCursor, b.width > 0, b.height > 0 else { return }
        lastCursor = p
        var m = ServerMessage(.cursor)
        m.x = min(1, max(0, (p.x - b.minX) / b.width))
        m.y = min(1, max(0, (p.y - b.minY) / b.height))
        send(m)
    }

    // MARK: What just happened

    private func watch() {
        guard canControl, !watchBusy else { return }
        watchBusy = true
        reader.front { [weak self] app, window, dialog in
            guard let self else { return }
            self.watchBusy = false
            guard self.client != nil, !app.isEmpty else { return }
            let was = self.front
            self.front = (app, window, dialog)
            guard !was.app.isEmpty else { return }
            if !dialog.isEmpty, dialog != was.dialog { self.note("\(app) is asking something: \(dialog)") }
            else if app != was.app { self.note(window.isEmpty ? "\(app) came to the front" : "\(app) came to the front, showing \(window)") }
            else if window != was.window, !window.isEmpty { self.note("\(app) is now showing \(window)") }
        }
    }

    private func note(_ text: String) {
        events.append((Date(), text))
        if events.count > 10 { events.removeFirst() }
    }

    private func recount() {
        let recent = events.filter { Date().timeIntervalSince($0.at) < 300 }.suffix(3).reversed().map(\.text)
        let now = front.app.isEmpty ? "" : "You are in \(front.app)."
        say(recent.isEmpty ? "Nothing new that I noticed. \(now)" : recent.joined(separator: ". Before that, ") + ".", kind: .spoken)
    }

    // MARK: Carrying out requests

    private func handle(_ m: ClientMessage) {
        switch m.kind {
        case .hello:
            sendStatus()
            screen?.setSharp(m.sharp ?? true)
        case .ping: break
        case .keyframe: screen?.forceKeyframe()
        case .quality: screen?.setSharp(m.sharp ?? true)
        case .changes: recount()
        case .open: openApp(m.text ?? "")
        case .web: openPage(m.text ?? "", in: m.key)
        case .describe:
            reader.describe(at: input.position) { [weak self] text in self?.say(text, kind: .spoken) }
        default:
            guard canControl else {
                say("Your Mac hasn't allowed control yet. Open DuoMac Helper on the Mac and follow the step about moving the pointer.", ok: false)
                return
            }
            control(m)
        }
    }

    private func control(_ m: ClientMessage) {
        switch m.kind {
        case .move: input.move(dx: m.dx ?? 0, dy: m.dy ?? 0)
        case .point: input.point(x: m.dx ?? 0.5, y: m.dy ?? 0.5)
        case .button: input.hold(m.down ?? false)
        case .click:
            let count = min(max(m.count ?? 1, 1), 3), right = m.right ?? false
            guard m.careful == true, !right else { input.click(count: count, right: right); return }
            let spot = input.position
            reader.risky(at: spot) { [weak self] name in
                guard let self else { return }
                if let name { self.ask(name, at: spot); return }
                if hypot(self.input.position.x - spot.x, self.input.position.y - spot.y) > 3 { self.input.jump(to: spot) }
                self.input.click(count: count, right: false)
            }
        case .scroll: input.scroll(dx: m.dx ?? 0, dy: m.dy ?? 0)
        case .key: input.key(m.key ?? "", mods: m.mods ?? [])
        case .text: input.type(m.text ?? "")
        case .marks:
            let b = input.bounds
            var area = b
            if let a = m.area, a.count == 4, a.allSatisfy(\.isFinite) {
                area = CGRect(x: b.minX + a[0] * b.width, y: b.minY + a[1] * b.height, width: a[2] * b.width, height: a[3] * b.height).intersection(b)
            }
            reader.clickables(in: area) { [weak self] found in
                var back = ServerMessage(.marks)
                back.marks = found.map { Mark(x: ($0.0.x - b.minX) / b.width, y: ($0.0.y - b.minY) / b.height, name: $0.1) }
                self?.send(back)
            }
        case .page:
            reader.page { [weak self] text in
                var back = ServerMessage(.page)
                back.text = text
                self?.send(back)
            }
        case .erase:
            for _ in 0..<min(max(m.count ?? 0, 0), 2000) { input.key("delete", mods: []) }
        case .press:
            reader.press(m.text ?? "", careful: m.careful ?? false) { [weak self] outcome in
                switch outcome {
                case .pressed(let name): self?.say("Clicked \(name)")
                case .clickAt(let point, let name):
                    self?.input.jump(to: point)
                    self?.input.click(count: 1, right: false)
                    self?.say("Clicked \(name)")
                case .risky(let name): self?.ask(name, at: nil)
                case .missed(let why): self?.say(why, ok: false)
                }
            }
        default: break
        }
    }

    /// Checks with the phone before clicking. Without a place, it was asked for by name.
    private func ask(_ name: String, at spot: CGPoint?) {
        var m = ServerMessage(.confirm)
        m.text = name
        if let spot {
            let b = input.bounds
            m.x = (spot.x - b.minX) / b.width
            m.y = (spot.y - b.minY) / b.height
        }
        send(m)
    }

    private func openPage(_ text: String, in browser: String?) {
        guard let url = Errand.safe(text) else { say("That isn't a web page I can open", ok: false); return }
        let known = ["chrome": "com.google.Chrome", "safari": "com.apple.Safari", "firefox": "org.mozilla.firefox",
                     "edge": "com.microsoft.edgemac", "brave": "com.brave.Browser"]
        let done: (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { self?.say("The page wouldn't open", ok: false) }
        }
        if let browser {
            guard let id = known[browser], let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                say("I couldn't find \(browser.prefix(20)) on your Mac", ok: false)
                return
            }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init(), completionHandler: done)
        } else {
            NSWorkspace.shared.open(url, configuration: .init(), completionHandler: done)
        }
    }

    private func openApp(_ wanted: String) {
        let fm = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var best: (URL, String, Double)?
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                let s = Similarity.labelScore(wanted: wanted, label: name)
                if s > (best?.2 ?? 0) { best = (URL(fileURLWithPath: folder + "/" + item), name, s) }
            }
        }
        if best == nil || best!.2 < 0.6, Similarity.normalize(wanted) == "finder" {
            best = (URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), "Finder", 1)
        }
        guard let (url, name, score) = best, score >= 0.6 else {
            say("I couldn't find an app called \(wanted)", ok: false)
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
            DispatchQueue.main.async {
                self?.say(error == nil ? "Opening \(name)" : "\(name) wouldn't open", ok: error == nil)
            }
        }
    }

    // MARK: Addresses

    static func isTailscale(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
    }

    private static func addresses() -> [String] {
        var found: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var next = list
        while let i = next {
            next = i.pointee.ifa_next
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  i.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  i.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buffer)
                if !ip.hasPrefix("169.254.") { found.append(ip) }
            }
        }
        var name = [CChar](repeating: 0, count: 256)
        if gethostname(&name, name.count) == 0 {
            let h = String(cString: name)
            found.append(h.contains(".") ? h : h + ".local")
        }
        return Array(Set(found)).sorted()
    }
}
