import SwiftUI

@main
struct DuoMacApp: App {
    @StateObject private var app = Controller()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(app: app, link: app.link, prefs: app.prefs)
                .onOpenURL { if !app.helpCame(back: $0.absoluteString) { app.offer(link: $0.absoluteString) } }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
                .onChange(of: phase) { _, now in
                    if now == .active { app.wake(); app.checkHelp() }
                    if now == .background { app.sleep() }
                }
        }
    }
}

struct RootView: View {
    @ObservedObject var app: Controller
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Prefs

    var body: some View {
        let look = prefs.look
        Group {
            if link.pairing == nil && !app.demo {
                PairView(app: app, look: look)
            } else {
                Stage(app: app, link: link, prefs: prefs, look: look)
            }
        }
        .background(look.back.ignoresSafeArea())
        .foregroundStyle(look.ink)
        .preferredColorScheme(look.dark ? .dark : .light)     // no white flashes from system screens
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)     // so a slide near the edge moves the pointer, not the phone
        .alert("Pair with this Mac?", isPresented: Binding(
            get: { app.offered != nil }, set: { if !$0 { app.offered = nil } })) {
            Button("Pair") { app.acceptOffer() }
            Button("Cancel", role: .cancel) { app.offered = nil }
        } message: {
            Text("\(app.offered?.name ?? "Mac"). Only continue if you just made this code on your own Mac.")
        }
    }
}

struct PairView: View {
    @ObservedObject var app: Controller
    let look: Look
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Pair your Mac").font(.system(size: padded(44), weight: .heavy))
                Text("1. Open DuoMac Helper on your Mac.\n2. Choose Copy pairing code there.\n3. Tap the button below. Copying on your Mac also copies to this device when both use the same Apple Account.")
                Button {
                    if !app.offer(link: UIPasteboard.general.string ?? "") {
                        problem = "There's no pairing code on the clipboard. Copy it on your Mac, then try again."
                        app.speak(problem ?? "")
                    }
                } label: { BigLabel("Paste pairing code", look: look, filled: true) }
                if let problem { Text(problem).bold() }
                Text("Or point the Camera app at the square code on your Mac's screen.")
                #if targetEnvironment(simulator)
                Button { app.demo = true } label: { BigLabel("Try the layouts", look: look) }
                #endif
            }
            .font(.system(size: padded(28)))
            .padding(28)
        }
    }
}

/// Rearranges itself as the Duo is folded, opened flat, held like a book or closed.
/// Nothing is drawn across the crease.
struct Stage: View {
    @ObservedObject var app: Controller
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Prefs
    let look: Look

    var body: some View {
        GeometryReader { outer in
            let i = outer.safeAreaInsets
            let edges = Pose.Edges(top: i.top, left: i.leading, bottom: i.bottom, right: i.trailing)
            stage(edges)
        }
    }

    private func stage(_ edges: Pose.Edges) -> some View {
        GeometryReader { proxy in
            let pose = Pose.layout(size: proxy.size, edges: edges, fold: Self.fold(proxy),
                                   openControls: prefs.openControls, closedControls: prefs.closedControls, hand: prefs.hand)
            ZStack(alignment: .topLeading) {
                // One screen view for every pose, so the picture never restarts when you fold.
                ScreenPane(app: app, cursor: app.cursor, link: link, prefs: prefs, look: look, inset: pose.textInset, pose: pose.kind)
                    .place(pose.screen)
                if let r = pose.controls {
                    ControlPane(app: app, voice: app.voice, prefs: prefs, look: look,
                                folded: pose.kind == .laptop || pose.kind == .book,
                                closed: pose.kind == .closedWithControls, right: prefs.hand == .right, big: Pose.roomy(proxy.size))
                        .place(r)
                }
                if let r = pose.bar {
                    QuickBar(app: app, voice: app.voice, look: look, vertical: r.height > r.width,
                             big: Pose.roomy(proxy.size))
                        .place(r)
                }
            }
            // The full size, so a question covers every key and button beneath it.
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .overlay { OnTop(app: app, look: look) }
            .animation(prefs.still ? nil : .easeOut(duration: 0.2), value: pose)
            .onChange(of: pose.kind, initial: true) { _, kind in app.pose = kind }
        }
        .ignoresSafeArea()
    }

