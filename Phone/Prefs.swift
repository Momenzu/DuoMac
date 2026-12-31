import SwiftUI

struct Look {
    var back: Color, ink: Color, key: Color, accent: Color, onAccent: Color

    static let all: [(String, Look)] = [
        ("Yellow on black", Look(back: .black, ink: .yellow, key: Color(white: 0.16), accent: .yellow, onAccent: .black)),
        ("White on black", Look(back: .black, ink: .white, key: Color(white: 0.18), accent: .white, onAccent: .black)),
        ("Black on white", Look(back: .white, ink: .black, key: Color(white: 0.88), accent: .black, onAccent: .white)),
        ("Black on yellow", Look(back: .yellow, ink: .black, key: Color(red: 1, green: 0.93, blue: 0.5), accent: .black, onAccent: .yellow))
    ]
}

final class Prefs: ObservableObject {
    @AppStorage("look") var lookIndex = 0
    @AppStorage("zoom") var zoom = 3.0
    @AppStorage("openControls") var openControls = false
    @AppStorage("closedControls") var closedControls = false
    @AppStorage("fillScreen") var fillScreen = true
    @AppStorage("pane") var pane = "mac"
    @AppStorage("pointerSpeed") var pointerSpeed = 1.6
    @AppStorage("dwell") var dwell = true
    @AppStorage("dwellTime") var dwellTime = 1.2
    @AppStorage("readPointer") var readPointer = true
    @AppStorage("speakKeys") var speakKeys = false
    @AppStorage("speechRate") var speechRate = 0.5
    @AppStorage("pause") var pause = 1.5
    @AppStorage("strictness") var strictness = 0.5
    @AppStorage("headSpeed") var headSpeed = 1.0
    @AppStorage("headFlipX") var headFlipX = false
    @AppStorage("headFlipY") var headFlipY = false
    @AppStorage("sharp") var sharp = true
    @AppStorage("ring") var ring = 90.0

    var look: Look { Look.all[min(max(lookIndex, 0), Look.all.count - 1)].1 }
}

struct BigLabel: View {
    let text: String
    let look: Look
    let filled: Bool

    init(_ text: String, look: Look, filled: Bool = false) {
        self.text = text
        self.look = look
        self.filled = filled
    }

    var body: some View {
        Text(text)
            .font(.system(size: 28, weight: .bold))
            .lineLimit(2).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, 12)
            .background(filled ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(filled ? look.onAccent : look.ink)
    }
}
