import SwiftUI

/// The lower half: a MacBook-style keyboard and trackpad, or one of them made larger, or voice.
struct ControlPane: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    @ObservedObject var prefs: Prefs
    let look: Look
    /// Half-folded. Otherwise the Mac's picture is the trackpad, and the keys get that room.
    let folded: Bool
    let closed: Bool
    let big: Bool
    @State private var settings = false
    @State private var fixing = false

    var body: some View {
        GeometryReader { proxy in
            // An upright iPad has height to spare, so its buttons go on top and the keys get the full width.
            if proxy.size.width > 560 && !(big && proxy.size.height > proxy.size.width * 0.5) {
                HStack(spacing: 6) {
                    if folded {
                        VStack(spacing: 6) { panels; extras }.frame(width: 96)
                    } else {
                        // Two columns, so every icon stays tall enough to see and hit.
                        HStack(spacing: 6) {
                            VStack(spacing: 6) { panels }
                            VStack(spacing: 6) { extras }
                        }
                        .frame(width: big ? 200 : 156)
                    }
                    pane
                }
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 6) { panels; extras }.frame(height: big ? 92 : 56)
                    pane
                }
            }
        }
        .padding(6)
        .sheet(isPresented: $settings) { SettingsView(app: app, voice: voice, prefs: prefs, look: look) }
        .sheet(isPresented: $fixing) { FixView(app: app, voice: voice, look: look) }
    }

    @ViewBuilder private var panels: some View {
        // Closed, there is only room for the big keys.
        if !closed { tab("mac", folded ? "MacBook" : "Full keyboard", "laptopcomputer") }
        tab("keys", "Big keys", "keyboard")
        tab("cuts", "Shortcuts", "command")
        if folded { tab("pad", "Trackpad", "rectangle.and.hand.point.up.left") }
        tab("talk", "Talk", "mic.fill")
    }

    @ViewBuilder private var extras: some View {
        if !folded {
            Button { app.rightClick() } label: { icon("contextualmenu.and.cursorarrow", false) }
                .accessibilityLabel("Right click")
            // Closed, Drag is on the Shortcuts panel instead, so these don't get too narrow.
            if !closed {
                Button { app.grab() } label: { icon(app.dragging ? "arrow.down.to.line" : "hand.draw.fill", app.dragging) }
                    .accessibilityLabel(app.dragging ? "Drop" : "Drag")
            }
        }
        Button { settings = true } label: { icon("gearshape.fill", false) }
            .accessibilityLabel("Settings")
        if !folded {
            Button { app.showControls(false) } label: { icon("arrow.up.left.and.arrow.down.right", false) }
                .accessibilityLabel("Full screen")
        }
    }

    private func tab(_ id: String, _ name: String, _ image: String) -> some View {
        Button { prefs.pane = id } label: { icon(image, shown == id) }
            .accessibilityLabel(name)
            .accessibilityAddTraits(shown == id ? .isSelected : [])
    }

    private func icon(_ name: String, _ on: Bool) -> some View {
        Image(systemName: name).font(.system(size: big ? 48 : 30, weight: .bold))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(on ? look.onAccent : look.ink)
    }

    /// Your chosen panel, or the nearest one that suits how the phone is held.
    private var shown: String {
        if closed { return ["talk", "cuts"].contains(prefs.pane) ? prefs.pane : "keys" }
        if !folded, prefs.pane == "pad" { return "mac" }
        return prefs.pane
    }

    @ViewBuilder private var pane: some View {
        switch shown {
        case "keys": Keyboard(app: app, look: look, compact: true)
        case "pad":
            HStack(spacing: 6) {
                Trackpad(app: app, speed: prefs.pointerSpeed, look: look)
                clickColumn.frame(width: 150)
            }
        case "talk": talk
        case "cuts": ShortcutsPane(app: app, look: look, short: closed)
        case _ where !folded: Keyboard(app: app, look: look, compact: false)
        default:
            GeometryReader { proxy in
                VStack(spacing: 6) {
                    Keyboard(app: app, look: look, compact: false).frame(height: proxy.size.height * 0.64)
                    HStack(spacing: 6) {
                        VStack(spacing: 6) {
                            small("Click") { app.click() }
                            small("Right click") { app.rightClick() }
                        }
                        Trackpad(app: app, speed: prefs.pointerSpeed, look: look)
                        small(voice.listening ? "Listening" : "Talk", on: voice.listening) { app.toggleListening() }
                    }
                }
            }
        }
    }

    private func small(_ t: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 24, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: 110).frame(maxHeight: .infinity)
                .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(on ? look.onAccent : look.ink)
        }
    }

    private var clickColumn: some View {
        VStack(spacing: 6) {
            wide("Click") { app.click() }
            wide("Right click") { app.rightClick() }
            wide(app.dragging ? "Drop" : "Drag", on: app.dragging) { app.grab() }
            HStack(spacing: 6) {
                wide("−") { app.zoom(false) }.accessibilityLabel("Zoom out")
                wide("+") { app.zoom(true) }.accessibilityLabel("Zoom in")
            }
        }
    }

    private var talk: some View {
        VStack(spacing: 6) {
            wide(!voice.listening ? "Start listening" : voice.hearing ? "Hearing you" : "Listening. Tap to stop",
                 on: voice.listening) { app.toggleListening() }
            Text(app.heard.isEmpty ? "Try: click, open Safari, scroll down, read this" : "Heard: \(app.heard)")
                .font(.system(size: 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                wide("That's wrong") { voice.stop(); fixing = true }.disabled(app.heard.isEmpty)
                wide(app.dictating ? "Stop typing" : "Type for me", on: app.dictating) {
                    app.run(app.dictating ? "stop typing" : "start typing", dictating: false)
                }
                wide(app.headOn ? "Head off" : "Head pointer", on: app.headOn) { app.setHead(!app.headOn) }
            }
        }
    }

    private func wide(_ t: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(on ? look.onAccent : look.ink)
        }
    }
}

