import SwiftUI

struct SettingsView: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    @ObservedObject var prefs: Prefs
    let look: Look
    @Environment(\.dismiss) private var dismiss
    @State private var unpairing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Button { app.setHardDay(!prefs.hardDay) } label: {
                        BigLabel(prefs.hardDay ? "Hard day is on. Tap for your usual settings" : "Hard day", look: look, filled: prefs.hardDay)
                    }
                    Text("Calmer light, steadier touch and more time to speak, all at once. Nothing clicks by itself. You can also say hard day, or normal day.")
                    NavigationLink { TeachView(app: app, voice: voice, look: look) } label: {
                        BigLabel("Teach it my voice", look: look, filled: true)
                    }
                    NavigationLink { RoutinesView(app: app, voice: voice, prefs: prefs, look: look) } label: {
                        BigLabel("One sound, many steps", look: look)
                    }
                    NavigationLink { ShareView(app: app, voice: voice, prefs: prefs, look: look) } label: {
                        BigLabel("Share or load a setup", look: look)
                    }
                    title("Seeing")
                    ForEach(Look.all.indices, id: \.self) { i in
                        Button { prefs.lookIndex = i } label: {
                            BigLabel(Look.all[i].0, look: look, filled: prefs.lookIndex == i)
                        }
                        .accessibilityAddTraits(prefs.lookIndex == i ? .isSelected : [])
                    }
                    dial("Magnification", $prefs.zoom, 1...12, 0.5, "%.1f times")
                    Toggle("Always fill the screen. Turn off to see the whole Mac at once", isOn: $prefs.fillScreen)
                    dial("Pointer ring size", $prefs.ring, 40...220, 10, "%.0f")
                    Toggle("Keep messages on the screen. Off, they slide away after a few seconds", isOn: $prefs.keepCaption)
                    Toggle("Read out what I point at", isOn: $prefs.readPointer)
                    dial("Speaking speed", $prefs.speechRate, 0.3...0.65, 0.05, "%.2f")
                    title("Light sensitivity")
                    Toggle("Softer light. Calmer colors and a darker Mac picture", isOn: Binding(
                        get: { prefs.gentle }, set: { prefs.setGentle($0) }))
                    if prefs.gentle {
                        dial("Darken the picture", $prefs.dim, 0...0.8, 0.1, "%.1f")
                        Toggle("Warmer picture, with less blue", isOn: $prefs.warm)
                        Toggle("Turn white windows dark. Photos will look odd", isOn: $prefs.darkMac)
                    }
                    title("Hands")
                    Text("Where should the buttons be?")
                    hand("Use both hands", .both)
                    hand("Left hand only", .left)
                    hand("Right hand only", .right)
                    Toggle("Steadier touch. Ignores brushes and accidental double presses", isOn: $prefs.steady)
                    if prefs.steady {
                        dial("How long to hold a button", $prefs.steadyHold, 0...1, 0.1, "%.1f seconds")
                    }
                    title("Rest")
                    Toggle("Remind me to rest", isOn: $prefs.restOn)
                    if prefs.restOn {
                        dial("Remind me after", $prefs.restEvery, 10...120, 5, "%.0f minutes")
                        Text("It waits until you finish what you're doing. If you stop for 5 minutes, the time starts again.")
                    }
                    title("Safety")
                    Toggle("Ask before I click things like Send, Delete or Buy", isOn: $prefs.careful)
                    title("Pointing")
                    Toggle("Click when the pointer rests", isOn: $prefs.dwell)
                    dial("Rest time before clicking", $prefs.dwellTime, 0.4...5, 0.2, "%.1f seconds")
                    dial("Pointer speed", $prefs.pointerSpeed, 0.5...6, 0.25, "%.2f")
                    dial("Head pointer speed", $prefs.headSpeed, 0.2...4, 0.2, "%.1f")
                    Toggle("Head pointer: open my mouth to click", isOn: $prefs.mouthClick)
                    Toggle("Head pointer: swap left and right", isOn: $prefs.headFlipX)
                    Toggle("Head pointer: swap up and down", isOn: $prefs.headFlipY)
                    Toggle("Say each key as I type", isOn: $prefs.speakKeys)
                    title("Listening")
                    dial("How long I can pause", $prefs.pause, 0.6...6, 0.2, "%.1f seconds")
                    dial("How sure it must be of my taught phrases", $prefs.strictness, 0...1, 0.1, "%.1f")
                    title("Connection")
                    Toggle("Sharpest picture. Turn off on slow internet", isOn: $prefs.sharp)
                    Button { unpairing = true } label: { BigLabel("Unpair this Mac", look: look) }
                }
                .font(.system(size: 26, weight: .semibold))
                .padding(22)
            }
            .background(look.back).foregroundStyle(look.ink).tint(look.accent)
            .toggleStyle(BigToggle(look: look))
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: { BigLabel("Done", look: look, filled: true) }
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .background(look.back)
            }
            .confirmationDialog("Unpair this Mac?", isPresented: $unpairing) {
                Button("Unpair", role: .destructive) { dismiss(); app.link.setPairing(nil) }
            }
        }
        .onDisappear { app.stopTeaching(); app.applyPrefs() }
        .overlay { OnTop(app: app, look: look) }
    }

    private func hand(_ name: String, _ h: Pose.Hand) -> some View {
        Button { prefs.hand = h } label: { BigLabel(name, look: look, filled: prefs.hand == h) }
            .accessibilityAddTraits(prefs.hand == h ? .isSelected : [])
    }

    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 36, weight: .heavy)).accessibilityAddTraits(.isHeader)
    }

    /// Big minus and plus buttons, because small sliders need fine movement.
    private func dial(_ name: String, _ v: Binding<Double>, _ range: ClosedRange<Double>,
                      _ step: Double, _ format: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(name): \(String(format: format, v.wrappedValue))")
            HStack(spacing: 12) {
                Button { v.wrappedValue = max(range.lowerBound, v.wrappedValue - step) } label: { BigLabel("−", look: look) }
                    .accessibilityLabel("\(name), less")
                Button { v.wrappedValue = min(range.upperBound, v.wrappedValue + step) } label: { BigLabel("+", look: look) }
                    .accessibilityLabel("\(name), more")
            }
        }
    }
}

