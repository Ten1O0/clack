import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Intents

/// Why Clack pauses itself automatically.
enum PauseReason: Hashable, Sendable {
    case excludedApp(String)
    case fullScreen
    case microphoneInUse
    case systemMuted
    case focus

    var title: String {
        switch self {
        case let .excludedApp(name): name
        case .fullScreen: "pantalla completa"
        case .microphoneInUse: "micrófono en uso"
        case .systemMuted: "sonido del Mac silenciado"
        case .focus: "modo Concentración"
        }
    }

    private var rank: Int {
        switch self {
        case .excludedApp: 0
        case .fullScreen: 1
        case .microphoneInUse: 2
        case .systemMuted: 3
        case .focus: 4
        }
    }

    /// "Zoom, sonido del Mac silenciado"; `nil` when nothing pauses Clack.
    static func summary(of reasons: Set<PauseReason>) -> String? {
        guard !reasons.isEmpty else { return nil }
        return reasons.sorted { ($0.rank, $0.title) < ($1.rank, $1.title) }.map(\.title).joined(separator: ", ")
    }
}

/// Which automatic pauses are on. Saved as JSON under "sleepTriggers".
struct TriggerSettings: Codable, Equatable {
    /// Bundle identifiers of apps in which Clack stays silent.
    var excludedApps: [String] = []
    var fullScreen = false
    var microphone = false
    var muted = true
    var focus = false
}

/// What the system looks like right now, as far as the triggers care.
struct TriggerSnapshot: Equatable {
    var frontmostBundleID: String?
    var frontmostName: String?
    var frontmostIsFullScreen = false
    var microphoneInUse = false
    var outputMuted = false
    var focused = false
}

enum SleepTriggers {
    static func reasons(_ snapshot: TriggerSnapshot, settings: TriggerSettings) -> Set<PauseReason> {
        var reasons: Set<PauseReason> = []
        if let app = snapshot.frontmostBundleID, settings.excludedApps.contains(app) {
            reasons.insert(.excludedApp(snapshot.frontmostName ?? app))
        }
        if settings.fullScreen, snapshot.frontmostIsFullScreen { reasons.insert(.fullScreen) }
        if settings.microphone, snapshot.microphoneInUse { reasons.insert(.microphoneInUse) }
        if settings.muted, snapshot.outputMuted { reasons.insert(.systemMuted) }
        if settings.focus, snapshot.focused { reasons.insert(.focus) }
        return reasons
    }

    /// Whether a process other than `ownPID` is capturing audio input. Looking at processes
    /// rather than devices matters: a headset that plays music is "running" as a device even
    /// though nobody records from it.
    static func capturesInput(_ processes: [(pid: pid_t, runningInput: Bool)], ownPID: pid_t) -> Bool {
        processes.contains { $0.runningInput && $0.pid != ownPID }
    }

    /// Whether one of `windows` covers a whole screen (1 pt of tolerance on each edge).
    /// Both use the same coordinate space.
    static func isFullScreen(windows: [CGRect], screens: [CGRect]) -> Bool {
        screens.contains { screen in
            let inner = screen.insetBy(dx: 1, dy: 1)
            return windows.contains { $0.contains(inner) }
        }
    }
}

/// Reading the Focus state needs the user's authorization and `NSFocusStatusUsageDescription`
/// in Info.plist; without that key macOS would terminate the app on request, so it is checked first.
@MainActor
enum FocusStatus {
    static var canRequest: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSFocusStatusUsageDescription") != nil
    }

    static var isAuthorized: Bool {
        canRequest && INFocusStatusCenter.default.authorizationStatus == .authorized
    }

    static var isFocused: Bool {
        isAuthorized && INFocusStatusCenter.default.focusStatus.isFocused == true
    }

    /// Asks for authorization if it hasn't been decided; calls back on the main actor.
    static func requestAuthorization(_ completion: @escaping @MainActor (Bool) -> Void) {
        guard canRequest else {
            completion(false)
            return
        }
        INFocusStatusCenter.default.requestAuthorization { status in
            Task { @MainActor in completion(status == .authorized) }
        }
    }
}