struct Keyboard: View {
    @ObservedObject var app: Controller
    let look: Look
    /// Compact drops the least-used keys so the rest are larger.
    let compact: Bool
    @State private var symbols = false

    private struct Key: Identifiable {
        let id: String
        let label: String
        let shifted: String
        let weight: Double
        let mod: Bool
    }

    private static func k(_ id: String, _ label: String? = nil, _ shifted: String? = nil,
                          _ weight: Double = 1, mod: Bool = false) -> Key {
        let l = label ?? id.uppercased()
        return Key(id: id, label: l, shifted: shifted ?? l, weight: weight, mod: mod)
    }

    private static let numbers: [Key] = zip("1234567890", "!@#$%^&*()").map { k(String($0), String($0), String($1)) }
    private static func letters(_ s: String) -> [Key] { s.map { k(String($0)) } }

    // Built one row at a time so the compiler doesn't struggle with one huge expression.
    private static func row(_ before: [Key], _ middle: [Key], _ after: [Key]) -> [Key] {
        var r = before
        r.append(contentsOf: middle)
        r.append(contentsOf: after)
        return r
    }

    private static let full: [[Key]] = {
        var r: [[Key]] = []
        r.append(row([k("esc", "esc", nil, 1.2)], numbers,
                     [k("-", "-", "_"), k("=", "=", "+"), k("delete", "⌫", nil, 1.5)]))
        r.append(row([k("tab", "tab", nil, 1.5)], letters("qwertyuiop"),
                     [k("[", "[", "{"), k("]", "]", "}"), k("\\", "\\", "|")]))
        r.append(row([k("`", "`", "~")], letters("asdfghjkl"),
                     [k(";", ";", ":"), k("'", "'", "\""), k("return", "return", nil, 2)]))
        r.append(row([k("shift", "shift", nil, 2, mod: true)], letters("zxcvbnm"),
                     [k(",", ",", "<"), k(".", ".", ">"), k("/", "/", "?"), k("up", "▲")]))
        r.append([k("ctrl", "ctrl", nil, 1.2, mod: true), k("opt", "opt", nil, 1.2, mod: true),
                  k("cmd", "⌘", nil, 1.4, mod: true), k("space", "space", nil, 5),
                  k("left", "◀"), k("down", "▼"), k("right", "▶")])
        return r
    }()

    /// Four rows rather than five, so every key is taller. Numbers and symbols are one tap away.
    private static let large: [[Key]] = {
        var r: [[Key]] = []
        r.append(letters("qwertyuiop"))
        r.append(row([], letters("asdfghjkl"), [k("delete", "⌫")]))
        r.append(row([k("shift", "⇧", nil, 1, mod: true)], letters("zxcvbnm"), [k(".", ".", ">"), k("return", "⏎")]))
        r.append([k("page", "123", nil, 1.4), k("cmd", "⌘", nil, 1.2, mod: true), k("space", "space", nil, 3.2),
                  k("left", "◀"), k("up", "▲"), k("down", "▼"), k("right", "▶")])
        return r
    }()

    private static let largeSymbols: [[Key]] = {
        var r: [[Key]] = []
        r.append(numbers)
        r.append([k("-", "-", "_"), k("=", "=", "+"), k("[", "[", "{"), k("]", "]", "}"), k("\\", "\\", "|"),
                  k(";", ";", ":"), k("'", "'", "\""), k("delete", "⌫")])
        r.append([k("shift", "⇧", nil, 1, mod: true), k("`", "`", "~"), k(",", ",", "<"), k("/", "/", "?"),
                  k("tab", "tab", nil, 1.3), k("esc", "esc", nil, 1.3), k("return", "⏎")])
        r.append([k("page", "ABC", nil, 1.4), k("ctrl", "ctrl", nil, 1.2, mod: true), k("opt", "opt", nil, 1.2, mod: true),
                  k("cmd", "⌘", nil, 1.2, mod: true), k("space", "space", nil, 2.4), k("up", "▲"), k("down", "▼")])
        return r
    }()

