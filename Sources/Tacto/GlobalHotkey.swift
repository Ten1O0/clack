import Carbon.HIToolbox

enum HotkeyChoice: String, CaseIterable {
    case none, controlOptionCommandK, controlCommandK, optionCommandK

    var title: String {
        switch self {
        case .none: "Ninguno"
        case .controlOptionCommandK: "⌃⌥⌘K"
        case .controlCommandK: "⌃⌘K"
        case .optionCommandK: "⌥⌘K"
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .none: 0
        case .controlOptionCommandK: UInt32(controlKey | optionKey | cmdKey)
        case .controlCommandK: UInt32(controlKey | cmdKey)
        case .optionCommandK: UInt32(optionKey | cmdKey)
        }
    }
}

@MainActor
final class GlobalHotkey {
    var onPress: (() -> Void)?

    private static let identifier = EventHotKeyID(signature: 0x436C616B, id: 1) // "Clak"
    private var registration: Registration?

    func register(_ choice: HotkeyChoice) -> Bool {
        unregister()
        guard choice != .none else { return true }

        let target = GetApplicationEventTarget()
        var hotkey: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(kVK_ANSI_K), choice.carbonModifiers, Self.identifier,
                                  target, OptionBits(kEventHotKeyExclusive), &hotkey) == noErr,
              let hotkey else { return false }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            // The application event target dispatches on the main thread.
            return MainActor.assumeIsolated {
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      id.signature == GlobalHotkey.identifier.signature, id.id == GlobalHotkey.identifier.id else {
                    return OSStatus(eventNotHandledErr)
                }
                Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue().onPress?()
                return noErr
            }
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)

        guard status == noErr, let handler else {
            UnregisterEventHotKey(hotkey)
            return false
        }
        registration = Registration(hotkey: hotkey, handler: handler)
        return true
    }

    func unregister() {
        registration = nil
    }

    private final class Registration {
        let hotkey: EventHotKeyRef
        let handler: EventHandlerRef

        init(hotkey: EventHotKeyRef, handler: EventHandlerRef) {
            self.hotkey = hotkey
            self.handler = handler
        }

        deinit {
            RemoveEventHandler(handler)
            UnregisterEventHotKey(hotkey)
        }
    }
}
