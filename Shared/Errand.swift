import Foundation

/// A bigger request, such as "find a teddy bear on Amazon", turned into a web page to open.
/// It only ever opens pages. Choosing and buying are always left to the person.
struct Errand: Equatable {
    var url: String
    /// Said aloud, so a wrong guess is easy to notice.
    var saying: String
    var browser: String?

    static let browsers = ["chrome", "safari", "firefox", "edge", "brave"]

    private static let sites: [(names: [String], title: String, home: String, search: String)] = [
        (["amazon"], "Amazon", "https://www.amazon.com", "https://www.amazon.com/s?k="),
        (["youtube", "you tube"], "YouTube", "https://www.youtube.com", "https://www.youtube.com/results?search_query="),
        (["ebay", "e bay"], "eBay", "https://www.ebay.com", "https://www.ebay.com/sch/i.html?_nkw="),
        (["walmart", "wal mart"], "Walmart", "https://www.walmart.com", "https://www.walmart.com/search?q="),
        (["target"], "Target", "https://www.target.com", "https://www.target.com/s?searchTerm="),
        (["etsy"], "Etsy", "https://www.etsy.com", "https://www.etsy.com/search?q="),
        (["wikipedia"], "Wikipedia", "https://www.wikipedia.org", "https://en.wikipedia.org/w/index.php?search="),
        (["google maps", "maps"], "Google Maps", "https://www.google.com/maps", "https://www.google.com/maps/search/"),
        (["reddit"], "Reddit", "https://www.reddit.com", "https://www.reddit.com/search/?q="),
        (["google"], "Google", "https://www.google.com", "https://www.google.com/search?q=")
    ]
    private static let polite = ["can you please", "could you please", "can you", "could you", "would you", "will you",
                                 "please", "i want you to", "i want to", "i would like to", "i d like to", "help me"]
    private static let verbs = ["search for", "look for", "shop for", "look up", "search", "find", "buy", "get", "order", "watch", "google"]
    private static let going = ["go to", "go on", "take me to", "visit", "open up", "open"]