/// Watches the frontmost app, its windows, the microphone, the system mute and Focus,
/// and reports a new `TriggerSnapshot` whenever one of them changes.
@MainActor
final class TriggerMonitor {
    var onChange: ((TriggerSnapshot) -> Void)?
    /// Poll the Focus state too (only once the user turned that trigger on and authorized it).
    var watchesFocus = false

    private(set) var snapshot = TriggerSnapshot()
    private var workspaceObserver: NSObjectProtocol?
    private var listeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    private var watchedDevices: (input: AudioDeviceID?, output: AudioDeviceID?) = (nil, nil)

    func start() {
        guard workspaceObserver == nil else { return }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func stop() {
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
        removeListeners()
        watchedDevices = (nil, nil)
    }

    /// Re-reads everything; called on app activation, on audio property changes and by the
    /// controller's periodic timer (window sizes have no notification).
    func refresh() {
        let input = Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        let output = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        if workspaceObserver != nil, watchedDevices.input != input || watchedDevices.output != output || listeners.isEmpty {
            watch(input: input, output: output)
        }
        let app = NSWorkspace.shared.frontmostApplication
        let current = TriggerSnapshot(
            frontmostBundleID: app?.bundleIdentifier,
            frontmostName: app?.localizedName,
            frontmostIsFullScreen: app.map { Self.isFullScreen(pid: $0.processIdentifier) } ?? false,
            microphoneInUse: SleepTriggers.capturesInput(Self.audioProcesses(), ownPID: getpid()),
            outputMuted: output.map(Self.isMuted) ?? false,
            focused: watchesFocus && FocusStatus.isFocused
        )
        guard current != snapshot else { return }
        snapshot = current
        onChange?(current)
    }

    private func watch(input: AudioDeviceID?, output: AudioDeviceID?) {
        removeListeners()
        watchedDevices = (input, output)
        let system = AudioObjectID(kAudioObjectSystemObject)
        add(system, kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        add(system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        // Change hints only: whether input is captured is read from the process list on refresh
        // (and the periodic refresh catches an app that starts recording without either firing).
        add(system, kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)
        if let input { add(input, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal) }
        if let output {
            add(output, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            add(output, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        }
    }

    private func add(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr {
            listeners.append((object, address, block))
        }
    }

    private func removeListeners() {
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, .main, listener.block)
        }
        listeners.removeAll()
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Every process Core Audio knows about, with whether it is capturing input right now.
    private static func audioProcesses() -> [(pid: pid_t, runningInput: Bool)] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.compactMap { object in
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
            )
            var inputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var running: UInt32 = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr,
                  AudioObjectGetPropertyData(object, &inputAddress, 0, nil, &runningSize, &running) == noErr
            else { return nil }
            return (pid, running != 0)
        }
    }

    private static func isMuted(_ device: AudioDeviceID) -> Bool {
        var mute = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var flag: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(device, &mute),
           AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &flag) == noErr, flag != 0 {
            return true
        }
        var volume = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var level: Float32 = 1
        size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &volume),
              AudioObjectGetPropertyData(device, &volume, 0, nil, &size, &level) == noErr else { return false }
        return level <= 0.001
    }

    /// Whether a normal-level window of `pid` covers a whole screen. Window bounds and owners are
    /// readable without the screen recording permission.
    private static func isFullScreen(pid: pid_t) -> Bool {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return false }
        let windows = info.compactMap { window -> CGRect? in
            guard (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
        guard !windows.isEmpty, let primaryHeight = NSScreen.screens.first?.frame.height else { return false }
        // NSScreen uses a bottom-left origin; window bounds use the top-left of the primary screen.
        let screens = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        }
        return SleepTriggers.isFullScreen(windows: windows, screens: screens)
    }
}
