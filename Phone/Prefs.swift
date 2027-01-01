import SwiftUI

struct Look {
    var back: Color, ink: Color, key: Color, accent: Color, onAccent: Color
    var dark = true

    static let all: [(String, Look)] = [
        ("Yellow on black", Look(back: .black, ink: .yellow, key: Color(white: 0.16), accent: .yellow, onAccent: .black)),
        ("White on black", Look(back: .black, ink: .white, key: Color(white: 0.18), accent: .white, onAccent: .black)),
        ("Black on white", Look(back: .white, ink: .black, key: Color(white: 0.88), accent: .black, onAccent: .white, dark: false)),
        ("Black on yellow", Look(back: .yellow, ink: .black, key: Color(red: 1, green: 0.93, blue: 0.5), accent: .black, onAccent: .yellow, dark: false)),
        ("Soft amber on black", Look(back: .black, ink: amber, key: Color(white: 0.09), accent: amber, onAccent: .black)),
        ("Soft grey on black", Look(back: .black, ink: Color(white: 0.62), key: Color(white: 0.1), accent: Color(white: 0.62), onAccent: .black))
    ]
    private static let amber = Color(red: 0.78, green: 0.56, blue: 0.24)
    static let softIndex = 4
}

/// Where the Mac's pointer is. Kept apart from Controller because it changes up to 60 times a second,
/// and only the picture needs to know. Otherwise every key would be redrawn each time it moved.
final class Cursor: ObservableObject {
    @Published var point = CGPoint(x: 0.5, y: 0.5)
    @Published var dwell = 0.0
}

final class Prefs: ObservableObject {
    @AppStorage("look") var lookIndex = 0
    @AppStorage("zoom") var zoom = 3.0
    @AppStorage("openControls") var openControls = false
    @AppStorage("closedControls") var closedControls = false
    @AppStorage("fillScreen") var fillScreen = true
    @AppStorage("panel") var pane = "keys"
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

    @AppStorage("keepCaption") var keepCaption = false
    // Light sensitivity
    @AppStorage("gentle") var gentle = false
    @AppStorage("dim") var dim = 0.3
    @AppStorage("warm") var warm = true
    @AppStorage("darkMac") var darkMac = false
    @AppStorage("brightLook") private var brightLook = 0
    // Hands
    @AppStorage("hand") private var handIndex = 0
    @AppStorage("steady") var steady = false
    @AppStorage("steadyHold") var steadyHold = 0.2

    var hand: Pose.Hand {
        get { Pose.Hand(rawValue: handIndex) ?? .both }
        set { handIndex = newValue.rawValue }
    }

    /// Also moves to soft colors, and back to the ones you had before.
    func setGentle(_ on: Bool) {
        guard on != gentle else { return }
        if on {
            if lookIndex < Look.softIndex { brightLook = lookIndex; lookIndex = Look.softIndex }
        } else if lookIndex >= Look.softIndex {
            lookIndex = brightLook
        }
        gentle = on
    }

    var look: Look { Look.all[min(max(lookIndex, 0), Look.all.count - 1)].1 }
}

/// Notices when a finger goes down, so a brush can be told from a real press.
struct TouchStyle: ButtonStyle {
    let app: Controller

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, down in if down { app.touchDown = Date() } }
    }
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
