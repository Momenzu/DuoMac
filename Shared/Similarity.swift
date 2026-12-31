import Foundation

enum Similarity {
    static func normalize(_ s: String) -> String {
        let kept = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// 1 is identical, 0 is nothing alike (edit distance over length).
    static func score(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return x.isEmpty && y.isEmpty ? 1 : 0 }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...y.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + (x[i - 1] == y[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return 1 - Double(row[y.count]) / Double(max(x.count, y.count))
    }

    /// How well a control's label matches what was asked for.
    static func labelScore(wanted: String, label: String) -> Double {
        let w = normalize(wanted), l = normalize(label)
        guard !w.isEmpty, !l.isEmpty else { return 0 }
        if w == l { return 1 }
        if l.hasPrefix(w + " ") { return 0.95 }
        if (" " + l + " ").contains(" " + w + " ") { return 0.9 }
        return score(w, l) * 0.88
    }

    /// Labels where a wrong guess could lose something. These need the exact name.
    static func isRisky(_ label: String) -> Bool {
        let words = Set(normalize(label).split(separator: " ").map(String.init))
        return !words.isDisjoint(with: ["delete", "erase", "remove", "empty", "send", "buy", "pay",
                                        "purchase", "order", "submit", "post", "publish", "quit",
                                        "shut", "restart", "discard", "reset", "format", "replace"])
    }
}

/// Remembers "when you hear this, I meant that".
struct Corrections: Codable, Equatable {
    private(set) var pairs: [String: String] = [:]

    mutating func learn(heard: String, meant: String) {
        let h = Similarity.normalize(heard)
        let m = meant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty, !m.isEmpty else { return }
        if h == Similarity.normalize(m) { pairs[h] = nil } else { pairs[h] = m }
    }

    mutating func forget(_ heard: String) { pairs[heard] = nil }

    /// Whole phrase first, then learned phrases inside a longer sentence, longest first.
    func apply(_ text: String) -> String {
        if let whole = pairs[Similarity.normalize(text)] { return whole }
        let words = text.split(separator: " ").map(String.init)
        let keys = words.map { Similarity.normalize($0) }
        let longest = pairs.keys.map { $0.split(separator: " ").count }.max() ?? 0
        guard longest > 0 else { return text }
        var out: [String] = []
        var i = 0
        while i < words.count {
            var matched = false
            for n in stride(from: min(longest, words.count - i), to: 0, by: -1) {
                if let meant = pairs[keys[i..<(i + n)].joined(separator: " ")] {
                    let tail = words[i + n - 1].last.map { ".,!?;:".contains($0) ? String($0) : "" } ?? ""
                    out.append(meant + tail)
                    i += n
                    matched = true
                    break
                }
            }
            if !matched { out.append(words[i]); i += 1 }
        }
        return out.joined(separator: " ")
    }
}

enum Viewport {
    /// Size of the whole Mac screen when it just fits the view.
    static func fitted(aspect: Double, in view: CGSize) -> CGSize {
        guard aspect > 0, view.width > 0, view.height > 0 else { return .zero }
        let w = min(view.width, view.height * aspect)
        return CGSize(width: w, height: w / aspect)
    }

    /// The least magnification that leaves no empty bars around the picture.
    static func fillZoom(fitted: CGSize, in view: CGSize) -> Double {
        guard fitted.width > 0, fitted.height > 0 else { return 1 }
        return max(1, Double(view.width / fitted.width), Double(view.height / fitted.height))
    }

    /// Top-left of the magnified screen so the pointer stays centred without showing past an edge.
    static func offset(view: CGSize, content: CGSize, pointer: CGPoint) -> CGPoint {
        func axis(_ v: Double, _ c: Double, _ p: Double) -> Double {
            c <= v ? (v - c) / 2 : min(0, max(v - c, v / 2 - p * c))
        }
        return CGPoint(x: axis(view.width, content.width, pointer.x),
                       y: axis(view.height, content.height, pointer.y))
    }
}
