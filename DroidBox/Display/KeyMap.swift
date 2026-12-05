import Foundation

/// Maps iOS key input to QEMU QKeyCode *names* (QEMU resolves the names itself, so we don't depend on enum order).
enum KeyMap {
    /// USB HID usage (UIKey.keyCode.rawValue) → QKeyCode name.
    static func name(forHID u: Int) -> String? {
        switch u {
        case 0x04...0x1D: return String(UnicodeScalar(UInt8(97 + u - 0x04)))              // a…z
        case 0x1E...0x26: return String(u - 0x1E + 1)                                       // 1…9
        case 0x27: return "0"
        case 0x28: return "ret";    case 0x29: return "esc";   case 0x2A: return "backspace"; case 0x2B: return "tab"
        case 0x2C: return "spc";    case 0x2D: return "minus"; case 0x2E: return "equal"
        case 0x2F: return "bracket_left"; case 0x30: return "bracket_right"; case 0x31: return "backslash"
        case 0x33: return "semicolon";    case 0x34: return "apostrophe";   case 0x35: return "grave_accent"
        case 0x36: return "comma";  case 0x37: return "dot";   case 0x38: return "slash";    case 0x39: return "caps_lock"
        case 0x3A...0x45: return "f\(u - 0x3A + 1)"
        case 0x49: return "insert"; case 0x4A: return "home";  case 0x4B: return "pgup";     case 0x4C: return "delete"
        case 0x4D: return "end";    case 0x4E: return "pgdn"
        case 0x4F: return "right";  case 0x50: return "left";  case 0x51: return "down";     case 0x52: return "up"
        case 0xE0: return "ctrl";   case 0xE1: return "shift"; case 0xE2: return "alt";      case 0xE3: return "meta_l"
        case 0xE4: return "ctrl_r"; case 0xE5: return "shift_r"; case 0xE6: return "alt_r";  case 0xE7: return "meta_r"
        default: return nil
        }
    }

    private static let plain: [Character: String] = [
        "-": "minus", "=": "equal", "[": "bracket_left", "]": "bracket_right", ";": "semicolon", "'": "apostrophe",
        "`": "grave_accent", "\\": "backslash", ",": "comma", ".": "dot", "/": "slash", " ": "spc", "\t": "tab", "\n": "ret"]
    private static let shifted: [Character: String] = [
        "_": "minus", "+": "equal", "{": "bracket_left", "}": "bracket_right", ":": "semicolon", "\"": "apostrophe",
        "~": "grave_accent", "|": "backslash", "<": "comma", ">": "dot", "?": "slash",
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0"]

    /// Software-keyboard character → (QKeyCode name, needsShift)
    static func qcode(for c: Character) -> (name: String, shift: Bool)? {
        if let s = c.unicodeScalars.first, c.isASCII {
            if c.isLowercase, c.isLetter { return (String(c), false) }
            if c.isUppercase, c.isLetter { return (c.lowercased(), true) }
            if c.isNumber { return (String(c), false) }
            _ = s
        }
        if let n = plain[c] { return (n, false) }
        if let n = shifted[c] { return (n, true) }
        return nil
    }
}
