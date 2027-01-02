import SwiftUI
import UniformTypeIdentifiers

/// Put several steps behind one word, or any sound you can make the same way each time.
struct RoutinesView: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    @ObservedObject var prefs: Prefs
    let look: Look

    @State private var name = ""
    @State private var steps: [String] = []
    @State private var detail = ""
    @State private var problem: String?

    private static let common = ["copy", "paste", "select all", "new line", "press tab", "scroll down", "click",
                                 "double click", "start typing", "read this", "what happened", "show numbers", "wait"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if app.teaching != nil {
                    LessonView(app: app, look: look)
                } else {
                    ForEach(prefs.routines) { saved($0) }
                    editor
                }
            }
            .font(.system(size: padded(26), weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
        .bigBack(look)
        .onDisappear { app.stopTeaching() }
    }

    private func saved(_ r: Routine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(r.name).font(.system(size: padded(36), weight: .heavy)).accessibilityAddTraits(.isHeader)
            Text(r.steps.joined(separator: ", then "))
            Button { app.play(r) } label: { BigLabel("Do it now", look: look, filled: true) }
            Button { app.teach([r.name]) } label: {
                BigLabel("Teach my word or sound: \(voice.book.count(r.name)) taught", look: look)
            }
            Button { name = r.name; steps = r.steps } label: { BigLabel("Change", look: look) }
            Button {
                prefs.routines.removeAll { $0.id == r.id }
                voice.forget(r.name)
            } label: { BigLabel("Delete \(r.name)", look: look) }
        }
        .padding(.bottom, 18)
    }

    @ViewBuilder private var editor: some View {
        Text("Make one").font(.system(size: padded(36), weight: .heavy)).accessibilityAddTraits(.isHeader)
        Text("Give it a name, such as start mail. Add the steps in order. Then teach it a word, a hum or any sound.")
        field("Name", $name)
        Text("Add a step").font(.system(size: padded(30), weight: .heavy))
        field("An app, a button or some words", $detail)
        row("Open this app", "open ")
        row("Click this button", "click ")
        row("Type these words", "type ")
        row("Say these words aloud", "say ")
        row("Do this request", "")
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
            ForEach(Self.common, id: \.self) { c in Button { add(c) } label: { BigLabel(c, look: look) } }
        }
        // Below the buttons, so adding a step never moves the next button you were about to press.
        if !steps.isEmpty { Text("Your steps").font(.system(size: padded(30), weight: .heavy)) }
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
            Button { if steps.indices.contains(i) { steps.remove(at: i) } } label: { BigLabel("\(i + 1). \(step). Tap to remove", look: look) }
        }
        if let problem { Text(problem).bold() }
        Button { save() } label: { BigLabel("Save", look: look, filled: true) }
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text, prompt: hint(prompt, look))
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .font(.system(size: padded(28))).padding(16)
            .background(look.key, in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ title: String, _ verb: String) -> some View {
        Button {
            add(verb + detail.trimmingCharacters(in: .whitespacesAndNewlines))
            detail = ""
        } label: { BigLabel(title, look: look) }
        .disabled(detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func add(_ step: String) {
        guard Routine.understands(step) else { problem = "I don't know how to do \(step)"; app.speak(problem ?? ""); return }
        guard steps.count < Routine.maxSteps else { problem = "That's the most steps it can hold"; return }
        problem = nil
        steps.append(step)
        app.speak("Step \(steps.count): \(step)")
    }

    private func save() {
        problem = Routine.problem(name: name, steps: steps)
        if let problem { app.speak(problem); return }
        let r = Routine(name: name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), steps: steps)
        prefs.routines.removeAll { Similarity.normalize($0.name) == Similarity.normalize(r.name) }
        prefs.routines.append(r)
        app.applyPrefs()
        name = ""
        steps = []
        app.speak("Saved \(r.name)")
    }
}

/// Lets a helper set DuoMac up once and pass it on.
struct ShareView: View {
    @ObservedObject var app: Controller
    @ObservedObject var voice: VoiceEngine
    @ObservedObject var prefs: Prefs
    let look: Look

    @State private var file: URL?
    @State private var choosing = false
    @State private var loaded: Setup?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("A setup holds your settings, your routines and the words you've corrected. It never holds your pairing code or recordings of your voice.")
                Text("Routines can contain words you typed, so check them before you share.")
                if let file {
                    ShareLink(item: file) { BigLabel("Share my setup", look: look, filled: true) }
                }
                Button { choosing = true } label: { BigLabel("Load a setup", look: look) }
                Text("Only load one from somebody you trust. Its routines can control your Mac.")
                if let problem { Text(problem).bold() }
            }
            .font(.system(size: padded(28), weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
        .bigBack(look)
        .onAppear { file = write() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { load($0) }
        .alert("Use this setup?", isPresented: Binding(get: { loaded != nil }, set: { if !$0 { loaded = nil } })) {
            Button("Use it") {
                if let loaded {
                    prefs.setHardDay(false)
                    prefs.apply(loaded, routines: true)
                    voice.learn(all: loaded.corrections)
                    app.applyPrefs()
                    app.speak("The new setup is ready")
                }
                loaded = nil
            }
            Button("Cancel", role: .cancel) { loaded = nil }
        } message: {
            Text("It changes your settings and adds \(loaded?.routines.count ?? 0) routines: \(loaded?.routines.map(\.name).joined(separator: ", ") ?? "")")
        }
    }

    private func write() -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "DuoMac setup.json")
        let coder = JSONEncoder()
        coder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? coder.encode(prefs.usualSetup(corrections: voice.corrections)),
              (try? d.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    private func load(_ result: Result<URL, Error>) {
        problem = nil
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let d = try? Data(contentsOf: url), let s = Setup.read(d) { loaded = s }
        else { problem = "That file isn't a DuoMac setup" }
    }
}
