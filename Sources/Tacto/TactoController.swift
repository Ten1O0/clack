import AppKit
import CoreGraphics
import Observation

@MainActor
@Observable
final class TactoController {
    private(set) var inputStatus: InputStatus = .paused
    private(set) var audioUnavailable = false
    /// Whether the running audio graph places keys in 3D (stereo width has no effect then).
    private(set) var spatialActive = false
    private(set) var previewing: String?
    /// Why Clack is paused by an automatic trigger ("Terminal", "micrófono en uso"…); nil when it isn't.
    private(set) var pauseSummary: String?
    /// Automatic pauses currently in effect.
    private(set) var triggerReasons: Set<PauseReason> = []
    var pausedByTriggers: Bool { !triggerReasons.isEmpty }
    /// Set when the user turned on the Focus trigger but macOS doesn't let Clack read Focus.
    private(set) var focusUnavailable = false
    /// Which automatic pauses are on.
    var triggerSettings: TriggerSettings {
        didSet {
            defaults.set(try? JSONEncoder().encode(triggerSettings), forKey: "sleepTriggers")
            triggers.watchesFocus = triggerSettings.focus
            if oldValue.focus != triggerSettings.focus { triggers.refresh() }
            updateTriggers(lastSnapshot)
        }
    }
    /// Called on the main actor after each sound actually played for a press (down stroke), ding or scroll tick,
    /// with the id of the pack in use. Never carries which key was pressed.
    @ObservationIgnored var onPlayed: ((PlayedSound, String) -> Void)?

    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "enabled")
            if enabled {
                refreshInput()
            } else {
                suspendPlayback()
            }
        }
    }
    /// Id of the selected sound pack.
    var profile: String {
        didSet {
            defaults.set(profile, forKey: "profile")
            audio.selectedPack = profile
            if oldValue != profile { audio.updateTuning(tuning) }
        }
    }
    var clicks: Bool {
        didSet {
            defaults.set(clicks, forKey: "clicks")
            if oldValue != clicks { refreshInput() }
        }
    }
    var volume: Double {
        didSet {
            defaults.set(volume, forKey: "volume")
            updateMix()
        }
    }
    var bass: Double {
        didSet {
            defaults.set(bass, forKey: "bass")
            updateMix()
        }
    }
    var treble: Double {
        didSet {
            defaults.set(treble, forKey: "treble")
            updateMix()
        }
    }
    /// Stereo spread of the keyboard, `0...1`.
    var stereoWidth: Double {
        didSet {
            defaults.set(stereoWidth, forKey: "stereoWidth")
            audio.update(stereoWidth: stereoWidth)
        }
    }
    var spatialMode: SpatialMode {
        didSet {
            defaults.set(spatialMode.rawValue, forKey: "spatialMode")
            audio.update(spatialMode: spatialMode)
        }
    }
    /// Ignore keystrokes and clicks posted by other apps instead of a physical device.
    var ignoreSynthetic: Bool {
        didSet {
            defaults.set(ignoreSynthetic, forKey: "ignoreSynthetic")
            monitor.ignoresSynthetic = ignoreSynthetic
        }
    }
    /// Play Shift, Control, Option, Command, Fn and Caps Lock.
    var modifierSounds: Bool {
        didSet {
            defaults.set(modifierSounds, forKey: "modifierSounds")
            gate.modifierSounds = modifierSounds
        }
    }
    /// Ring a typewriter bell on Return, on top of the switch sound.
    var returnDing: Bool {
        didSet { defaults.set(returnDing, forKey: "returnDing") }
    }
    /// Tick with the scroll wheel or trackpad scrolling.
    var scrollSounds: Bool {
        didSet {
            defaults.set(scrollSounds, forKey: "scrollSounds")
            if oldValue != scrollSounds { refreshInput() }
        }
    }
    /// Connected outputs, kept current while Clack runs (for the output picker).
    private(set) var outputDevices: [OutputDevice] = []
    /// UID of the output Clack plays through; `nil` follows the system output. A saved device that
    /// is disconnected is kept, so Clack goes back to it when it reconnects.
    var outputDeviceUID: String? {
        didSet {
            defaults.set(outputDeviceUID, forKey: "outputDeviceUID")
            audio.update(outputDeviceUID: outputDeviceUID)
        }
    }
    /// Keyboard tuning of each pack, by pack id. Packs without an entry use `KeyboardTuning()`.
    private(set) var tuningByPack: [String: KeyboardTuning] {
        didSet { defaults.set(try? JSONEncoder().encode(tuningByPack), forKey: Self.tuningKey) }
    }
    /// Tuning of the selected pack.
    var tuning: KeyboardTuning {
        get { tuning(for: profile) }
        set {
            tuningByPack[profile] = newValue == KeyboardTuning() ? nil : newValue
            audio.updateTuning(newValue)
        }
    }

    func tuning(for pack: String) -> KeyboardTuning {
        tuningByPack[pack] ?? KeyboardTuning()
    }

    /// Tuning the audio engine is applying right now (the previewed pack's during a preview).
    var playbackTuning: KeyboardTuning { audio.tuningInUse }

    /// Copies the selected pack's tuning to every bundled pack.
    func applyTuningToAllPacks() {
        let current = tuning
        var all = tuningByPack
        for pack in PackCatalog.bundled { all[pack.id] = current == KeyboardTuning() ? nil : current }
        tuningByPack = all
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let monitor = InputMonitor()
    @ObservationIgnored private let audio = AudioPlayer()
    @ObservationIgnored private var gate = PlaybackGate()
    @ObservationIgnored private let triggers = TriggerMonitor()
    @ObservationIgnored private let deviceList = DeviceListObserver()
    @ObservationIgnored private var lastSnapshot = TriggerSnapshot()
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var healthTimer: Timer?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var awake = true
    @ObservationIgnored private var sessionActive = true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "enabled": true, "clicks": false, "volume": 0.65, "bass": 0, "treble": 0,
            "stereoWidth": 0.4, "spatialMode": SpatialMode.automatic.rawValue,
            "ignoreSynthetic": true, "modifierSounds": true, "returnDing": false, "scrollSounds": false,
        ])
        triggerSettings = defaults.data(forKey: "sleepTriggers")
            .flatMap { try? JSONDecoder().decode(TriggerSettings.self, from: $0) } ?? TriggerSettings()
        returnDing = defaults.bool(forKey: "returnDing")
        scrollSounds = defaults.bool(forKey: "scrollSounds")
        ignoreSynthetic = defaults.bool(forKey: "ignoreSynthetic")
        modifierSounds = defaults.bool(forKey: "modifierSounds")
        enabled = defaults.bool(forKey: "enabled")
        clicks = defaults.bool(forKey: "clicks")
        volume = Self.setting(defaults.double(forKey: "volume"), in: 0...1, fallback: 0.65)
        bass = Self.setting(defaults.double(forKey: "bass"), in: -6...6, fallback: 0)
        treble = Self.setting(defaults.double(forKey: "treble"), in: -6...6, fallback: 0)
        stereoWidth = Self.setting(defaults.double(forKey: "stereoWidth"), in: 0...1, fallback: 0.4)
        spatialMode = defaults.string(forKey: "spatialMode").flatMap(SpatialMode.init(rawValue:)) ?? .automatic
        outputDeviceUID = defaults.string(forKey: "outputDeviceUID").flatMap { $0.isEmpty ? nil : $0 }
        profile = PackCatalog.migrate(defaults.string(forKey: "profile"))
        tuningByPack = Self.loadTuning(defaults)

        monitor.onEvent = { [weak self] event in
            guard let self, self.enabled, self.volume > 0, self.triggerReasons.isEmpty, self.gate.allows(event) else { return }
            guard self.audio.play(event, pack: self.profile) else { return }
            switch event {
            case let .key(code, .down):
                self.onPlayed?(.key, self.profile)
                if self.returnDing, code == 36 || code == 76, self.audio.playDing() {
                    self.onPlayed?(.ding, self.profile)
                }
            case .click(_, .down): self.onPlayed?(.click, self.profile)
            case .scroll: self.onPlayed?(.scroll, self.profile)
            default: break
            }
        }
        monitor.ignoresSynthetic = ignoreSynthetic
        gate.modifierSounds = modifierSounds
        triggers.watchesFocus = triggerSettings.focus
        triggers.onChange = { [weak self] snapshot in self?.updateTriggers(snapshot) }
        audio.selectedPack = profile
        audio.onOutputChange = { [weak self] failed in self?.audioUnavailable = failed }
        audio.onSpatialChange = { [weak self] spatial in self?.spatialActive = spatial }
        updateMix()
        audio.updateTuning(tuning)
        audio.update(stereoWidth: stereoWidth)
        audio.update(spatialMode: spatialMode)
        audio.update(outputDeviceUID: outputDeviceUID)
    }

    func start() {
        guard healthTimer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshInput()
                self?.audio.sleepIfIdle()
                self?.triggers.refresh()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer

        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.workspaceChanged(name) }
            }
        }
        triggers.start()
        refreshOutputDevices()
        deviceList.start { [weak self] in self?.refreshOutputDevices() }
        refreshInput()
    }

    func refreshOutputDevices() {
        let devices = AudioDevices.outputs()
        if devices != outputDevices { outputDevices = devices }
    }

    /// Recomputes the automatic pauses from a system snapshot.
    func updateTriggers(_ snapshot: TriggerSnapshot) {
        lastSnapshot = snapshot
        let reasons = SleepTriggers.reasons(snapshot, settings: triggerSettings)
        if reasons != triggerReasons { triggerReasons = reasons }
        let summary = PauseReason.summary(of: reasons)
        if summary != pauseSummary { pauseSummary = summary }
    }

    /// Turns the Focus trigger on after macOS authorizes reading Focus; otherwise leaves it off
    /// and sets `focusUnavailable`.
    func enableFocusTrigger() {
        FocusStatus.requestAuthorization { [weak self] granted in
            guard let self else { return }
            self.focusUnavailable = !granted
            if granted { self.triggerSettings.focus = true }
        }
    }

    func addExcludedApp(bundleID: String) {
        guard !bundleID.isEmpty, !triggerSettings.excludedApps.contains(bundleID) else { return }
        triggerSettings.excludedApps.append(bundleID)
    }

    func removeExcludedApp(bundleID: String) {
        triggerSettings.excludedApps.removeAll { $0 == bundleID }
    }

    func stop() {
        healthTimer?.invalidate()
        healthTimer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        triggers.stop()
        deviceList.stop()
        suspendPlayback()
    }

    func refreshInput() {
        guard enabled, awake, sessionActive else { return }
        let previous = inputStatus
        inputStatus = monitor.start(clicks: clicks, scroll: scrollSounds)
        if inputStatus == .listening, previous != .listening {
            // The engine starts with the first sound and sleeps when idle; only the samples are loaded now.
            audio.preload()
        } else if previous == .listening, inputStatus != .listening, previewing == nil {
            audio.stop()
        }
    }

    func requestAccess() {
        monitor.requestAccess()
        retryInput()
    }

    func retryInput() {
        monitor.stop()
        refreshInput()
    }

    func openInputSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// "Hello world", then Delete and Return: (keycode, ms before the press, ms before the release).
    private static let previewTyping: [(code: UInt16, down: Int, up: Int)] = [
        (4, 0, 67), (14, 39, 57), (37, 24, 63), (37, 39, 57), (31, 24, 63), (49, 55, 83), (13, 78, 56),
        (31, 24, 63), (15, 39, 57), (37, 24, 63), (2, 39, 57), (51, 46, 55), (36, 100, 81),
    ]

    func preview(_ pack: String) {
        if previewing == pack {
            endPreview()
            return
        }
        previewTask?.cancel()
        previewing = nil
        let typing = Self.previewTyping
        // A preview sounds like the pack will once selected, with its own tuning.
        audio.updateTuning(tuning(for: pack))
        guard audio.play(.key(code: typing[0].code, stroke: .down), pack: pack) else {
            audio.updateTuning(tuning)
            return
        }
        previewing = pack
        previewTask = Task { [weak self] in
            for (index, key) in typing.enumerated() {
                let strokes: [(Int, Stroke)] = index == 0 ? [(key.up, .up)] : [(key.down, .down), (key.up, .up)]
                for (delay, stroke) in strokes {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    self.audio.play(.key(code: key.code, stroke: stroke), pack: pack)
                }
            }
            try? await Task.sleep(for: .milliseconds(140))
            if !Task.isCancelled { self?.endPreview() }
        }
    }

    private func endPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewing = nil
        audio.updateTuning(tuning)
        if inputStatus != .listening { audio.stop() }
    }

    private func updateMix() {
        audio.update(volume: volume, bass: bass, treble: treble)
    }

    private func workspaceChanged(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: awake = false
        case NSWorkspace.didWakeNotification: awake = true
        case NSWorkspace.sessionDidResignActiveNotification: sessionActive = false
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionActive = true
        default: return
        }
        if awake, sessionActive {
            refreshInput()
        } else {
            suspendPlayback()
        }
    }

    private func suspendPlayback() {
        previewTask?.cancel()
        previewTask = nil
        if previewing != nil { audio.updateTuning(tuning) }
        previewing = nil
        monitor.stop()
        audio.stop()
        inputStatus = .paused
    }

    private static let tuningKey = "keyboardTuningByPack"
    private static let legacyTuningKey = "keyboardTuning"

    /// Per-pack tuning from `defaults`. A tuning saved by earlier versions, shared by every pack,
    /// is copied to all bundled packs once and its key removed.
    private static func loadTuning(_ defaults: UserDefaults) -> [String: KeyboardTuning] {
        let decoder = JSONDecoder()
        var saved: [String: KeyboardTuning] = [:]
        if let data = defaults.data(forKey: tuningKey) {
            saved = (try? decoder.decode([String: KeyboardTuning].self, from: data)) ?? [:]
        } else if let data = defaults.data(forKey: legacyTuningKey),
                  let shared = try? decoder.decode(KeyboardTuning.self, from: data) {
            for pack in PackCatalog.bundled { saved[pack.id] = shared }
            defaults.set(try? JSONEncoder().encode(saved), forKey: tuningKey)
        }
        defaults.removeObject(forKey: legacyTuningKey)
        return saved.compactMapValues { tuning in
            var tuning = tuning
            tuning.foam = setting(tuning.foam, in: 0...1, fallback: 0)
            tuning.stops = setting(tuning.stops, in: 0...1, fallback: 0)
            tuning.stabilizers = setting(tuning.stabilizers, in: 0...1, fallback: 0)
            return tuning == KeyboardTuning() ? nil : tuning
        }
    }

    private static func setting(_ value: Double, in range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}
