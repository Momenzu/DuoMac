import Foundation

/// Recognises one person's own way of saying a small set of commands.
///
/// It keeps several examples of each command and finds the closest by dynamic time warping,
/// which allows the same word to be said slower or faster each time. It compares the person
/// only with themselves, so the speech does not need to sound typical.
struct VoicePrint: Codable {
    var frames: [[Float]]

    static let rate = 16_000.0
    private static let window = 400, hop = 160, fftSize = 512, bands = 26, coefficients = 12

    /// `samples` is 16 kHz mono. Returns nil when there is too little sound to use.
    init?(samples: [Float]) {
        let x = VoicePrint.trimmed(samples)
        guard x.count >= VoicePrint.window + VoicePrint.hop * 9 else { return nil }
        var mel: [[Float]] = []
        var i = 0
        while i + VoicePrint.window <= x.count {
            mel.append(VoicePrint.cepstrum(x, at: i))
            i += VoicePrint.hop
        }
        // Remove the microphone's and room's constant colouring.
        let n = Float(mel.count)
        for c in 0..<VoicePrint.coefficients {
            let mean = mel.reduce(Float(0)) { $0 + $1[c] } / n
            let variance = mel.reduce(Float(0)) { $0 + ($1[c] - mean) * ($1[c] - mean) } / n
            let sd = max(variance.squareRoot(), 0.0001)
            for f in mel.indices { mel[f][c] = (mel[f][c] - mean) / sd }
        }
        // Average pairs of frames: steadier, and four times less work to compare.
        frames = stride(from: 0, to: mel.count - 1, by: 2).map { f in
            zip(mel[f], mel[f + 1]).map { ($0 + $1) / 2 }
        }
    }

    private static func trimmed(_ s: [Float]) -> [Float] {
        let block = 160
        let levels = stride(from: 0, to: s.count - block + 1, by: block).map { i -> Float in
            var e: Float = 0
            for k in i..<(i + block) { e += s[k] * s[k] }
            return (e / Float(block)).squareRoot()
        }
        guard let peak = levels.max(), peak > 0.002 else { return [] }
        let floor = peak * 0.08
        guard let a = levels.firstIndex(where: { $0 > floor }),
              let b = levels.lastIndex(where: { $0 > floor }) else { return [] }
        return Array(s[max(0, (a - 3) * block)..<min(s.count, (b + 4) * block)])
    }

    private static let hamming: [Float] = (0..<window).map {
        0.54 - 0.46 * cos(2 * .pi * Float($0) / Float(window - 1))
    }

    private static let filters: [[(Int, Float)]] = {
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func hz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let lo = mel(80), hi = mel(7600)
        let edges = (0..<(bands + 2)).map { i in
            hz(lo + (hi - lo) * Double(i) / Double(bands + 1)) * Double(fftSize) / rate
        }
        return (0..<bands).map { b in
            (0...(fftSize / 2)).compactMap { k in
                let x = Double(k)
                let w = min((x - edges[b]) / (edges[b + 1] - edges[b]),
                            (edges[b + 2] - x) / (edges[b + 2] - edges[b + 1]))
                return w > 0 ? (k, Float(w)) : nil
            }
        }
    }()

    private static func cepstrum(_ x: [Float], at start: Int) -> [Float] {
        var re = [Float](repeating: 0, count: fftSize)
        var im = [Float](repeating: 0, count: fftSize)
        for k in 0..<window {
            let previous = start + k > 0 ? x[start + k - 1] : 0
            re[k] = (x[start + k] - 0.97 * previous) * hamming[k]
        }
        fft(&re, &im)
        let logs = filters.map { band -> Float in
            var e: Float = 0
            for (k, w) in band { e += w * (re[k] * re[k] + im[k] * im[k]) }
            return log(e + 1e-8)
        }
        return (1...coefficients).map { c in
            var v: Float = 0
            for b in 0..<bands { v += logs[b] * cos(.pi * Float(c) * (Float(b) + 0.5) / Float(bands)) }
            return v
        }
    }

    private static func fft(_ re: inout [Float], _ im: inout [Float]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let angle = -2 * Float.pi / Float(len)
            for k in 0..<(len / 2) {
                let wr = cos(angle * Float(k)), wi = sin(angle * Float(k))
                var i = k
                while i < n {
                    let m = i + len / 2
                    let tr = re[m] * wr - im[m] * wi, ti = re[m] * wi + im[m] * wr
                    re[m] = re[i] - tr; im[m] = im[i] - ti
                    re[i] += tr; im[i] += ti
                    i += len
                }
            }
            len <<= 1
        }
    }

    /// Average distance per step along the best alignment. Smaller is more alike.
    func distance(to other: VoicePrint) -> Float {
        let a = frames, b = other.frames
        guard !a.isEmpty, !b.isEmpty else { return .infinity }
        let ratio = Float(max(a.count, b.count)) / Float(min(a.count, b.count))
        if ratio > 3 { return .infinity }
        var previous = [Float](repeating: .infinity, count: b.count + 1)
        previous[0] = 0
        for i in 1...a.count {
            var row = [Float](repeating: .infinity, count: b.count + 1)
            for j in 1...b.count {
                var d: Float = 0
                for c in 0..<VoicePrint.coefficients {
                    let e = a[i - 1][c] - b[j - 1][c]
                    d += e * e
                }
                let cost = d.squareRoot()
                row[j] = min(previous[j - 1] + 2 * cost, previous[j] + cost, row[j - 1] + cost)
            }
            previous = row
        }
        return previous[b.count] / Float(a.count + b.count)
    }
}

struct VoiceBook: Codable {
    static let examplesWanted = 5
    static let maxExamples = 12
    private(set) var examples: [String: [VoicePrint]] = [:]

    var phrases: [String] { examples.keys.sorted() }
    func count(_ phrase: String) -> Int { examples[phrase]?.count ?? 0 }

    mutating func add(_ print: VoicePrint, to phrase: String) {
        var list = examples[phrase] ?? []
        list.append(print)
        if list.count > VoiceBook.maxExamples { list.removeFirst() }
        examples[phrase] = list
    }

    mutating func forget(_ phrase: String) { examples[phrase] = nil }

    /// The taught phrase this sounds like, or nil if it isn't close enough or is a toss-up.
    /// `strictness` 0...1: higher refuses more.
    func match(_ heard: VoicePrint, strictness: Float = 0.5, only allowed: Set<String>? = nil) -> String? {
        var ranked: [(String, Float)] = []
        for (phrase, list) in examples where list.count >= 2 && allowed?.contains(phrase) != false {
            let d = list.map { heard.distance(to: $0) }.sorted()
            let near = (d[0] + d[1]) / 2
            guard near.isFinite, near <= spread(list) * (1.55 - 0.4 * strictness) else { continue }
            ranked.append((phrase, near))
        }
        ranked.sort { $0.1 < $1.1 }
        guard let best = ranked.first else { return nil }
        if ranked.count > 1, best.1 > ranked[1].1 * (1.0 - 0.08 * strictness) { return nil }
        return best.0
    }

    /// How much this person's own examples of a phrase vary from each other.
    private func spread(_ list: [VoicePrint]) -> Float {
        var nearest: [Float] = []
        for i in list.indices {
            let d = list.indices.filter { $0 != i }.map { list[i].distance(to: list[$0]) }.filter(\.isFinite)
            if let m = d.min() { nearest.append(m) }
        }
        guard !nearest.isEmpty else { return 0 }
        return max(nearest.reduce(0, +) / Float(nearest.count), 0.8)
    }
}
