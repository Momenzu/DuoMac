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
    /// Magnification during a pinch. Saved once, when the pinch ends.
    @Published var zoom: Double?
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
    @AppStorage("steadyHold") var steadyHold = 0.0

    /// Things fade or stay put instead of sliding.
    var still: Bool { gentle || UIAccessibility.isReduceMotionEnabled }

    var hand: Pose.Hand {
        get { Pose.Hand(rawValue: handIndex) ?? .both }
        set { handIndex = newValue.rawValue }
    }

    // Extra help
    @AppStorage("hardDay") private(set) var hardDay = false
    @AppStorage("beforeHardDay") private var beforeHardDay = Data()
    @AppStorage("careful") var careful = false
    @AppStorage("mouthClick") var mouthClick = false
    @AppStorage("restOn") var restOn = false
    @AppStorage("restEvery") var restEvery = 30.0     // minutes
    @Published var routines: [Routine] = Prefs.savedRoutines() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(routines), forKey: "routines") }
    }

    // Call for help. These stay on this device, and aren't part of a shared setup.
    @AppStorage("helpName") var helpName = ""
    @AppStorage("helpNumber") var helpNumber = ""
    @AppStorage("helpMessage") var helpMessage = HelpCall.usual
    /// Sends through the Shortcuts app instead of waiting for a tap on Send.
    @AppStorage("helpAlone") var helpAlone = false
    var helpReady: Bool { !HelpCall.number(helpNumber).isEmpty }

    /// Things this person says often. They stay on this device, and aren't part of a shared setup.
    @Published var phrases: [String] = UserDefaults.standard.stringArray(forKey: "phrases") ?? Prefs.firstPhrases {
        didSet { UserDefaults.standard.set(phrases, forKey: "phrases") }
    }
    /// Phrase buttons type on the Mac instead of speaking aloud.
    @AppStorage("phrasesType") var phrasesType = false

    private static let firstPhrases = ["Yes, please", "No, thank you", "Please give me a moment", "I'm typing. One second",
                                       "Could you say that again?", "I need a break", "I need some help, please", "Thank you"]

    private static func savedRoutines() -> [Routine] {
        UserDefaults.standard.data(forKey: "routines").flatMap { try? JSONDecoder().decode([Routine].self, from: $0) } ?? []
    }

    /// One switch for a day when everything is harder. Your usual settings come back afterwards.
    /// It only makes things calmer: it must never click by itself, ask for longer presses, add extra steps,
    /// or change how the pointer moves.
    func setHardDay(_ on: Bool) {
        guard on != hardDay else { return }
        if on {
            var now = setup(corrections: Corrections())
            now.routines = []       // they don't change, and could be long
            beforeHardDay = (try? JSONEncoder().encode(now)) ?? Data()
            setGentle(true)
            steady = true
            steadyHold = 0
            dwell = false
            keepCaption = true
            pane = "keys"
            pause = max(pause, 2.6)
            speechRate = min(speechRate, 0.45)
        } else if let old = Setup.read(beforeHardDay) {
            apply(old, routines: false)
        }
        hardDay = on
    }

    // MARK: Sharing a setup

    private static let numbers: [(String, ReferenceWritableKeyPath<Prefs, Double>, ClosedRange<Double>)] = [
        ("zoom", \.zoom, 1...12), ("pointerSpeed", \.pointerSpeed, 0.5...6), ("dwellTime", \.dwellTime, 0.4...5),
        ("speechRate", \.speechRate, 0.3...0.65), ("pause", \.pause, 0.6...6), ("strictness", \.strictness, 0...1),
        ("headSpeed", \.headSpeed, 0.2...4), ("ring", \.ring, 40...220), ("dim", \.dim, 0...0.8),
        ("steadyHold", \.steadyHold, 0...1), ("restEvery", \.restEvery, 10...120)
    ]
    private static let switches: [(String, ReferenceWritableKeyPath<Prefs, Bool>)] = [
        ("openControls", \.openControls), ("closedControls", \.closedControls), ("fillScreen", \.fillScreen),
        ("dwell", \.dwell), ("readPointer", \.readPointer), ("speakKeys", \.speakKeys),
        ("headFlipX", \.headFlipX), ("headFlipY", \.headFlipY), ("gentle", \.gentle), ("warm", \.warm),
        ("darkMac", \.darkMac), ("steady", \.steady), ("keepCaption", \.keepCaption), ("careful", \.careful),
        ("mouthClick", \.mouthClick), ("restOn", \.restOn)
    ]

    func setup(corrections: Corrections) -> Setup {
        var s = Setup()
        for (name, path, _) in Self.numbers { s.numbers[name] = self[keyPath: path] }
        for (name, path) in Self.switches { s.switches[name] = self[keyPath: path] }
        s.numbers["look"] = Double(lookIndex)
        s.numbers["brightLook"] = Double(brightLook)
        s.numbers["hand"] = Double(handIndex)
        s.switches["bigKeys"] = pane == "keys"
        s.routines = routines
        s.corrections = corrections
        return s
    }

    /// What to share. On a hard day, that's the usual settings, not today's.
    func usualSetup(corrections: Corrections) -> Setup {
        guard hardDay, var old = Setup.read(beforeHardDay) else { return setup(corrections: corrections) }
        old.routines = routines
        old.corrections = corrections
        return old
    }

    func apply(_ s: Setup, routines too: Bool) {
        for (name, path, range) in Self.numbers {
            if let v = s.numbers[name] { self[keyPath: path] = min(range.upperBound, max(range.lowerBound, v)) }
        }
        for (name, path) in Self.switches { if let v = s.switches[name] { self[keyPath: path] = v } }
        func index(_ name: String, _ count: Int) -> Int? {
            s.numbers[name].flatMap { (0..<Double(count)).contains($0) ? Int($0) : nil }
        }
        if let i = index("look", Look.all.count) { lookIndex = i }
        if let i = index("brightLook", Look.softIndex) { brightLook = i }
        if let i = index("hand", 3) { handIndex = i }
        if let big = s.switches["bigKeys"] { pane = big ? "keys" : "mac" }
        guard too else { return }
        // Keeps the ones already here. A new one with the same name takes its place.
        routines = routines.filter { Routine.named($0.name, in: s.routines) == nil } + s.routines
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

/// A size that grows on an iPad, where there is room for larger words.
@MainActor func padded(_ size: CGFloat) -> CGFloat {
    UIDevice.current.userInterfaceIdiom == .pad ? (size * 1.35).rounded() : size
}

/// Hint words in an empty box, in the chosen color. Apple's own grey is too faint for low vision.
func hint(_ text: String, _ look: Look) -> Text {
    Text(text).foregroundStyle(look.ink.opacity(0.8))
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
            .font(.system(size: padded(28), weight: .bold))
            .lineLimit(2).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: padded(64))
            .padding(.horizontal, 12)
            .background(filled ? look.accent : look.key, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(filled ? look.onAccent : look.ink)
    }
}
