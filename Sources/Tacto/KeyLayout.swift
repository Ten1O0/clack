/// Physical location of a key on the keyboard.
struct KeyPosition: Equatable, Sendable {
    /// Canonical `KeyboardEvent.code` name ("KeyA", "ShiftLeft"…), used to match per-key
    /// sample files. Mechvibes v2 configs use these same names.
    let code: String
    /// 0 = Esc and function keys, 1 = numbers, 2 = Tab/QWERTY, 3 = Caps/home row,
    /// 4 = Shift/ZXCV, 5 = Ctrl/Opt/Cmd/Space/arrows. Navigation block and keypad use the
    /// physical row they sit on.
    let row: Int
    /// Key centre across a 15u ANSI main block, divided by 15 and clamped to `0...1`.
    /// Navigation block, arrows, F13–F20 and keypad are 1.
    let x: Double
}

/// Virtual keycode (`kVK_*` from Carbon `HIToolbox/Events.h`) → physical position on a full
/// ANSI keyboard. ISO and JIS keys map to their equivalent physical spot.
enum KeyLayout {
    static func position(for keyCode: UInt16) -> KeyPosition? {
        table[keyCode]
    }

    /// Key in the main block, `center` in key units (u) from the left edge.
    private static func main(_ code: String, _ row: Int, _ center: Double) -> KeyPosition {
        KeyPosition(code: code, row: row, x: min(max(center / 15, 0), 1))
    }

    /// Key right of the main block (navigation, arrows, keypad, extra function keys).
    private static func side(_ code: String, _ row: Int) -> KeyPosition {
        KeyPosition(code: code, row: row, x: 1)
    }