    var body: some View {
        GeometryReader { proxy in
            let rows = !compact ? Self.full : symbols ? Self.largeSymbols : Self.large
            let gap = 4.0
            let height = max(1, (proxy.size.height - gap * Double(rows.count - 1)) / Double(rows.count))
            VStack(spacing: gap) {
                ForEach(rows.indices, id: \.self) { r in
                    let total = rows[r].reduce(0) { $0 + $1.weight }
                    let unit = max(1, (proxy.size.width - gap * Double(rows[r].count - 1)) / total)
                    HStack(spacing: gap) {
                        ForEach(rows[r]) { key in cap(key, unit * key.weight, height) }
                    }
                }
            }
        }
    }

    private func cap(_ key: Key, _ w: Double, _ h: Double) -> some View {
        let on = key.mod && app.mods.contains(key.id)
        let text = app.mods.contains("shift") ? key.shifted : key.label
        let size = min(h * 0.72, text.count == 1 ? w * 0.75 : w * 1.5 / Double(text.count))
        return Button {
            if key.id == "page" { symbols.toggle() }
            else if key.mod { app.toggle(mod: key.id) }
            else { app.press(key.id) }
        } label: {
            Text(text)
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: w, height: h)
                .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(on ? look.onAccent : look.ink)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.id == "page" ? (symbols ? "letters" : "numbers and symbols") : key.id)
        .accessibilityAddTraits(on ? [.isKeyboardKey, .isSelected] : .isKeyboardKey)
    }
}

/// Light touch only: slide to move, tap to click, two fingers to scroll or right-click, pinch to zoom.
struct Trackpad: View {
    let app: Controller
    let speed: Double
    let look: Look

    var body: some View {
        Surface(app: app, speed: speed)
            .background(look.key, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(look.ink, lineWidth: 3))
            .accessibilityElement()
            .accessibilityLabel("Trackpad")
            .accessibilityAddTraits(.allowsDirectInteraction)
    }

    private struct Surface: UIViewRepresentable {
        let app: Controller
        let speed: Double

        func makeCoordinator() -> PadHandler { PadHandler(app) }

        func makeUIView(context: Context) -> UIView {
            let v = UIView(), c = context.coordinator
            v.isMultipleTouchEnabled = true
            v.backgroundColor = .clear
            let move = UIPanGestureRecognizer(target: c, action: #selector(PadHandler.move))
            move.maximumNumberOfTouches = 1
            let scroll = UIPanGestureRecognizer(target: c, action: #selector(PadHandler.scroll))
            scroll.minimumNumberOfTouches = 2
            scroll.maximumNumberOfTouches = 2
            let tap = UITapGestureRecognizer(target: c, action: #selector(PadHandler.tap))
            let two = UITapGestureRecognizer(target: c, action: #selector(PadHandler.twoTap))
            two.numberOfTouchesRequired = 2
            let pinch = UIPinchGestureRecognizer(target: c, action: #selector(PadHandler.pinch))
            let hold = UILongPressGestureRecognizer(target: c, action: #selector(PadHandler.hold))
            hold.minimumPressDuration = 0.6
            tap.require(toFail: hold)
            let all: [UIGestureRecognizer] = [move, scroll, tap, two, pinch, hold]
            all.forEach { v.addGestureRecognizer($0) }
            return v
        }

        func updateUIView(_ v: UIView, context: Context) { context.coordinator.speed = speed }
    }

    final class PadHandler: NSObject {
        let app: Controller
        var speed = 1.6
        init(_ app: Controller) { self.app = app }

        @objc func move(_ g: UIPanGestureRecognizer) {
            let d = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            let dx = Double(d.x), dy = Double(d.y)
            let boost = speed * (1 + min(hypot(dx, dy) / 12, 2))
            app.move(dx * boost, dy * boost)
        }

        @objc func scroll(_ g: UIPanGestureRecognizer) {
            let d = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            app.scroll(Double(d.x) * 3, Double(d.y) * 3)
        }

        @objc func tap(_ g: UITapGestureRecognizer) { app.click() }
        @objc func twoTap(_ g: UITapGestureRecognizer) { app.rightClick() }
        @objc func hold(_ g: UILongPressGestureRecognizer) { if g.state == .began { app.rightClick() } }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            app.prefs.zoom = min(12, max(1, app.prefs.zoom * g.scale))
            g.scale = 1
        }
    }
}
