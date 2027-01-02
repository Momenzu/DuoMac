import SwiftUI

/// One large button per everyday action, so nothing needs two keys at once.
struct ShortcutsPane: View {
    @ObservedObject var app: Controller
    let look: Look
    /// Closed, only the most-used ones show, so they stay large.
    let short: Bool

    private struct Item: Identifiable {
        let id: String
        let image: String
        let run: (Controller) -> Void
    }

    private static func key(_ name: String, _ image: String, _ key: String, _ mods: [String]) -> Item {
        Item(id: name, image: image) { app in
            app.press(key, mods: mods)
            app.speak(name)
        }
    }

    private static let items: [Item] = [
        key("Copy", "doc.on.doc", "c", ["cmd"]),
        key("Paste", "doc.on.clipboard", "v", ["cmd"]),
        key("Cut", "scissors", "x", ["cmd"]),
        key("Undo", "arrow.uturn.backward", "z", ["cmd"]),
        Item(id: "Highlight", image: "highlighter") { $0.highlight() },
        Item(id: "Drag", image: "hand.draw.fill") { $0.grab() },
        Item(id: "Select word", image: "character.cursor.ibeam") { app in
            app.click(count: 2)
            app.speak("Select word")
        },
        key("Select all", "checklist.checked", "a", ["cmd"]),
        key("Find", "magnifyingglass", "f", ["cmd"]),
        key("Screenshot", "camera", "3", ["cmd", "shift"]),
        Item(id: "Shot of area", image: "camera.viewfinder") { app in
            app.press("4", mods: ["cmd", "shift"])
            app.speak("Slide to one corner, choose Highlight, then tap the opposite corner")
        },
        key("Save", "square.and.arrow.down", "s", ["cmd"]),
        key("Spotlight", "sparkle.magnifyingglass", "space", ["cmd"]),
        key("Redo", "arrow.uturn.forward", "z", ["cmd", "shift"]),
        key("New tab", "plus.rectangle", "t", ["cmd"]),
        key("Close window", "xmark.rectangle", "w", ["cmd"])
    ]

    private static let scrolling: [Item] = [
        Item(id: "Scroll up", image: "chevron.up.2") { $0.scroll(0, 400) },
        Item(id: "Scroll down", image: "chevron.down.2") { $0.scroll(0, -400) }
    ]
    private static let zooming: [Item] = [
        Item(id: "Zoom out", image: "minus.magnifyingglass") { $0.zoom(false) },
        Item(id: "Zoom in", image: "plus.magnifyingglass") { $0.zoom(true) }
    ]
    private static let numbers = Item(id: "Numbers", image: "number.square.fill") { $0.showNumbers($0.marks.isEmpty) }
    private static let clicking = Item(id: "Click", image: "cursorarrow.click") { $0.click() }

    var body: some View {
        GeometryReader { proxy in
            // Scrolling comes first because it is used most.
            let shown = Self.scrolling + (short ? [Self.numbers, Self.clicking] + Self.items.prefix(11) : [Self.numbers] + Self.zooming + Self.items.dropLast())
            let columns = short ? 3 : 4
            let rows = shown.count / columns
            let gap = 6.0
            let w = max(1, (proxy.size.width - gap * Double(columns - 1)) / Double(columns))
            let h = max(1, (proxy.size.height - gap * Double(rows - 1)) / Double(rows))
            VStack(spacing: gap) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: gap) {
                        ForEach(shown[(r * columns)..<((r + 1) * columns)]) { item in button(item, w, h) }
                    }
                }
            }
        }
    }

    private func button(_ item: Item, _ w: Double, _ h: Double) -> some View {
        let numbered = item.id == "Numbers" && !app.marks.isEmpty
        let on = numbered || app.dragging && item.id == (app.carrying ? "Drag" : "Highlight")
        let name = !on ? item.id : numbered ? "Hide numbers" : app.carrying ? "Drop" : "Stop highlight"
        return Button { if app.accepts(item.id) { item.run(app) } } label: {
            VStack(spacing: 2) {
                if h > 58 { Image(systemName: item.image).font(.system(size: min(44, h * 0.34), weight: .bold)) }
                Text(name)
                    .font(.system(size: max(24, min(38, h * 0.36)), weight: .bold))      // larger on an iPad
                    .lineLimit(h > 80 ? 2 : 1).minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
            .frame(width: w, height: h)
            .background(on ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(on ? look.onAccent : look.ink)
        }
        .buttonStyle(TouchStyle(app: app))
        .accessibilityLabel(name)
    }
}
