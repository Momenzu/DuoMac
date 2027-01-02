import SwiftUI

/// Things you say often, one tap each: spoken aloud, or typed on the Mac.
struct PhrasesPane: View {
    @ObservedObject var app: Controller
    @ObservedObject var prefs: Prefs
    let look: Look
    let big: Bool
    @State private var changing = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                choice("Say it", on: !prefs.phrasesType) { prefs.phrasesType = false }
                choice("Type it", on: prefs.phrasesType) { prefs.phrasesType = true }
                choice("Change", on: false) { changing = true }
            }
            .frame(height: big ? 84 : 58)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: big ? 250 : 165), spacing: 6)], spacing: 6) {
                    ForEach(Array(prefs.phrases.enumerated()), id: \.offset) { _, p in
                        Button { if app.accepts(p) { app.use(phrase: p) } } label: {
                            Text(p).font(.system(size: big ? 38 : 28, weight: .bold))
                                .lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: big ? 128 : 88)
                                .background(look.key, in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(look.ink)
                        }
                        .accessibilityHint(prefs.phrasesType ? "Types this on your Mac" : "Says this aloud")
                    }
                }
                if prefs.phrases.isEmpty { Text("Choose Change to add a phrase").font(.system(size: padded(28), weight: .bold)).padding() }
            }
        }
        .sheet(isPresented: $changing) { PhrasesEditor(app: app, prefs: prefs, look: look).presentationSizing(.page) }
    }

    private func choice(_ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { if app.accepts(name) { act() } } label: {
            Text(name).font(.system(size: big ? 38 : 28, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(on ? look.onAccent : look.ink)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PhrasesEditor: View {
    @ObservedObject var app: Controller
    @ObservedObject var prefs: Prefs
    let look: Look
    @Environment(\.dismiss) private var dismiss
    @State private var new = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("My phrases").font(.system(size: padded(36), weight: .heavy)).accessibilityAddTraits(.isHeader)
                TextField("Write a new one", text: $new, prompt: hint("Write a new one", look), axis: .vertical)
                    .font(.system(size: padded(30))).padding(16)
                    .background(look.key, in: RoundedRectangle(cornerRadius: 12))
                Button { add() } label: { BigLabel("Add it", look: look, filled: true) }
                Text("New ones go first. They stay on this device.")
                ForEach(Array(prefs.phrases.enumerated()), id: \.offset) { i, p in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(p).font(.system(size: padded(30), weight: .heavy))
                        HStack(spacing: 24) {
                            Button { move(i) } label: { BigLabel("Move first", look: look) }.disabled(i == 0)
                            Button { if prefs.phrases.indices.contains(i) { prefs.phrases.remove(at: i) } } label: { BigLabel("Delete", look: look) }
                                .accessibilityLabel("Delete \(p)")
                        }
                    }
                    .padding(.top, 10)
                }
            }
            .font(.system(size: padded(26), weight: .semibold))
            .padding(22)
        }
        .safeAreaInset(edge: .bottom) {
            Button { dismiss() } label: { BigLabel("Done", look: look, filled: true) }
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(look.back)
        }
        .background(look.back).foregroundStyle(look.ink)
    }

    private func add() {
        let p = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { app.speak("Write something first"); return }
        prefs.phrases.removeAll { $0 == p }
        prefs.phrases.insert(String(p.prefix(500)), at: 0)
        new = ""
        app.speak("Added")
    }

    private func move(_ i: Int) {
        guard prefs.phrases.indices.contains(i) else { return }
        prefs.phrases.insert(prefs.phrases.remove(at: i), at: 0)
    }
}
