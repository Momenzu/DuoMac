import AppKit
import ApplicationServices

/// Reads what is under the pointer, and finds controls by name, using the Accessibility tree.
final class ScreenReader {
    enum Outcome {
        case pressed(String)
        case clickAt(CGPoint, String)
        case risky(String)          // found, but ask first
        case missed(String)
    }

    private let queue = DispatchQueue(label: "duomac.reader", qos: .userInitiated)
    /// Kept apart, so a frozen app being watched can't hold up a click.
    /// Also apart, so reading something slow can't hold up a click.
    private let checking = DispatchQueue(label: "duomac.check", qos: .userInteractive)
    private let watching = DispatchQueue(label: "duomac.watch", qos: .utility)

    func describe(at p: CGPoint, _ done: @escaping (String) -> Void) {
        queue.async {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 1)
            var hit: AXUIElement?
            var text = "Nothing readable here"
            if AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success, let hit {
                let name = Self.label(hit, withValue: true)
                let role = Self.string(hit, kAXRoleDescriptionAttribute) ?? ""
                let joined = [name, role].filter { !$0.isEmpty }.joined(separator: ", ")
                if !joined.isEmpty { text = String(joined.prefix(400)) }
            }
            DispatchQueue.main.async { done(text) }
        }
    }

    /// The name of what is here, if clicking it could send, buy or delete something.
    func risky(at p: CGPoint, _ done: @escaping (String?) -> Void) {
        checking.async {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.25)
            var hit: AXUIElement?
            var name: String?
            if AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success {
                // The icon or text inside a button is often what's hit, so look a little way up too.
                var e = hit
                for _ in 0..<3 {
                    guard let now = e else { break }
                    if Self.canPress(now) {
                        // Some web buttons keep their name on the text inside them.
                        var l = Self.label(now, withValue: false)
                        if l.isEmpty, let hit { l = Self.label(hit, withValue: true) }
                        if Similarity.isRisky(l) { name = String(l.prefix(80)) }
                        break
                    }
                    e = Self.element(now, kAXParentAttribute)
                }
            }
            DispatchQueue.main.async { done(name) }
        }
    }

    /// What is in front now: the app, its window, and the words in it if it is a small dialog.
    func front(_ done: @escaping (_ app: String, _ window: String, _ dialog: String) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication else { done("", "", ""); return }
        let name = app.localizedName ?? "An app"
        watching.async {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            var title = "", words = ""
            if let w = Self.element(root, kAXFocusedWindowAttribute) {
                title = Self.string(w, kAXTitleAttribute) ?? ""
                let sheet = Self.children(w).first { Self.string($0, kAXRoleAttribute) == kAXSheetRole }
                let kind = Self.string(w, kAXSubroleAttribute)
                let isDialog = kind == kAXDialogSubrole || kind == kAXSystemDialogSubrole
                if let d = sheet ?? (isDialog ? w : nil) {
                    words = Self.children(d).filter { Self.string($0, kAXRoleAttribute) == kAXStaticTextRole }
                        .compactMap { Self.string($0, kAXValueAttribute) }.joined(separator: ". ")
                    if words.isEmpty { words = "No text" }
                }
            }
            DispatchQueue.main.async { done(name, String(title.prefix(120)), String(words.prefix(300))) }
        }
    }

    /// Browsers asked to describe their pages, which costs them some speed.
    private var awake: [AXUIElement] = []

    private func wake(_ browser: AXUIElement) {
        AXUIElementSetAttributeValue(browser, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        if !awake.contains(where: { CFEqual($0, browser) }) { awake.append(browser) }
    }

    /// Lets them go back to normal once nobody is connected.
    func rest() {
        queue.async {
            self.awake.forEach { AXUIElementSetAttributeValue($0, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
            self.awake = []
        }
    }

    private static let textLimit = 6000

    /// The words on the page or in the window in front, without menus and buttons. Chosen text comes first.
    func page(_ done: @escaping (String) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication else { done(""); return }
        let browser = Self.chromium.contains(app.bundleIdentifier ?? "")
        queue.async {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if browser { self.wake(root) }
            var text = ""
            if let f = Self.element(root, kAXFocusedUIElementAttribute), Self.string(f, kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
               let chosen = Self.string(f, kAXSelectedTextAttribute), chosen.count > 2 { text = chosen }
            if text.isEmpty, let w = Self.element(root, kAXFocusedWindowAttribute) {
                text = Self.words(in: w)
                if browser, text.count < 80 {
                    Thread.sleep(forTimeInterval: 0.8)
                    text = Self.words(in: w)
                }
            }
            DispatchQueue.main.async { done(String(text.prefix(Self.textLimit))) }
        }
    }

    private static func words(in window: AXUIElement) -> String {
        let deadline = Date().addingTimeInterval(3)
        // The main part of a web page if it says which part that is, or the whole page, or the window.
        var page: AXUIElement?, main: AXUIElement?
        var todo = [window]
        var i = 0
        while i < todo.count, i < 2500, main == nil, Date() < deadline {
            let e = todo[i]
            i += 1
            let role = string(e, kAXRoleAttribute), kind = string(e, kAXSubroleAttribute)
            if page == nil, role == "AXWebArea" { page = e; todo = [e]; i = 0; continue }
            if page != nil, kind == "AXLandmarkMain" || kind == "AXDocumentArticle" { main = e }
            todo.append(contentsOf: children(e))
        }
        var found = PageText(limit: textLimit)
        gather(main ?? page ?? window, into: &found, depth: 0, until: deadline)
        // Some pages mark an almost empty part as the main one.
        if main != nil, found.text.count < 200, let page {
            found = PageText(limit: textLimit)
            gather(page, into: &found, depth: 0, until: deadline)
        }
        return found.text
    }

    private static let skipped: Set<String> = [kAXButtonRole, kAXMenuBarRole, kAXMenuRole, kAXMenuButtonRole, kAXPopUpButtonRole,
                                               kAXToolbarRole, kAXScrollBarRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXTabGroupRole]
    private static let skippedKinds: Set<String> = ["AXLandmarkNavigation", "AXLandmarkBanner", "AXLandmarkContentInfo", "AXLandmarkSearch",
                                                    "AXLandmarkComplementary", kAXSecureTextFieldSubrole]

    private static func gather(_ e: AXUIElement, into out: inout PageText, depth: Int, until deadline: Date) {
        guard depth < 60, !out.full, Date() < deadline else { return }
        let role = string(e, kAXRoleAttribute) ?? ""
        if skipped.contains(role) || skippedKinds.contains(string(e, kAXSubroleAttribute) ?? "") { return }
        if role == kAXStaticTextRole { out.add(string(e, kAXValueAttribute) ?? string(e, kAXTitleAttribute) ?? ""); return }
        if role == kAXTextAreaRole || role == kAXTextFieldRole { out.end(); out.add(string(e, kAXValueAttribute) ?? ""); out.end(); return }
        // Words inside a sentence, such as a link, belong to it. Anything else starts a new paragraph.
        let inline = role == "AXLink"
        if !inline { out.end() }
        for c in children(e) { gather(c, into: &out, depth: depth + 1, until: deadline) }
        if !inline { out.end() }
    }

    private static let chromium: Set<String> = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser"]
    private static let clickable: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXPopUpButtonRole, kAXCheckBoxRole]

    /// Everything in this part of the screen that can be clicked, in reading order.
    func clickables(in area: CGRect, _ done: @escaping ([(CGPoint, String)]) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication else { done([]); return }
        let browser = Self.chromium.contains(app.bundleIdentifier ?? "")
        queue.async {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            // These browsers only describe a page once asked to, and then need a moment.
            if browser { self.wake(root) }
            var found = Self.clickables(root, in: area)
            if browser, found.count < 12 {
                Thread.sleep(forTimeInterval: 0.7)
                found = Self.clickables(root, in: area)
            }
            DispatchQueue.main.async { done(found) }
        }
    }

    private static func clickables(_ root: AXUIElement, in area: CGRect) -> [(CGPoint, String)] {
        var todo: [(AXUIElement, CGRect)] = []
        if let w = element(root, kAXFocusedWindowAttribute) { todo.append((w, area)) }
        if let m = element(root, kAXMenuBarAttribute) { todo.append((m, area)) }
        var found: [(CGPoint, String)] = []
        let deadline = Date().addingTimeInterval(2)
        var i = 0
        while i < todo.count, i < 5000, found.count < Mark.most * 3, Date() < deadline {
            let (e, clip) = todo[i]
            i += 1
            let role = string(e, kAXRoleAttribute) ?? ""
            var inside = clip
            if let f = frame(e), f.width > 0, f.height > 0 {
                let seen = f.intersection(clip)
                if seen.isNull || seen.width < 4 || seen.height < 4 { continue }      // scrolled or moved out of view
                if role == kAXScrollAreaRole || role == "AXWebArea" { inside = seen }
                let whole = f.width * f.height > area.width * area.height * 0.5      // a page, not a button
                if !whole, canPress(e) || clickable.contains(role) {
                    let p = CGPoint(x: seen.midX, y: seen.midY)
                    if !found.contains(where: { hypot($0.0.x - p.x, $0.0.y - p.y) < 14 }) {
                        found.append((p, String(label(e, withValue: false).prefix(60))))
                    }
                }
            }
            if role != kAXMenuItemRole || i < 400 { todo.append(contentsOf: children(e).map { ($0, inside) }) }
        }
        let row = { (p: CGPoint) in (p.y / 24).rounded() }
        return Array(found.sorted { row($0.0) != row($1.0) ? row($0.0) < row($1.0) : $0.0.x < $1.0.x }.prefix(Mark.most))
    }

    func press(_ wanted: String, careful: Bool, _ done: @escaping (Outcome) -> Void) {
        let app = NSWorkspace.shared.frontmostApplication
        queue.async {
            let outcome = Self.find(wanted, in: app, careful: careful)
            DispatchQueue.main.async { done(outcome) }
        }
    }

    private static func find(_ wanted: String, in app: NSRunningApplication?, careful: Bool) -> Outcome {
        guard let app else { return .missed("No app is in front") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        // Asks Electron-based apps to expose their controls.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var queue: [AXUIElement] = []
        if let w = element(root, kAXFocusedWindowAttribute) { queue.append(w) }
        if let m = element(root, kAXMenuBarAttribute) { queue.append(m) }
        if queue.isEmpty { queue = children(root) }

        var best: (AXUIElement, String, Double)?
        let deadline = Date().addingTimeInterval(2.5)
        var i = 0
        while i < queue.count, i < 6000, Date() < deadline {
            let e = queue[i]
            i += 1
            let name = label(e, withValue: string(e, kAXRoleAttribute) == kAXStaticTextRole)
            if !name.isEmpty {
                var s = Similarity.labelScore(wanted: wanted, label: name)
                if s > 0.6, !canPress(e) { s -= 0.05 }
                if s > (best?.2 ?? 0) { best = (e, name, s) }
                if s >= 1 { break }
            }
            queue.append(contentsOf: children(e))
        }
        guard let (e, name, score) = best, score >= 0.7 else {
            return .missed("I couldn't find \(wanted)")
        }
        let short = String(name.prefix(80))
        if Similarity.isRisky(name) {
            if careful { return .risky(short) }
            // Long names are shortened when asking, so the short one counts as a match.
            let w = Similarity.normalize(wanted)
            if w != Similarity.normalize(name), w != Similarity.normalize(short) {
                return .missed("Did you mean \(short)? Say click \(short) to confirm.")
            }
        }
        if canPress(e), AXUIElementPerformAction(e, kAXPressAction as CFString) == .success {
            return .pressed(short)
        }
        if let f = frame(e), f.width > 0, f.height > 0 {
            return .clickAt(CGPoint(x: f.midX, y: f.midY), short)
        }
        return .missed("I found \(short) but couldn't click it")
    }

    // MARK: Accessibility helpers

    private static func value(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ a: String) -> String? {
        guard let s = value(e, a) as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func element(_ e: AXUIElement, _ a: String) -> AXUIElement? {
        guard let v = value(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        value(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    /// Never reads out what is in a password field.
    private static func label(_ e: AXUIElement, withValue: Bool) -> String {
        if let s = string(e, kAXTitleAttribute) ?? string(e, kAXDescriptionAttribute) { return s }
        if withValue, string(e, kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
           let s = string(e, kAXValueAttribute) { return s }
        return string(e, kAXHelpAttribute) ?? ""
    }

    private static func canPress(_ e: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(e, &names) == .success else { return false }
        return (names as? [String])?.contains(kAXPressAction) ?? false
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