    // Centres follow standard ANSI widths: Tab 1.5u, Caps 1.75u, LShift 2.25u, RShift 2.75u,
    // Backspace 2u, Backslash 1.5u, Enter 2.25u, bottom row 1.25u modifiers + 6.25u Space.
    private static let table: [UInt16: KeyPosition] = [
        // Row 0: Esc, F1–F12 in groups of four (gaps of 1u, 0.5u, 0.5u).
        0x35: main("Escape", 0, 0.5),
        0x7A: main("F1", 0, 2.5),
        0x78: main("F2", 0, 3.5),
        0x63: main("F3", 0, 4.5),
        0x76: main("F4", 0, 5.5),
        0x60: main("F5", 0, 7),
        0x61: main("F6", 0, 8),
        0x62: main("F7", 0, 9),
        0x64: main("F8", 0, 10),
        0x65: main("F9", 0, 11.5),
        0x6D: main("F10", 0, 12.5),
        0x67: main("F11", 0, 13.5),
        0x6F: main("F12", 0, 14.5),
        // F13–F15 sit above the navigation block, F16–F19 above the keypad.
        0x69: side("F13", 0),
        0x6B: side("F14", 0),
        0x71: side("F15", 0),
        0x6A: side("F16", 0),
        0x40: side("F17", 0),
        0x4F: side("F18", 0),
        0x50: side("F19", 0),
        0x5A: side("F20", 0),
        // Volume keys of older Apple extended keyboards (above the keypad).
        0x48: side("AudioVolumeUp", 0),
        0x49: side("AudioVolumeDown", 0),
        0x4A: side("AudioVolumeMute", 0),

        // Row 1: numbers.
        0x32: main("Backquote", 1, 0.5),
        0x12: main("Digit1", 1, 1.5),
        0x13: main("Digit2", 1, 2.5),
        0x14: main("Digit3", 1, 3.5),
        0x15: main("Digit4", 1, 4.5),
        0x17: main("Digit5", 1, 5.5),
        0x16: main("Digit6", 1, 6.5),
        0x1A: main("Digit7", 1, 7.5),
        0x1C: main("Digit8", 1, 8.5),
        0x19: main("Digit9", 1, 9.5),
        0x1D: main("Digit0", 1, 10.5),
        0x1B: main("Minus", 1, 11.5),
        0x18: main("Equal", 1, 12.5),
        0x5D: main("IntlYen", 1, 13.5),    // JIS ¥, right of Equal (JIS Backspace is 1u).
        0x33: main("Backspace", 1, 14),

        // Row 2: Tab / QWERTY.
        0x30: main("Tab", 2, 0.75),
        0x0C: main("KeyQ", 2, 2),
        0x0D: main("KeyW", 2, 3),
        0x0E: main("KeyE", 2, 4),
        0x0F: main("KeyR", 2, 5),
        0x11: main("KeyT", 2, 6),
        0x10: main("KeyY", 2, 7),
        0x20: main("KeyU", 2, 8),
        0x22: main("KeyI", 2, 9),
        0x1F: main("KeyO", 2, 10),
        0x23: main("KeyP", 2, 11),
        0x21: main("BracketLeft", 2, 12),
        0x1E: main("BracketRight", 2, 13),
        0x2A: main("Backslash", 2, 14.25),

        // Row 3: Caps Lock / home row.
        0x39: main("CapsLock", 3, 0.875),
        0x00: main("KeyA", 3, 2.25),
        0x01: main("KeyS", 3, 3.25),
        0x02: main("KeyD", 3, 4.25),
        0x03: main("KeyF", 3, 5.25),
        0x05: main("KeyG", 3, 6.25),
        0x04: main("KeyH", 3, 7.25),
        0x26: main("KeyJ", 3, 8.25),
        0x28: main("KeyK", 3, 9.25),
        0x25: main("KeyL", 3, 10.25),
        0x29: main("Semicolon", 3, 11.25),
        0x27: main("Quote", 3, 12.25),
        0x24: main("Enter", 3, 13.875),

        // Row 4: Shift / ZXCV.
        0x38: main("ShiftLeft", 4, 1.125),
        // ISO key between a 1.25u left Shift and Z. The table encodes physical meaning:
        // Apple ISO keyboards report 10 and 50 the other way round, and InputMonitor swaps them.
        0x0A: main("IntlBackslash", 4, 1.75),
        0x06: main("KeyZ", 4, 2.75),
        0x07: main("KeyX", 4, 3.75),
        0x08: main("KeyC", 4, 4.75),
        0x09: main("KeyV", 4, 5.75),
        0x0B: main("KeyB", 4, 6.75),
        0x2D: main("KeyN", 4, 7.75),
        0x2E: main("KeyM", 4, 8.75),
        0x2B: main("Comma", 4, 9.75),
        0x2F: main("Period", 4, 10.75),
        0x2C: main("Slash", 4, 11.75),
        0x5E: main("IntlRo", 4, 12.75),    // JIS _ / ろ, right of Slash.
        0x3C: main("ShiftRight", 4, 13.625),

        // Row 5: modifiers and Space (Mac order: Control, Option, Command).
        0x3F: main("Fn", 5, 0.5),          // Bottom-left on Mac laptops and compact keyboards.
        0x3B: main("ControlLeft", 5, 0.625),
        0x3A: main("AltLeft", 5, 1.875),
        0x37: main("MetaLeft", 5, 3.125),
        0x66: main("Lang2", 5, 4.25),      // JIS 英数, left of the shortened Space.
        0x31: main("Space", 5, 6.875),
        0x68: main("Lang1", 5, 9.5),       // JIS かな, right of the shortened Space.
        0x36: main("MetaRight", 5, 10.625),
        0x3D: main("AltRight", 5, 11.875),
        0x6E: main("ContextMenu", 5, 13.125),
        0x3E: main("ControlRight", 5, 14.375),

        // Arrows: bottom row on Mac keyboards, right of the main block.
        0x7E: side("ArrowUp", 5),
        0x7B: side("ArrowLeft", 5),
        0x7D: side("ArrowDown", 5),
        0x7C: side("ArrowRight", 5),

        // Navigation block (Help is the Insert position on Apple keyboards).
        0x72: side("Insert", 1),
        0x73: side("Home", 1),
        0x74: side("PageUp", 1),
        0x75: side("Delete", 2),
        0x77: side("End", 2),
        0x79: side("PageDown", 2),

        // Keypad (Apple layout: Clear = / *, 7 8 9 −, 4 5 6 +, 1 2 3 Enter, 0 . Enter).
        0x47: side("NumLock", 1),
        0x51: side("NumpadEqual", 1),
        0x4B: side("NumpadDivide", 1),
        0x43: side("NumpadMultiply", 1),
        0x59: side("Numpad7", 2),
        0x5B: side("Numpad8", 2),
        0x5C: side("Numpad9", 2),
        0x4E: side("NumpadSubtract", 2),
        0x56: side("Numpad4", 3),
        0x57: side("Numpad5", 3),
        0x58: side("Numpad6", 3),
        0x45: side("NumpadAdd", 3),
        0x53: side("Numpad1", 4),
        0x54: side("Numpad2", 4),
        0x55: side("Numpad3", 4),
        0x4C: side("NumpadEnter", 4),
        0x52: side("Numpad0", 5),
        0x41: side("NumpadDecimal", 5),
        0x5F: side("NumpadComma", 5),      // JIS keypad comma, beside 0.
    ]
}
