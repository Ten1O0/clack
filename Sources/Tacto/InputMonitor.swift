import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem
import os

enum InputStatus: Equatable {
    case paused, listening, needsPermission, unavailable
}

enum InputEvent: Equatable, Sendable {
    case key(code: UInt16, stroke: Stroke)
    case click(primary: Bool, stroke: Stroke)
}

@MainActor
final class InputMonitor {
    var onEvent: ((InputEvent) -> Void)?

    private static let log = Logger(subsystem: "local.tacto.keyboard", category: "Input")
    private static let keyMask = mask(for: [.keyDown, .keyUp])
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var listensForClicks = false
    private var input = InputState()
    private var lastAuthorization: (hid: IOHIDAccessType, quartz: Bool)?
    private var lastFailure: String?
    private var sawKeyPress = false

    func requestAccess() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func start(clicks: Bool) -> InputStatus {
        guard hasListenAccess() else {
            stop()
            return .needsPermission
        }
        if let tap, CFMachPortIsValid(tap), clicks == listensForClicks, CGEvent.tapIsEnabled(tap: tap) {
            return .listening
        }

        stop()
        var types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        if clicks {
            types += [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: Self.mask(for: types),
            callback: { _, type, event, context in
                if let context {
                    // This tap is installed exclusively on the main run loop.
                    MainActor.assumeIsolated {
                        Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue().handle(type, event)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return failed("Quartz could not create an input listener") }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return failed("Quartz could not attach the input listener to the run loop")
        }

        self.tap = tap
        self.source = source
        listensForClicks = clicks
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap), Self.hasKeyboardEvents() else {
            stop()
            return failed("Quartz did not enable key-down and key-up delivery")
        }
        lastFailure = nil
        Self.log.notice("Keyboard listener attached")
        return .listening
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        input = InputState()
        sawKeyPress = false
    }

    private func hasListenAccess() -> Bool {
        let hid = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        let quartz = CGPreflightListenEventAccess()
        if hid != lastAuthorization?.hid || quartz != lastAuthorization?.quartz {
            Self.log.notice("Input authorization: IOKit=\(hid.rawValue, privacy: .public), Quartz=\(quartz, privacy: .public)")
            lastAuthorization = (hid, quartz)
        }
        return hid == kIOHIDAccessTypeGranted || quartz
    }

    private func failed(_ reason: String) -> InputStatus {
        if lastFailure != reason {
            Self.log.error("\(reason, privacy: .public)")
            lastFailure = reason
        }
        return .unavailable
    }

    private static func hasKeyboardEvents() -> Bool {
        // Quartz can silently remove key events from a tap that also requests mouse events.
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return true }
        var taps = Array(repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return true }
        let ownTaps = taps.prefix(Int(count)).filter { $0.tappingProcess == getpid() }
        return ownTaps.isEmpty || ownTaps.contains { $0.enabled && $0.eventsOfInterest & keyMask == keyMask }
    }

    private static func mask(for types: [CGEventType]) -> CGEventMask {
        types.reduce(0) { $0 | (1 << $1.rawValue) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            input = InputState()
            if let tap, hasListenAccess() { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown, .keyUp, .flagsChanged:
            let keyboardType = Int16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeyboardType))
            let code = InputState.physicalKeyCode(
                UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
                isISO: KBGetLayoutType(keyboardType) == PhysicalKeyboardLayoutType(kKeyboardISO)
            )
            if let stroke = input.keyStroke(
                type, code: code, flags: event.flags, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            ) {
                if !sawKeyPress && type == .keyDown {
                    sawKeyPress = true
                    Self.log.notice("Keyboard delivery verified")
                }
                onEvent?(.key(code: code, stroke: stroke))
            }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if let stroke = input.clickStroke(type, button: button) {
                onEvent?(.click(primary: button == 0, stroke: stroke))
            }
        default:
            break
        }
    }
}

struct InputState {
    private var pressedKeys: Set<UInt16> = []
    private var pressedButtons: Set<Int64> = []

    /// Apple ISO keyboards report `kVK_ISO_Section` (10) for the key left of 1 and
    /// `kVK_ANSI_Grave` (50) for the key next to left Shift. Swapping them gives the code of
    /// the physical position that `KeyLayout` expects.
    static func physicalKeyCode(_ code: UInt16, isISO: Bool) -> UInt16 {
        guard isISO else { return code }
        switch code {
        case 10: return 50
        case 50: return 10
        default: return code
        }
    }

    mutating func keyStroke(_ type: CGEventType, code: UInt16, flags: CGEventFlags, isRepeat: Bool) -> Stroke? {
        switch type {
        case .keyDown:
            return !isRepeat && pressedKeys.insert(code).inserted ? .down : nil
        case .keyUp:
            return pressedKeys.remove(code) != nil ? .up : nil
        case .flagsChanged:
            if code == 57 { return .down } // Caps Lock reports a toggle instead of a release.
            guard let isPressed = modifierIsPressed(code, flags: flags) else { return nil }
            if isPressed { return pressedKeys.insert(code).inserted ? .down : nil }
            return pressedKeys.remove(code) != nil ? .up : nil
        default:
            return nil
        }
    }

    mutating func clickStroke(_ type: CGEventType, button: Int64) -> Stroke? {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return pressedButtons.insert(button).inserted ? .down : nil
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return pressedButtons.remove(button) != nil ? .up : nil
        default:
            return nil
        }
    }

    private func modifierIsPressed(_ code: UInt16, flags: CGEventFlags) -> Bool? {
        // IOKit IOLLEvent.h defines the per-side bits in the device-dependent part of the flags.
        let side: UInt64
        let pair: UInt64
        let aggregate: CGEventFlags
        switch code {
        case 54: (side, pair, aggregate) = (0x0010, 0x0018, .maskCommand)
        case 55: (side, pair, aggregate) = (0x0008, 0x0018, .maskCommand)
        case 56: (side, pair, aggregate) = (0x0002, 0x0006, .maskShift)
        case 60: (side, pair, aggregate) = (0x0004, 0x0006, .maskShift)
        case 58: (side, pair, aggregate) = (0x0020, 0x0060, .maskAlternate)
        case 61: (side, pair, aggregate) = (0x0040, 0x0060, .maskAlternate)
        case 59: (side, pair, aggregate) = (0x0001, 0x2001, .maskControl)
        case 62: (side, pair, aggregate) = (0x2000, 0x2001, .maskControl)
        case 63: return flags.contains(.maskSecondaryFn)
        default: return nil
        }
        if flags.rawValue & pair != 0 { return flags.rawValue & side != 0 }
        return flags.contains(aggregate)
    }
}
