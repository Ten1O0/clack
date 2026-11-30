import AppKit
import CoreGraphics
import Observation

@MainActor
@Observable
final class TactoController {
    private(set) var inputStatus: InputStatus = .paused
    private(set) var audioUnavailable = false
    private(set) var previewing: SwitchProfile?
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
    var profile: SwitchProfile {
        didSet { defaults.set(profile.rawValue, forKey: "profile") }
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
        defaults.register(defaults: ["enabled": true, "clicks": false, "volume": 0.65, "bass": 0, "treble": 0])
        enabled = defaults.bool(forKey: "enabled")
        clicks = defaults.bool(forKey: "clicks")
        volume = Self.setting(defaults.double(forKey: "volume"), in: 0...1, fallback: 0.65)
        bass = Self.setting(defaults.double(forKey: "bass"), in: -6...6, fallback: 0)
        treble = Self.setting(defaults.double(forKey: "treble"), in: -6...6, fallback: 0)
        profile = defaults.string(forKey: "profile").flatMap(SwitchProfile.init(rawValue:)) ?? .cream
        var savedTuning = defaults.data(forKey: "keyboardTuning")
            .flatMap { try? JSONDecoder().decode(KeyboardTuning.self, from: $0) } ?? KeyboardTuning()
        savedTuning.foam = Self.setting(savedTuning.foam, in: 0...1, fallback: 0)
        savedTuning.stops = Self.setting(savedTuning.stops, in: 0...1, fallback: 0)
        savedTuning.stabilizers = Self.setting(savedTuning.stabilizers, in: 0...1, fallback: 0)
        tuning = savedTuning

        monitor.onStroke = { [weak self] key, stroke in
            guard let self, self.enabled, self.volume > 0 else { return }
            self.audio.play(self.profile, key, stroke)
        }
        audio.onOutputChange = { [weak self] failed in self?.audioUnavailable = failed }
        updateMix()
        audio.updateTuning(tuning)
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

    func preview(_ profile: SwitchProfile) {
        if previewing == profile {
            endPreview()
            return
        }
        previewTask?.cancel()
        previewing = nil
        guard audio.play(profile, .standard, .down) else { return }
        previewing = profile
        previewTask = Task { [weak self] in
            let strikes: [(Int, SoundKey, Stroke)] = [
                (67, .standard, .up), (39, .standard, .down), (57, .standard, .up),
                (55, .space, .down), (83, .space, .up), (78, .standard, .down),
                (56, .standard, .up), (24, .standard, .down), (63, .standard, .up),
                (46, .delete, .down), (55, .delete, .up),
                (100, .enter, .down), (81, .enter, .up),
            ]
            for (delay, key, stroke) in strikes {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.audio.play(profile, key, stroke)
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
