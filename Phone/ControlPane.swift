import SwiftUI

/// The keys, shortcuts or voice. The Mac's picture is the trackpad: slide on it, tap it.
struct ControlPane: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    @ObservedObject var prefs: Prefs
    let look: Look
    /// Half-folded, the controls always have their own half, so there is no full-screen button.
    let folded: Bool
    let closed: Bool
    /// Buttons on the right, for right-handed use.
    let right: Bool
    let big: Bool
    @State private var settings = false
    @State private var fixing = false
    @State private var wasListening = false
    @State private var asking = false

    var body: some View {
        GeometryReader { proxy in
            // An upright iPad has height to spare, so its buttons go on top and the keys get the full width.
            if proxy.size.width > 560 && !(big && proxy.size.height > proxy.size.width * 0.5) {
                HStack(spacing: 6) {
                    if !right { columns }
                    pane
                    if right { columns }
                }
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 6) { panels; extras }.frame(height: big ? 92 : 56)
                    pane
                }
            }
        }
        .padding(6)
        .buttonStyle(TouchStyle(app: app))
        .sheet(isPresented: $settings) { SettingsView(app: app, voice: voice, prefs: prefs, look: look) }
        .sheet(isPresented: $fixing) { FixView(app: app, voice: voice, look: look, resume: wasListening).presentationSizing(.page) }
        .sheet(isPresented: $asking) { RequestView(app: app, look: look).presentationSizing(.page) }
    }

    /// Two columns, so every icon stays tall enough to see and hit.
    private var columns: some View {
        HStack(spacing: 6) {
            VStack(spacing: 6) { panels }
            VStack(spacing: 6) { extras }
        }
        .frame(width: big ? 200 : 132)
    }

    @ViewBuilder private var panels: some View {
        // Closed, there is only room for the big keys.
        if !closed { tab("mac", "Full keyboard", "laptopcomputer") }
        tab("keys", "Big keys", "keyboard")
        tab("cuts", "Shortcuts", "command")
        // My phrases opens from Talk, so its button stays lit there too.
        Button { if app.accepts("talk") { prefs.pane = "talk" } } label: { icon("mic.fill", shown == "talk" || shown == "phrases") }
            .accessibilityLabel("Talk")
            .accessibilityAddTraits(shown == "talk" ? .isSelected : [])
    }

    @ViewBuilder private var extras: some View {
        Button { if app.accepts("right") { app.rightClick() } } label: { icon("contextualmenu.and.cursorarrow", false) }
            .accessibilityLabel("Right click")
        // Closed, Drag is on the Shortcuts panel instead, so these don't get too narrow.
        if !closed {
            Button { if app.accepts("drag") { app.grab() } } label: { icon(app.dragging ? "arrow.down.to.line" : "hand.draw.fill", app.dragging) }
                .accessibilityLabel(app.dragging ? "Drop" : "Drag")
        }
        Button { if app.accepts("settings") { settings = true } } label: { icon("gearshape.fill", false) }
            .accessibilityLabel("Settings")
        if !folded {
            Button { if app.accepts("full") { app.showControls(false) } } label: { icon("arrow.up.left.and.arrow.down.right", false) }
                .accessibilityLabel("Full screen")
        }
    }

    private func tab(_ id: String, _ name: String, _ image: String) -> some View {
        Button { if app.accepts(id) { prefs.pane = id } } label: { icon(image, shown == id) }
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
        if closed { return ["talk", "cuts", "phrases"].contains(prefs.pane) ? prefs.pane : "keys" }
        return prefs.pane
    }

    @ViewBuilder private var pane: some View {
        switch shown {
        case "keys": Keyboard(app: app, look: look, compact: true)
        case "talk": talk
        case "phrases": PhrasesPane(app: app, prefs: prefs, look: look, big: big)
        case "cuts": ShortcutsPane(app: app, look: look, short: closed)
        default: Keyboard(app: app, look: look, compact: false)
        }
    }

    private var talk: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                wide(!voice.listening ? "Start listening" : voice.hearing ? "Hearing you" : "Listening. Tap to stop",
                     on: voice.listening) { app.toggleListening() }
                wide("Write a request") { asking = true }
                wide("My phrases") { prefs.pane = "phrases" }
            }
            Text(app.heard.isEmpty ? "Try: show numbers, open Safari, or find a teddy bear on Amazon" : "Heard: \(app.heard)")
                .font(.system(size: big ? 36 : 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                wide("That's wrong") { wasListening = voice.listening; voice.stop(); fixing = true }.disabled(app.heard.isEmpty)
                wide(app.dictating ? "Stop typing" : "Type for me", on: app.dictating) {
                    app.run(app.dictating ? "stop typing" : "start typing", dictating: false)
                }
                wide(app.headOn ? "Head off" : "Head pointer", on: app.headOn) { app.setHead(!app.headOn) }
                // Only once somebody has been chosen.
                if prefs.helpReady { wide("Get help") { app.callForHelp() } }
            }
        }
    }

    private func wide(_ t: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { if app.accepts(t) { act() } } label: {
            Text(t).font(.system(size: big ? 42 : 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5)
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
        let size = min(h * 0.82, text.count == 1 ? w * 0.9 : w * 1.6 / Double(text.count))
        return Button {
            guard app.accepts(key.id) else { return }
            if key.id == "page" { symbols.toggle() }
            else if key.mod { app.toggle(mod: key.id) }
            else { app.press(key.id) }
        } label: {
            Text(text)
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: w, height: h)
        }
        .buttonStyle(KeyStyle(app: app, look: look, on: on))
        .accessibilityLabel(key.id == "page" ? (symbols ? "letters" : "numbers and symbols") : key.id)
        .accessibilityAddTraits(on ? [.isKeyboardKey, .isSelected] : .isKeyboardKey)
    }
}

/// A clear edge around every key, and the whole key lights up while it is pressed.
private struct KeyStyle: ButtonStyle {
    let app: Controller
    let look: Look
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        let lit = on || configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 9)
        return configuration.label
            .foregroundStyle(lit ? look.onAccent : look.ink)
            .background(lit ? look.accent : look.key, in: shape)
            .overlay(shape.strokeBorder(look.ink.opacity(0.55), lineWidth: 2))
            .contentShape(shape)
            .onChange(of: configuration.isPressed) { _, down in if down { app.touchDown = Date() } }
    }
}