    private static func fold(_ proxy: GeometryProxy) -> CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return proxy.reservedRegions(kind: .division).first?.frame
    }
}

private extension View {
    func place(_ r: CGRect) -> some View {
        frame(width: max(0, r.width), height: max(0, r.height)).offset(x: r.minX, y: r.minY)
    }
}

/// Big buttons for when the Mac fills the display.
struct QuickBar: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    let look: Look
    let vertical: Bool
    let big: Bool

    var body: some View {
        // Two by four, so the buttons stay large.
        let outer = vertical ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        let inner = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        outer {
            inner {
                button("Click", "cursorarrow.click") { app.click() }
                button("Right click", "contextualmenu.and.cursorarrow") { app.rightClick() }
                button(app.dragging ? "Drop" : "Drag", app.dragging ? "arrow.down.to.line" : "hand.draw.fill",
                       on: app.dragging) { app.grab() }
                button(voice.listening ? "Stop listening" : "Talk", "mic.fill", on: voice.listening) { app.toggleListening() }
            }
            inner {
                button("Zoom out", "minus.magnifyingglass") { app.zoom(false) }
                button("Zoom in", "plus.magnifyingglass") { app.zoom(true) }
                button("Shortcuts", "command") { app.prefs.pane = "cuts"; app.showControls(true) }
                button("Show keyboard", "keyboard") {
                    if ["cuts", "talk", "phrases"].contains(app.prefs.pane) { app.prefs.pane = "keys" }
                    app.showControls(true)
                }
            }
        }
        .padding(6)
        .buttonStyle(TouchStyle(app: app))
    }

    private func button(_ name: String, _ image: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { if app.accepts(name) { act() } } label: {
            Image(systemName: image).font(.system(size: big ? 56 : 34, weight: .bold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(on ? look.onAccent : look.ink)
        }
        .accessibilityLabel(name)
    }
}

/// Shown over everything, in settings too: a question waiting for an answer, or a way to stop a routine.
struct OnTop: View {
    @ObservedObject var app: Controller
    let look: Look

    var body: some View {
        if let n = app.helpIn {
            HelpCountdown(app: app, seconds: n, look: look)
        } else if let q = app.asking {
            AskView(app: app, question: q, look: look)
        } else if let name = app.routine ?? (app.reading ? "reading" : nil) {
            VStack {
                Spacer()
                Button { app.stopEverything() } label: {
                    Text("Stop \(name)").font(.system(size: padded(40), weight: .heavy)).minimumScaleFactor(0.5).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 110)
                        .background(look.accent, in: RoundedRectangle(cornerRadius: 20))
                        .foregroundStyle(look.onAccent)
                }
                .buttonStyle(TouchStyle(app: app))
                .padding(16)
                .background(look.back)
            }
        }
    }
}

/// "Are you sure?" with two very large buttons, kept far apart.
private struct AskView: View {
    @ObservedObject var app: Controller
    let question: Controller.Question
    let look: Look

    var body: some View {
        VStack(spacing: 24) {
            Text("Click \(question.name)?")
                .font(.system(size: padded(44), weight: .heavy)).multilineTextAlignment(.center).minimumScaleFactor(0.5)
            HStack(spacing: 48) {
                choice("No", filled: false) { app.answer(false) }
                choice("Yes", filled: true) { app.answer(true) }
            }
            .frame(maxHeight: 220)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(look.back.opacity(0.94))
        .foregroundStyle(look.ink)
        .buttonStyle(TouchStyle(app: app))
        .accessibilityAddTraits(.isModal)
    }

    private func choice(_ name: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button { if app.accepts(name) { act() } } label: {
            Text(name).font(.system(size: padded(60), weight: .heavy))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(filled ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 20))
                .foregroundStyle(filled ? look.onAccent : look.ink)
        }
    }
}
