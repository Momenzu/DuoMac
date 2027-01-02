import AVFoundation
import Combine
import Network
import CoreMedia

/// The encrypted connection to the Mac: sends input, receives video and messages.
final class MacLink: ObservableObject {
    enum Phase { case idle, connecting, connected, taken }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var pairing: Pairing?
    @Published private(set) var aspect = 1.6
    @Published private(set) var hasPicture = false

    let layer = AVSampleBufferDisplayLayer()
    var onMessage: ((ServerMessage) -> Void)?
    var sharp = true

    private let queue = DispatchQueue(label: "duomac.link", qos: .userInteractive)
    // Below: touched only on `queue`.
    private var attempts: [NWConnection] = []
    private var live: NWConnection?
    private var target: Pairing?
    private var wanted = false
    private var round = 0
    private var format: CMVideoFormatDescription?
    private var pings: DispatchSourceTimer?
    private var announced = false     // the app knows there is a picture

    init() {
        layer.videoGravity = .resize
        if let d = Vault.load("pairing") { pairing = try? JSONDecoder().decode(Pairing.self, from: d) }
    }

    func setPairing(_ p: Pairing?) {
        disconnect()
        pairing = p
        Vault.save(p.flatMap { try? JSONEncoder().encode($0) }, "pairing")
        if p != nil { connect() }
    }

    func connect() {
        guard let pairing else { return }
        queue.async {
            guard !self.wanted else { return }
            self.target = pairing
            self.wanted = true
            self.dial()
        }
    }

    func disconnect() {
        queue.async {
            self.wanted = false
            self.closeAll()
            self.show(.idle)
        }
    }

    /// Called for everything the person does. Checks the app makes by itself don't count.
    var onUse: (() -> Void)?

    func send(_ m: ClientMessage) {
        if ![.describe, .ping, .quality, .keyframe].contains(m.kind) { onUse?() }
        #if targetEnvironment(simulator)
        if pairing == nil { pretend(m); return }
        #endif
        queue.async { self.write(m) }
    }

    #if targetEnvironment(simulator)
    /// Simulator only: answers the way a Mac would, so every feature can be tried without one.
    private func pretend(_ m: ClientMessage) {
        var back = ServerMessage(.spoken)
        switch m.kind {
        case .click where m.careful == true && m.right != true:
            back = ServerMessage(.confirm)
            back.text = "Send"
            back.x = 0.6
            back.y = 0.6
        case .click where m.right != true: back.text = "Practice Mac: clicked"
        case .press: back.text = "Practice Mac: clicked \(m.text ?? "")"
        case .open: back.text = "Practice Mac: opened \(m.text ?? "")"
        case .changes: back.text = "Practice Mac: Mail is asking something: Save this draft?"
        case .web: back.text = "Practice Mac: \(m.key ?? "browser") \(m.text ?? "")"
        case .marks:
            back = ServerMessage(.marks)
            let a = m.area ?? [0, 0, 1, 1]
            back.marks = (0..<12).map { Mark(x: a[0] + a[2] * (0.15 + 0.23 * Double($0 % 4)), y: a[1] + a[3] * (0.3 + 0.25 * Double($0 / 4)), name: "Button \($0 + 1)") }
        case .page:
            back = ServerMessage(.page)
            back.text = """
                Garden club meeting moved
                Hi everyone. Because of the storm, our meeting on Tuesday is now on Thursday, January 14 at 3 in the afternoon.
                We will still meet at the library, but in the small room upstairs. There is a lift next to the front desk.
                Please bring 5 dollars for seeds, and tell Maria by Monday if you need a ride.
                """
        default: return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.onMessage?(back) }
    }
    #endif

    // MARK: Connecting

    private func show(_ p: Phase) {
        DispatchQueue.main.async {
            self.phase = p
            if p != .connected { self.hasPicture = false }
        }
    }

    private func closeAll() {
        round += 1
        pings?.cancel()
        pings = nil
        let old = attempts + [live].compactMap { $0 }
        attempts = []
        live = nil
        format = nil
        announced = false
        old.forEach { $0.cancel() }
        layer.sampleBufferRenderer.flush()
    }

