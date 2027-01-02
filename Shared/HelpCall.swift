import Foundation

/// The links used to ask somebody for help through Apple's Shortcuts app.
enum HelpCall {
    /// The person makes a shortcut with exactly this name.
    static let shortcut = "DuoMac Help"
    static let usual = "I need some help, please. Can you check on me?"
    static let test = "This is a test from DuoMac. I don't need help right now."

    static func link(message: String) -> URL? {
        var c = URLComponents()
        c.scheme = "shortcuts"
        c.host = "x-callback-url"
        c.path = "/run-shortcut"
        c.queryItems = [URLQueryItem(name: "name", value: shortcut), URLQueryItem(name: "input", value: "text"),
                        URLQueryItem(name: "text", value: message), URLQueryItem(name: "x-success", value: "duomac://help/sent"),
                        URLQueryItem(name: "x-cancel", value: "duomac://help/failed"), URLQueryItem(name: "x-error", value: "duomac://help/failed")]
        // A plus sign would otherwise arrive as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    /// Whether Shortcuts came back saying it finished. Nil if this link is about something else.
    static func result(of link: String) -> Bool? {
        guard let c = URLComponents(string: link), c.scheme == "duomac", c.host == "help" else { return nil }
        return c.path == "/sent"
    }

    /// Digits, with a plus sign only at the front. Empty if it can't be a phone number.
    static func number(_ text: String) -> String {
        let plus = text.trimmingCharacters(in: .whitespaces).hasPrefix("+")
        let digits = text.compactMap { $0.wholeNumberValue }.map(String.init).joined()
        return digits.count >= 3 && digits.count <= 15 ? (plus ? "+" : "") + digits : ""
    }
}