struct TeachView: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    let look: Look
    @State private var custom = ""

    private var phrases: [String] {
        VoiceCommand.fixedPhrases + voice.book.phrases.filter { !VoiceCommand.fixedPhrases.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if app.teaching != nil {
                    LessonView(app: app, look: look)
                } else {
                    Text("Say each one however it comes out. Any sound works if you make it the same way each time. You can stop whenever you like and carry on later.")
                    Button {
                        app.teach(phrases.filter { voice.book.count($0) < VoiceBook.examplesWanted })
                    } label: { BigLabel("Teach the rest, hands-free", look: look, filled: true) }

                    TextField("Your own command, such as open Safari", text: $custom)
                        .font(.system(size: 26)).padding(14)
                        .background(look.key, in: RoundedRectangle(cornerRadius: 12))
                    Button {
                        let c = custom.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                        custom = ""
                        if !c.isEmpty { app.teach([c]) }
                    } label: { BigLabel("Teach this one", look: look) }

                    ForEach(phrases, id: \.self) { p in
                        Button { app.teach([p]) } label: {
                            BigLabel("\(p): \(voice.book.count(p)) taught", look: look,
                                     filled: voice.book.count(p) >= VoiceBook.examplesWanted)
                        }
                        .contextMenu { Button("Forget my examples", role: .destructive) { voice.forget(p) } }
                    }
                    if !voice.corrections.pairs.isEmpty {
                        Text("What I've learned from your fixes").font(.system(size: 30, weight: .heavy))
                        ForEach(voice.corrections.pairs.keys.sorted(), id: \.self) { h in
                            Button { voice.unlearn(h) } label: {
                                BigLabel("\(h) means \(voice.corrections.pairs[h] ?? ""). Tap to forget", look: look)
                            }
                        }
                    }
                }
            }
            .font(.system(size: 26, weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
        .onDisappear { app.stopTeaching() }
    }
}

struct FixView: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    let look: Look
    @Environment(\.dismiss) private var dismiss
    @State private var meant = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("I heard: \(app.heard)").font(.system(size: 34, weight: .heavy))
                Text("What did you mean?")
                TextField("Type it here", text: $meant)
                    .padding(14).background(look.key, in: RoundedRectangle(cornerRadius: 12))
                Button { choose(meant) } label: { BigLabel("Remember this", look: look, filled: true) }
                    .disabled(meant.trimmingCharacters(in: .whitespaces).isEmpty)
                ForEach(VoiceCommand.fixedPhrases, id: \.self) { p in
                    Button { choose(p) } label: { BigLabel(p, look: look) }
                }
                Button { dismiss() } label: { BigLabel("Cancel", look: look) }
            }
            .font(.system(size: 28, weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
        .onDisappear { voice.start() }
    }

    private func choose(_ text: String) {
        app.correct(to: text)
        dismiss()
    }
}

/// The same requests as by voice, for when speaking is hard or isn't understood.
struct RequestView: View {
    @ObservedObject var app: Controller
    let look: Look
    @Environment(\.dismiss) private var dismiss
    @State private var request = ""

    private static let ready = ["show numbers", "read this page", "sum this up", "what happened", "go to google", "go to youtube", "go to amazon"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What should I do?").font(.system(size: 36, weight: .heavy)).accessibilityAddTraits(.isHeader)
                Text("For example, find a teddy bear on Amazon.")
                TextField("Write it here", text: $request)
                    .font(.system(size: 30)).padding(16)
                    .background(look.key, in: RoundedRectangle(cornerRadius: 12))
                    .submitLabel(.go).onSubmit { go(request) }
                Button { go(request) } label: { BigLabel("Do it", look: look, filled: true) }
                Button { dismiss() } label: { BigLabel("Cancel", look: look) }
                ForEach(Self.ready, id: \.self) { r in Button { go(r) } label: { BigLabel(r, look: look) } }
            }
            .font(.system(size: 28, weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
    }

    private func go(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        dismiss()
        app.run(t, dictating: false)
    }
}

/// The whole row is the switch, so there is no small target to hit.
struct BigToggle: ToggleStyle {
    let look: Look

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            VStack(alignment: .leading, spacing: 10) {
                configuration.label.multilineTextAlignment(.leading)
                Text(configuration.isOn ? "On" : "Off").font(.system(size: 30, weight: .heavy))
                    .padding(.horizontal, 22).padding(.vertical, 6)
                    .background(configuration.isOn ? look.accent : look.back, in: Capsule())
                    .foregroundStyle(configuration.isOn ? look.onAccent : look.ink)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(look.key, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(look.ink)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// Shown while it is learning one phrase or sound.
struct LessonView: View {
    @ObservedObject var app: Controller
    let look: Look

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Say").font(.system(size: 30))
            Text(app.teaching ?? "").font(.system(size: 60, weight: .heavy)).minimumScaleFactor(0.5)
            Text("\(app.teachCount) of \(VoiceBook.examplesWanted)").font(.system(size: 36, weight: .bold))
            Button { app.skipLesson() } label: { BigLabel("Skip", look: look) }
            Button { app.stopTeaching() } label: { BigLabel("Stop for now", look: look, filled: true) }
        }
    }
}
