import Foundation

// Everything the phone and the Mac say to each other.
// Frame layout: 1 byte kind, 4 bytes big-endian length, then the payload.

enum FrameKind: UInt8 {
    case videoFormat = 1   // HEVC parameter sets
    case videoFrame = 2    // 1 byte keyframe flag + length-prefixed HEVC
    case server = 3        // JSON ServerMessage
    case client = 10       // JSON ClientMessage
}

struct ClientMessage: Codable {
    enum Kind: String, Codable {
        case hello, move, point, button, click, scroll, key, text, erase
        case press, open, web, marks, page, describe, changes, keyframe, quality, ping
    }
    var kind: Kind
    var dx: Double?          // .point uses 0...1 across the screen; others use points
    var dy: Double?
    var down: Bool?
    var right: Bool?
    var count: Int?
    var key: String?
    var mods: [String]?
    var text: String?
    var sharp: Bool?
    var careful: Bool?       // ask before clicking things like Send or Delete
    var area: [Double]?      // .marks: the part of the screen in view, as x, y, width, height from 0 to 1

    init(_ kind: Kind) { self.kind = kind }
}

struct ServerMessage: Codable {
    enum Kind: String, Codable { case status, cursor, spoken, result, taken, confirm, marks, page }
    var kind: Kind
    var x: Double?          // pointer position, 0...1 across the screen
    var y: Double?
    var text: String?
    var ok: Bool?
    var canControl: Bool?
    var canCapture: Bool?
    var marks: [Mark]?

    init(_ kind: Kind) { self.kind = kind }
}

enum Wire {
    static let port: UInt16 = 47820
    static let headerSize = 5
    static let maxPayload = 32 * 1024 * 1024

    static func frame(_ kind: FrameKind, _ payload: Data) -> Data {
        var out = Data(capacity: payload.count + headerSize)
        out.append(kind.rawValue)
        let n = UInt32(payload.count)
        out.append(UInt8(truncatingIfNeeded: n >> 24))
        out.append(UInt8(truncatingIfNeeded: n >> 16))
        out.append(UInt8(truncatingIfNeeded: n >> 8))
        out.append(UInt8(truncatingIfNeeded: n))
        out.append(payload)
        return out
    }

    /// Returns nil for an unknown kind or an unreasonable length.
    static func parseHeader(_ data: Data) -> (FrameKind, Int)? {
        let b = [UInt8](data)
        guard b.count == headerSize, let kind = FrameKind(rawValue: b[0]) else { return nil }
        let n = Int(b[1]) << 24 | Int(b[2]) << 16 | Int(b[3]) << 8 | Int(b[4])
        guard n <= maxPayload else { return nil }
        return (kind, n)
    }

    /// Parameter sets: for each one, 4 bytes big-endian length then the bytes.
    static func packSets(_ sets: [Data]) -> Data {
        var out = Data()
        for s in sets {
            var n = UInt32(s.count).bigEndian
            withUnsafeBytes(of: &n) { out.append(contentsOf: $0) }
            out.append(s)
        }
        return out
    }

    static func unpackSets(_ data: Data) -> [Data] {
        let b = [UInt8](data)
        var sets: [Data] = []
        var i = 0
        while i + 4 <= b.count {
            let n = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            i += 4
            guard n > 0, i + n <= b.count else { return [] }
            sets.append(Data(b[i..<(i + n)]))
            i += n
        }
        return sets
    }
}
