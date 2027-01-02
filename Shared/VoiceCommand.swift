import Foundation

/// What a spoken phrase means. Pure text in, meaning out, so it can be tested on its own.
enum VoiceCommand: Equatable {
    case click(count: Int, right: Bool)
    case press(String)                      // click something by its name
    case open(String)
    case key(String, [String])
    case type(String)
    case scroll(Double, Double)
    case move(Double, Double)
    case zoom(Bool)
    case describe
    case controls(Bool)
    case dictation(Bool)
    case scratch
    case drag(Bool)
    case softLight(Bool)
    case hardDay(Bool)
    case say(String)                        // aloud, in a clear voice
    case whatHappened
    case numbers(Bool)
    case page(short: Bool)                  // read it all, or only sum it up
    case phrases
    case getHelp
    case pick(Int)
    case web(Errand)
    case answer(Bool)
    case cancel
    case stopListening
    case help
    case unknown(String)

    static let modifiers: [String: String] = [
        "command": "cmd", "cmd": "cmd", "control": "ctrl", "ctrl": "ctrl",
        "option": "opt", "alt": "opt", "shift": "shift"
    ]
    static let namedKeys: [String: String] = [
        "return": "return", "enter": "return", "escape": "esc", "tab": "tab", "space": "space",
        "delete": "delete", "backspace": "delete", "forward delete": "fwddelete",
        "up": "up", "down": "down", "left": "left", "right": "right",
        "up arrow": "up", "down arrow": "down", "left arrow": "left", "right arrow": "right",
        "home": "home", "end": "end", "page up": "pageup", "page down": "pagedown",
        "comma": ",", "period": ".", "slash": "/", "minus": "-", "plus": "=", "equals": "="
    ]
    static let digits: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9"
    ]
    static let shortcuts: [String: (String, [String])] = [
        "copy": ("c", ["cmd"]), "paste": ("v", ["cmd"]), "cut": ("x", ["cmd"]),
        "undo": ("z", ["cmd"]), "undo that": ("z", ["cmd"]), "redo": ("z", ["cmd", "shift"]), "save": ("s", ["cmd"]),
        "select all": ("a", ["cmd"]), "find": ("f", ["cmd"]), "new tab": ("t", ["cmd"]),
        "close tab": ("w", ["cmd"]), "close window": ("w", ["cmd"]),
        "switch app": ("tab", ["cmd"]), "spotlight": ("space", ["cmd"]),
        "go back": ("[", ["cmd"]), "go forward": ("]", ["cmd"]),
        "screenshot": ("3", ["cmd", "shift"]), "take a screenshot": ("3", ["cmd", "shift"]),
        "screenshot area": ("4", ["cmd", "shift"]), "next tab": ("tab", ["ctrl"]), "previous tab": ("tab", ["ctrl", "shift"])
    ]

    /// Fixed phrases, used to rescue near misses and to build the teaching list.
    static let fixedPhrases: [String] = [
        "click", "double click", "right click", "scroll down", "scroll up", "zoom in", "zoom out",
        "read this", "full screen", "show keyboard", "start typing", "stop typing", "new line", "scratch that", "hold", "release", "highlight", "drag", "drop", "screenshot",
        "stop listening", "copy", "paste", "undo", "select all", "switch app", "close window",
        "go back", "press return", "press escape", "press tab", "press delete",
        "press up", "press down", "press left", "press right",
        "move up", "move down", "move left", "move right", "softer light", "normal light",
        "hard day", "normal day", "what happened", "yes", "no",
        "show numbers", "hide numbers", "my phrases", "read this page", "sum this up", "call for help"
    ] + numberWords
    /// Worth teaching, because "show numbers" then needs only these.
    static let numberWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    /// Turns a near miss such as "scrow down" into the phrase it most resembles.
    static func rescue(_ heard: String) -> String? {
        let h = Similarity.normalize(heard)
        guard h.count >= 4 else { return nil }
        let ranked = fixedPhrases.filter { !numberWords.contains($0) }.map { ($0, Similarity.score(h, $0)) }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first, best.1 >= 0.72 else { return nil }
        if ranked.count > 1, best.1 - ranked[1].1 < 0.06 { return nil }
        return best.0
    }

    static func parse(_ raw: String, dictating: Bool) -> VoiceCommand {
        let spoken = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = spoken.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!? "))

        switch s {
        case "stop listening", "go to sleep": return .stopListening
        case "command mode", "stop dictation", "stop typing": return .dictation(false)
        case "scratch that": return .scratch
        // Even while typing by voice. There is always time to cancel.
        case "call for help", "get help", "i need help": return .getHelp
        case "new line", "newline": return .key("return", [])
        default: break
        }
        if dictating { return .type(spoken) }

        switch s {
        case "click", "click here", "tap": return .click(count: 1, right: false)
        case "double click", "double-click": return .click(count: 2, right: false)
        case "select word": return .click(count: 2, right: false)
        case "triple click", "select line", "select paragraph": return .click(count: 3, right: false)
        case "right click", "right-click": return .click(count: 1, right: true)
        case "scroll down": return .scroll(0, -400)
        case "scroll up": return .scroll(0, 400)
        case "scroll left": return .scroll(400, 0)
        case "scroll right": return .scroll(-400, 0)
        case "zoom in", "bigger": return .zoom(true)
        case "zoom out", "smaller": return .zoom(false)
        case "read", "read this", "what is this", "what's this", "where am i": return .describe
        case "full screen", "hide keyboard", "hide controls": return .controls(false)
        case "show keyboard", "show controls": return .controls(true)
        case "start dictation", "start typing", "dictation mode", "dictate": return .dictation(true)
        case "hold", "drag", "drag this", "start drag", "grab", "highlight", "start highlight", "start highlighting": return .drag(true)
        case "release", "drop", "drop it", "let go", "stop highlight", "stop highlighting": return .drag(false)
        case "softer light", "soft light", "too bright": return .softLight(true)
        case "normal light": return .softLight(false)
        case "hard day", "bad day", "hard day mode": return .hardDay(true)
        case "normal day", "good day", "better day": return .hardDay(false)
        case "what happened", "what just happened", "what changed": return .whatHappened
        case "show numbers", "numbers", "show the numbers": return .numbers(true)
        case "read this page", "read the page", "read page", "read this email", "read the email", "read everything": return .page(short: false)
        case "sum this up", "sum it up", "summarize this", "summarise this", "summarize this page", "summarize", "what's this about",
             "what is this about", "what's this page about", "what is this page about", "what's this email about", "what is this email about":
            return .page(short: true)
        case "my phrases", "phrases", "show my phrases": return .phrases
        case "hide numbers", "no numbers": return .numbers(false)
        case "yes", "yeah", "yep", "do it": return .answer(true)
        case "no", "nope": return .answer(false)
        case "cancel", "stop", "never mind": return .cancel
        case "help", "what can i say": return .help
        default: break
        }
        if let (k, m) = shortcuts[s] { return .key(k, m) }
        if let n = Mark.number(in: s, loosely: false) { return .pick(n) }
        // Before "click" and "open", so "open chrome and go to amazon" isn't taken as an app's name.
        if !s.hasPrefix("say "), !s.hasPrefix("type "), let e = Errand.parse(spoken) { return .web(e) }

        if let rest = after(["click on ", "click the ", "click ", "tap "], in: s) { return .press(rest) }
        if let rest = after(["open ", "launch ", "switch to "], in: s) { return .open(rest) }
        if let n = afterCount(["say "], in: s) { return .say(String(spoken.dropFirst(n))) }
        if let n = afterCount(["type "], in: s) { return .type(String(spoken.dropFirst(n))) }
        if let rest = after(["press ", "hit "], in: s), let combo = keyCombo(rest) { return combo }
        if let rest = after(["move ", "pointer ", "go "], in: s), let m = movement(rest) { return m }
        return .unknown(spoken)
    }

    private static func after(_ prefixes: [String], in s: String) -> String? {
        for p in prefixes where s.hasPrefix(p) {
            let r = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            if !r.isEmpty { return r }
        }
        return nil
    }

    private static func afterCount(_ prefixes: [String], in s: String) -> Int? {
        prefixes.first { s.hasPrefix($0) && s.count > $0.count }?.count
    }

    private static func keyCombo(_ s: String) -> VoiceCommand? {
        var words = s.split(separator: " ").map(String.init)
        var mods: [String] = []
        while let w = words.first, let m = modifiers[w] {
            if !mods.contains(m) { mods.append(m) }
            words.removeFirst()
        }
        let k = words.joined(separator: " ")
        if let named = namedKeys[k] { return .key(named, mods) }
        if let d = digits[k] { return .key(d, mods) }
        if k.count == 1, KeyMap.codes[k] != nil { return .key(k, mods) }
        return nil
    }

    private static func movement(_ s: String) -> VoiceCommand? {
        let words = s.split(separator: " ").map(String.init)
        guard let dir = words.first(where: { ["up", "down", "left", "right"].contains($0) }) else { return nil }
        var step = 120.0
        if let n = words.compactMap({ Double($0) }).first { step = min(n, 3000) }
        else if words.contains("little") || words.contains("bit") { step = 30 }
        else if words.contains("lot") || words.contains("far") { step = 400 }
        switch dir {
        case "up": return .move(0, -step)
        case "down": return .move(0, step)
        case "left": return .move(-step, 0)
        default: return .move(step, 0)
        }
    }
}

/// Key names to macOS virtual key codes (US layout).
enum KeyMap {
    static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43,
        "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51,
        "esc": 53, "fwddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126
    ]
}