    /// Nil unless it is clearly about the web, so ordinary commands keep working.
    static func parse(_ raw: String) -> Errand? {
        // "amazon.com" must survive, so dots inside a word are kept.
        let spoken = raw.lowercased().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : " " }
        var words = String(spoken).split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".-")) }
            .filter { !$0.isEmpty }
        func startsWith(_ phrase: String) -> Bool { words.starts(with: phrase.split(separator: " ").map(String.init)) }
        while let p = polite.first(where: startsWith) { words.removeFirst(p.split(separator: " ").count) }
        guard words.count > 1, words.count < 40 else { return nil }

        let first = words.joined(separator: " ")
        let asksToGo = going.contains { first.hasPrefix($0 + " ") }
        let asksToFind = verbs.contains { first.hasPrefix($0 + " ") }

        // Which browser, if one was named: "open chrome and", "click on chrome to", "in chrome".
        var browser: String?
        if let i = words.firstIndex(where: { browsers.contains($0) }), words.count > i + 1 || (i > 0 && words[i - 1] == "in") {
            browser = words[i]
            if i > 0, ["in", "using", "with"].contains(words[i - 1]) { words.removeSubrange((i - 1)...i) }
            else { words.removeSubrange(0...i) }
            while let w = words.first, ["and", "to", "then"].contains(w) { words.removeFirst() }
        }
        guard asksToGo || asksToFind || browser != nil else { return nil }
        let text = " " + words.joined(separator: " ") + " "

        // A site by name, or by its address.
        var site: (names: [String], title: String, home: String, search: String)?
        var siteRange: Range<String.Index>?
        for s in sites where site == nil {
            for n in s.names {
                for form in [n + ".com", n + ".org", n] {
                    if let range = text.range(of: " " + form + " ") { site = s; siteRange = range; break }
                }
                if site != nil { break }
            }
        }
        // What to look for: the words after the last "find", "buy" and so on, without the site.
        var wanted = ""
        var rest = text
        if let siteRange { rest = text.replacingCharacters(in: siteRange, with: " \u{1} ") }     // marks where it was
        var from: String.Index?
        for v in verbs { if let f = rest.range(of: " " + v + " ") { if from == nil || f.upperBound > from! { from = f.upperBound } } }
        if let from {
            wanted = String(rest[from...])
            for edge in [" on \u{1}", " in \u{1}", " from \u{1}", " at \u{1}", "\u{1} for ", "\u{1}"] {
                wanted = wanted.replacingOccurrences(of: edge, with: " ")
            }
            var w = wanted.split(separator: " ").map(String.init)
            while let f = w.first, ["a", "an", "the", "some", "me", "for", "up"].contains(f) { w.removeFirst() }
            while let l = w.last, ["please", "and", "for", "on"].contains(l) { w.removeLast() }
            wanted = w.joined(separator: " ")
        }

        if let site {
            // "Open maps" or "open target folder" means something on the Mac, unless an address was said.
            if wanted.isEmpty, browser == nil, words.first == "open" {
                let what = words.dropFirst().joined(separator: " ")
                guard what.contains(".") || (site.names.contains(what) && !["maps", "google maps", "target"].contains(what)) else { return nil }
            }
            if wanted.isEmpty { return Errand(url: site.home, saying: "Opening \(site.title)", browser: browser) }
            guard let q = encode(wanted) else { return nil }
            return Errand(url: site.search + q, saying: "Searching \(site.title) for \(wanted)", browser: browser)
        }
        // "go to example.com". Only a real-looking address counts.
        if asksToGo || browser != nil, from == nil,
           let address = words.first(where: { isAddress($0) }) {
            return Errand(url: "https://" + address, saying: "Opening \(address)", browser: browser)
        }
        // Bare "find" and "buy" could mean something on the screen, so only clear web words search the web.
        let clear = ["search for", "search", "look up", "google", "shop for"].contains { first.hasPrefix($0 + " ") } || browser != nil
        if clear, !wanted.isEmpty, let q = encode(wanted) {
            return Errand(url: "https://www.google.com/search?q=" + q, saying: "Searching the web for \(wanted)", browser: browser)
        }
        return nil
    }

    /// The Mac checks again, and never opens anything but an ordinary secure web page.
    static func safe(_ text: String) -> URL? {
        guard text.count < 2000, let u = URL(string: text), u.scheme == "https", u.user == nil, u.password == nil,
              let host = u.host, isAddress(host) else { return nil }
        return u
    }

    private static func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let end = parts.last, end.count >= 2, end.allSatisfy(\.isLetter) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" } }
    }

    private static func encode(_ s: String) -> String? {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    }
}

/// A number drawn over something that can be clicked.
struct Mark: Codable, Equatable {
    var x: Double       // 0...1 across the screen
    var y: Double
    var name: String

    static let most = 40

    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                               "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fourty": 40]
    private static let soundsLike = ["won": 1, "to": 2, "too": 2, "tree": 3, "for": 4, "fore": 4, "sex": 6, "sicks": 6, "ate": 8, "nein": 9, "tin": 10]

    /// The number in "seven", "27", "number twenty seven" or "click 3".
    /// `loosely` also takes words that only sound like one. Used while numbers are showing.
    static func number(in phrase: String, loosely: Bool) -> Int? {
        var w = Similarity.normalize(phrase).split(separator: " ").map(String.init)
        if w.count > 1, ["number", "click", "choose", "pick"].contains(w[0]) { w.removeFirst() }
        if w.count > 1, w[0] == "number" { w.removeFirst() }
        func small(_ s: String) -> Int? { Int(s) ?? ones.firstIndex(of: s) ?? (loosely ? soundsLike[s] : nil) }
        if w.count == 1 { return small(w[0]) ?? tens[w[0]] }
        if w.count == 2, let t = tens[w[0]] ?? [20, 30, 40].first(where: { String($0) == w[0] }), let o = small(w[1]), (1...9).contains(o) { return t + o }
        return nil
    }
}
