import Foundation

/// Works out when to suggest a rest: after a stretch of use, never in the middle of something.
struct RestTimer {
    /// This long without using it counts as a rest, so the time starts again.
    static let away = 300.0

    private var began: Date?
    private var lastUse: Date?

    mutating func used(_ now: Date) {
        if let last = lastUse, now.timeIntervalSince(last) >= Self.away { began = nil }
        if began == nil { began = now }
        lastUse = now
    }

    /// True once when a rest is due. While `busy`, it waits for a better moment.
    mutating func due(_ now: Date, every: Double, busy: Bool) -> Bool {
        guard let start = began, let last = lastUse else { return false }
        if now.timeIntervalSince(last) >= Self.away { began = nil; return false }
        guard !busy, now.timeIntervalSince(start) >= every else { return false }
        began = now
        return true
    }

    mutating func reset() { began = nil; lastUse = nil }
}
