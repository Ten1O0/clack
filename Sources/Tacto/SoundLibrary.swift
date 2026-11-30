enum SoundKey: String, Hashable {
    case standard, space, enter, delete, modifier, primaryClick, secondaryClick, scroll

    init(keyCode: UInt16) {
        switch keyCode {
        case 49: self = .space
        case 36, 52, 76: self = .enter
        case 51, 117: self = .delete
        case 54...63: self = .modifier
        default: self = .standard
        }
    }

    /// Pointer sounds (clicks and scroll ticks): they skip the keyboard tuning and play centred.
    var isClick: Bool { self == .primaryClick || self == .secondaryClick || self == .scroll }
}

enum Stroke: CaseIterable, Hashable, Sendable {
    case down, up

    /// The stroke a sample file name starts with (`down` or `up`).
    init?(name: String) {
        switch name {
        case "down": self = .down
        case "up": self = .up
        default: return nil
        }
    }
}
