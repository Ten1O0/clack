import CoreGraphics

enum InputFilter {
    /// Events from a physical keyboard or mouse carry the HID system event-source state.
    /// Anything else was posted by software: text expanders, macros, remote control, scripts.
    static func isSynthetic(sourceStateID: Int64) -> Bool {
        sourceStateID != Int64(CGEventSourceStateID.hidSystemState.rawValue)
    }
}

/// Decides which input events make a sound, beyond the global on/off and volume.
struct PlaybackGate: Equatable {
    var modifierSounds = true

    func allows(_ event: InputEvent) -> Bool {
        switch event {
        case let .key(code, _): modifierSounds || SoundKey(keyCode: code) != .modifier
        case .click, .scroll: true
        }
    }
}
