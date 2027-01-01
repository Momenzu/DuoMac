import AppKit
import Carbon.HIToolbox

/// Moves the pointer, clicks and types by posting system events.
final class InputDriver {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var holding = false

    var bounds: CGRect { CGDisplayBounds(CGMainDisplayID()) }
    var position: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    func move(dx: Double, dy: Double) {
        let p = position
        jump(to: CGPoint(x: p.x + dx, y: p.y + dy))
    }

    func point(x: Double, y: Double) {
        let b = bounds
        jump(to: CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height))
    }

    func jump(to target: CGPoint) {
        let b = bounds, old = position
        let p = CGPoint(x: min(max(target.x, b.minX), b.maxX - 1), y: min(max(target.y, b.minY), b.maxY - 1))
        let e = CGEvent(mouseEventSource: source, mouseType: holding ? .leftMouseDragged : .mouseMoved,
                        mouseCursorPosition: p, mouseButton: .left)
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - old.x).rounded()))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - old.y).rounded()))
        e?.post(tap: .cghidEventTap)
    }

    func click(count: Int, right: Bool) {
        if holding { hold(false); return }
        let p = position
        let button: CGMouseButton = right ? .right : .left
        for n in 1...count {
            for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    func hold(_ down: Bool) {
        guard down != holding else { return }
        holding = down
        CGEvent(mouseEventSource: source, mouseType: down ? .leftMouseDown : .leftMouseUp,
                mouseCursorPosition: position, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    func releaseAll() { hold(false) }

    func scroll(dx: Double, dy: Double) {
        func limit(_ v: Double) -> Int32 { Int32(min(max(v, -3000), 3000)) }
        CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                wheel1: limit(dy), wheel2: limit(dx), wheel3: 0)?.post(tap: .cghidEventTap)
    }

    func key(_ name: String, mods: [String]) {
        guard let code = Keyboard.code(name) else {
            if mods.isEmpty { type(name) }
            return
        }
        var flags: CGEventFlags = []
        if mods.contains("cmd") { flags.insert(.maskCommand) }
        if mods.contains("ctrl") { flags.insert(.maskControl) }
        if mods.contains("opt") { flags.insert(.maskAlternate) }
        if mods.contains("shift") { flags.insert(.maskShift) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Types any text, including accents and emoji, whatever the Mac's keyboard layout.
    func type(_ text: String) {
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { key("return", mods: []) }
            for c in line {
                let units = Array(String(c).utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    e?.post(tap: .cghidEventTap)
                }
            }
        }
    }
}

/// Finds the key that makes a letter on this Mac's own keyboard layout.
/// Without this, Command A on a French keyboard would press Command Q, which quits the app.
private enum Keyboard {
    private static var layout = ""
    private static var codes: [String: UInt16] = [:]

    static func code(_ name: String) -> UInt16? {
        guard name.count == 1 else { return KeyMap.codes[name] }
        refresh()
        return codes[name] ?? KeyMap.codes[name]
    }

    private static func refresh() {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let idPointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return }
        let id = Unmanaged<CFString>.fromOpaque(idPointer).takeUnretainedValue() as String
        guard id != layout else { return }
        layout = id
        codes = [:]
        guard let dataPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(dataPointer).takeUnretainedValue() as Data
        data.withUnsafeBytes { raw in
            guard let keys = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<51 {          // the letter, number and punctuation keys
                var dead: UInt32 = 0, length = 0
                var out = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(keys, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, out.count, &length, &out)
                guard status == noErr, length == 1 else { continue }
                let made = String(utf16CodeUnits: out, count: 1).lowercased()
                if !made.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, codes[made] == nil { codes[made] = code }
            }
        }
    }
}
