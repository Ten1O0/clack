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
    var showsSoundSettings = false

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
    var tuning: KeyboardTuning {
        didSet {
            defaults.set(try? JSONEncoder().encode(tuning), forKey: "keyboardTuning")
            audio.updateTuning(tuning)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let monitor = InputMonitor()
    @ObservationIgnored private let audio = AudioPlayer()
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
        ])
        enabled = defaults.bool(forKey: "enabled")
        clicks = defaults.bool(forKey: "clicks")
        volume = Self.setting(defaults.double(forKey: "volume"), in: 0...1, fallback: 0.65)
        bass = Self.setting(defaults.double(forKey: "bass"), in: -6...6, fallback: 0)
        treble = Self.setting(defaults.double(forKey: "treble"), in: -6...6, fallback: 0)
        stereoWidth = Self.setting(defaults.double(forKey: "stereoWidth"), in: 0...1, fallback: 0.4)
        spatialMode = defaults.string(forKey: "spatialMode").flatMap(SpatialMode.init(rawValue:)) ?? .automatic
        profile = PackCatalog.migrate(defaults.string(forKey: "profile"))
        var savedTuning = defaults.data(forKey: "keyboardTuning")
            .flatMap { try? JSONDecoder().decode(KeyboardTuning.self, from: $0) } ?? KeyboardTuning()
        savedTuning.foam = Self.setting(savedTuning.foam, in: 0...1, fallback: 0)
        savedTuning.stops = Self.setting(savedTuning.stops, in: 0...1, fallback: 0)
        savedTuning.stabilizers = Self.setting(savedTuning.stabilizers, in: 0...1, fallback: 0)
        tuning = savedTuning

        monitor.onEvent = { [weak self] event in
            guard let self, self.enabled, self.volume > 0 else { return }
            self.audio.play(event, pack: self.profile)
        }
        audio.selectedPack = profile
        audio.onOutputChange = { [weak self] failed in self?.audioUnavailable = failed }
        audio.onSpatialChange = { [weak self] spatial in self?.spatialActive = spatial }
        updateMix()
        audio.updateTuning(tuning)
        audio.update(stereoWidth: stereoWidth)
        audio.update(spatialMode: spatialMode)
    }

    func start() {
        guard healthTimer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshInput() }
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
        refreshInput()
    }

    func stop() {
        healthTimer?.invalidate()
        healthTimer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        suspendPlayback()
    }

    func refreshInput() {
        guard enabled, awake, sessionActive else { return }
        let previous = inputStatus
        inputStatus = monitor.start(clicks: clicks)
        if inputStatus == .listening, previous != .listening {
            audio.prepare()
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
        guard audio.play(.key(code: typing[0].code, stroke: .down), pack: pack) else { return }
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
        previewing = nil
        monitor.stop()
        audio.stop()
        inputStatus = .paused
    }

    private static func setting(_ value: Double, in range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}
