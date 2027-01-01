import Foundation

/// Joins the pieces of a page into paragraphs, leaving out scraps such as "Share" and repeated lines.
struct PageText {
    let limit: Int
    private(set) var paragraphs: [String] = []
    private var line: [String] = []
    private var size = 0
    private var seen: Set<String> = []

    init(limit: Int) { self.limit = limit }

    var full: Bool { size >= limit }
    var text: String { paragraphs.joined(separator: "\n") }

    mutating func add(_ piece: String) {
        let p = piece.replacingOccurrences(of: "\u{fffc}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !p.isEmpty { line.append(p) }
    }

    mutating func end() {
        guard !line.isEmpty else { return }
        var s = line.joined(separator: " ")
        line = []
        for mark in [".", ",", "!", "?", ";", ":", ")"] { s = s.replacingOccurrences(of: " " + mark, with: mark) }
        // A short scrap is usually a label. A short line ending like a sentence is worth keeping.
        let words = s.split(whereSeparator: \.isWhitespace).count
        guard words >= 4 || (words >= 2 && ".!?".contains(s.last ?? " ")) else { return }
        guard seen.insert(s).inserted else { return }
        paragraphs.append(s)
        size += s.count
    }
}