    /// Tries every known address at once and keeps whichever answers first.
    private func dial() {
        guard wanted, let target else { return }
        closeAll()
        show(.connecting)
        let mine = round
        for host in target.hosts {
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: Wire.port)!,
                                 using: SecureLink.parameters(secret: target.secret))
            attempts.append(c)
            c.stateUpdateHandler = { [weak self, weak c] state in
                guard let self, let c, self.round == mine else { return }
                switch state {
                case .ready:
                    if self.live == nil { self.adopt(c) }
                case .failed, .cancelled:
                    if c === self.live { self.dial() }
                default: break
                }
            }
            c.start(queue: queue)
        }
        queue.asyncAfter(deadline: .now() + 9) { [weak self] in
            guard let self, self.round == mine, self.live == nil, self.wanted else { return }
            self.dial()
        }
    }

    private func adopt(_ c: NWConnection) {
        live = c
        attempts.filter { $0 !== c }.forEach { $0.cancel() }
        attempts = []
        var hello = ClientMessage(.hello)
        hello.sharp = sharp
        write(hello)
        receive(c)
        show(.connected)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.write(ClientMessage(.ping)) }
        t.resume()
        pings = t
    }

    private func write(_ m: ClientMessage) {
        guard let live, let d = try? JSONEncoder().encode(m) else { return }
        live.send(content: Wire.frame(.client, d), completion: .contentProcessed { _ in })
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: Wire.headerSize, maximumLength: Wire.headerSize) { [weak self] data, _, _, error in
            guard let self, c === self.live else { return }
            guard error == nil, let data, let (kind, n) = Wire.parseHeader(data), n > 0 else { self.dial(); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body, _, _, error in
                guard let self, c === self.live else { return }
                guard error == nil, let body, body.count == n else { self.dial(); return }
                self.take(kind, body)
                self.receive(c)
            }
        }
    }

    private func take(_ kind: FrameKind, _ body: Data) {
        switch kind {
        case .videoFormat: setFormat(Wire.unpackSets(body))
        case .videoFrame: showFrame(body)
        case .server:
            if let m = try? JSONDecoder().decode(ServerMessage.self, from: body) {
                if m.kind == .taken {      // another device has the Mac; wait to be asked
                    wanted = false
                    closeAll()
                    show(.taken)
                }
                DispatchQueue.main.async { self.onMessage?(m) }
            }
        case .client: break
        }
    }

    // MARK: Video

    private func setFormat(_ sets: [Data]) {
        guard !sets.isEmpty else { return }
        let copies = sets.map { s -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: s.count)
            s.copyBytes(to: p, count: s.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        var f: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
            allocator: nil, parameterSetCount: sets.count,
            parameterSetPointers: copies.map { UnsafePointer($0) }, parameterSetSizes: sets.map(\.count),
            nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &f)
        guard status == noErr, let f else { write(ClientMessage(.keyframe)); return }
        format = f
        let d = CMVideoFormatDescriptionGetDimensions(f)
        if d.height > 0 {
            let a = Double(d.width) / Double(d.height)
            DispatchQueue.main.async { self.aspect = a }
        }
    }

    private func showFrame(_ body: Data) {
        guard let format, body.count > 1 else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            if body.first != 1 { write(ClientMessage(.keyframe)); return }
        }
        let n = body.count - 1
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: n, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: n, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block else { return }
        let copied = body.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress! + 1, blockBuffer: block, offsetIntoDestination: 0, dataLength: n)
        }
        guard copied == noErr else { return }
        var sample: CMSampleBuffer?
        var size = n
        guard CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return }
        showNow(sample)
        if !announced {
            announced = true
            DispatchQueue.main.async { self.hasPicture = true }
        }
    }

    /// Simulator only: a made-up page, sent through the real video layer so the filters can be checked.
    func showDemo() {
        #if targetEnvironment(simulator)
        let w = 1600, h = 1000
        var made: CVPixelBuffer?
        let wants = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                     kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as [String: Any]
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, wants as CFDictionary, &made) == kCVReturnSuccess, let made else { return }
        CVPixelBufferLockBaseAddress(made, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(made), width: w, height: h, bitsPerComponent: 8,
                             bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            func box(_ r: Double, _ g: Double, _ b: Double, _ rect: CGRect) {
                c.setFillColor(red: r, green: g, blue: b, alpha: 1)
                c.fill(rect)
            }
            box(0.25, 0.5, 0.75, CGRect(x: 0, y: 0, width: w, height: h))
            box(1, 1, 1, CGRect(x: 200, y: 120, width: 1200, height: 760))
            box(0.9, 0.9, 0.9, CGRect(x: 200, y: 820, width: 1200, height: 60))
            for i in 0..<10 { box(0.1, 0.1, 0.1, CGRect(x: 260, y: 200 + i * 60, width: 500 + (i * 137) % 500, height: 22)) }
            box(0.2, 0.45, 1, CGRect(x: 1180, y: 150, width: 180, height: 60))
        }
        CVPixelBufferUnlockBaseAddress(made, [])
        var f: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: made, formatDescriptionOut: &f)
        guard let f else { return }
        var time = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: made, formatDescription: f,
                                                 sampleTiming: &time, sampleBufferOut: &sample)
        if let sample { showNow(sample) }
        #endif
    }

    private func showNow(_ sample: CMSampleBuffer) {
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        layer.sampleBufferRenderer.enqueue(sample)
    }
}
