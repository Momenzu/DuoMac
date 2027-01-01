import Foundation

/// Several steps behind one word, or any sound the person has taught.
/// Each step is something they could say, such as "open mail" or "say good morning".
struct Routine: Codable, Identifiable, Equatable {
    var name: String
    var steps: [String]
    var id: String { name }

    static let maxSteps = 20

    /// "wait" is the one step that isn't a voice command.
    static func understands(_ step: String) -> Bool {
        if Similarity.normalize(step) == "wait" { return true }
        if case .unknown = VoiceCommand.parse(step, dictating: false) { return false }
        return true
    }

    /// Time the Mac needs before the next step.
    static func pause(after step: String) -> Double {
        if Similarity.normalize(step) == "wait" { return 2 }
        switch VoiceCommand.parse(step, dictating: false) {
        case .open, .web: return 4
        case .press: return 1
        case .say(let t): return 1.5 + Double(t.count) * 0.1
        default: return 0.5
        }
    }

    static func named(_ phrase: String, in list: [Routine]) -> Routine? {
        let p = Similarity.normalize(phrase)
        return p.isEmpty ? nil : list.first { Similarity.normalize($0.name) == p }
    }

    /// A name that is already a command would stop that command from working.
    static func problem(name: String, steps: [String]) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return "Give it a name first" }
        if VoiceCommand.fixedPhrases.contains(Similarity.normalize(n)) || understands(n) {
            return "\(n) is already a command. Choose another name"
        }
        if steps.isEmpty { return "Add at least one step" }
        return nil
    }
}

/// Someone's settings, routines and fixes, to pass to another device.
/// Never includes the pairing code or any voice examples.
struct Setup: Codable, Equatable {
    var version = 1
    var numbers: [String: Double] = [:]
    var switches: [String: Bool] = [:]
    var routines: [Routine] = []
    var corrections = Corrections()

    /// Nil if it isn't a DuoMac setup, or is too large to be one.
    static func read(_ data: Data) -> Setup? {
        guard data.count < 500_000, let s = try? JSONDecoder().decode(Setup.self, from: data), s.version == 1 else { return nil }
        var t = s
        t.numbers = s.numbers.filter { $0.value.isFinite }
        t.routines = Array(s.routines.prefix(100)).compactMap { r in
            let steps = r.steps.filter { Routine.understands($0) && $0.count < 2000 }.prefix(Routine.maxSteps)
            return Routine.problem(name: r.name, steps: Array(steps)) == nil ? Routine(name: r.name, steps: Array(steps)) : nil
        }
        return t
    }
}
