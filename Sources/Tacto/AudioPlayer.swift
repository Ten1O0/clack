import AVFAudio
import AudioToolbox
import CoreAudio
import os

@MainActor
final class AudioPlayer {
    var onOutputChange: ((Bool) -> Void)?
    /// Called with whether the graph that just started is spatial.
    var onSpatialChange: ((Bool) -> Void)?

    private static let log = Logger(subsystem: "local.tacto.keyboard", category: "Audio")

    private let bank = SoundBank(format: PackCatalog.format)
    private var graph: AudioGraph?
    private var engineObserver: NSObjectProtocol?
    /// Listeners on the system object (default output, device list).
    private var hardwareObservers: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    /// Listener on the data source of the device in use (headphones plugged into the built-in jack).
    private var dataSourceObserver: (device: AudioDeviceID, block: AudioObjectPropertyListenerBlock)?
    private var outputDeviceUID: String?
    /// Device the running graph plays through; `nil` while no graph runs.
    private var currentOutput: AudioDeviceID?
    private var rebuildTask: Task<Void, Never>?
    private var retryAfter: TimeInterval = 0
    private var outputFailed = false
    private var volume: Double = 0.65
    private var bass: Double = 0
    private var treble: Double = 0
    private var tuning = KeyboardTuning()
    /// Keyboard tuning applied to new graphs and to the running one.
    var tuningInUse: KeyboardTuning { tuning }
    private var stereoWidth = 0.4
    private var spatialMode = SpatialMode.automatic
    private var picker = VariationPicker()
    private var random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970 * 1_000_000))
    /// Finds the connected device for the saved output UID. Replaceable in tests to simulate a
    /// device that disappears between listing and starting.
    var resolveOutput: (String?) -> OutputDevice? = { uid in AudioDevices.resolve(uid: uid, in: AudioDevices.outputs()) }
    private let idleTimeout: TimeInterval
    private let now: () -> TimeInterval
    private var lastActivity: TimeInterval = 0

    /// - Parameters:
    ///   - idleTimeout: seconds without sounds after which `sleepIfIdle()` stops the engine, so a
    ///     running audio device doesn't keep the Mac (or Bluetooth headphones) awake.
    ///   - now: monotonic clock, injectable for tests.
    init(
        idleTimeout: TimeInterval = 30,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.idleTimeout = idleTimeout
        self.now = now
    }

    /// Whether an audio graph is running.
    var isAwake: Bool { graph != nil }

    /// Stops the engine and its device listeners after `idleTimeout` seconds without sounds.
    /// The next `play` builds a new graph.
    func sleepIfIdle() {
        guard graph != nil, now() - lastActivity > idleTimeout else { return }
        Self.log.notice("Audio engine asleep after \(Int(self.idleTimeout), privacy: .public) s without sounds")
        stop()
    }

    /// Loads the selected pack without starting the engine.
    func preload() {
        _ = bank.pack(bank.selected)
    }

    private static func systemAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static var dataSourceAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    func update(volume: Double, bass: Double, treble: Double) {
        self.volume = volume
        self.bass = bass
        self.treble = treble
        graph?.setMix(volume: volume, bass: bass, treble: treble)
    }

    func update(stereoWidth: Double) {
        self.stereoWidth = stereoWidth
        graph?.setStereoWidth(stereoWidth)
    }

    /// Rebuilds the running graph when the mode changes whether it should be spatial.
    func update(spatialMode: SpatialMode) {
        self.spatialMode = spatialMode
        if let graph, graph.spatial != spatialMode.isActive(output: currentOutput) {
            discardGraph()
            prepare()
        }
    }

    /// Plays through the device saved as `uid`, or the system output when it is `nil` or not connected.
    func update(outputDeviceUID uid: String?) {
        guard uid != outputDeviceUID else { return }
        outputDeviceUID = uid
        if graph != nil {
            discardGraph()
            prepare()
        }
    }

    /// Pack that stays loaded while other packs are previewed.
    var selectedPack: String {
        get { bank.selected }
        set {
            bank.selected = newValue
            _ = bank.pack(newValue)
        }
    }

    /// Recorded clicks, scroll ticks and bell, loaded with the player. `nil` without them.
    var extras: ExtrasPack? { bank.extras }

    func prepare() {
        retryAfter = 0
        _ = bank.pack(bank.selected)
        _ = runningGraph()
    }

    func updateTuning(_ tuning: KeyboardTuning) {
        self.tuning = tuning
        graph?.setTuning(tuning)
    }

    @discardableResult
    func play(_ event: InputEvent, pack: String) -> Bool {
        guard let graph = runningGraph() else { return false }
        let key: SoundKey
        let stroke: Stroke
        let buffers: [AVAudioPCMBuffer]
        let slot: String
        var x: Double?
        switch event {
        case let .key(code, keyStroke):
            key = SoundKey(keyCode: code)
            stroke = keyStroke
            buffers = bank.pack(pack)?.buffers(keyCode: code, stroke: stroke) ?? []
            slot = "\(code)-\(stroke)"
            x = KeyLayout.position(for: code)?.x
        case let .click(primary, clickStroke):
            key = primary ? .primaryClick : .secondaryClick
            stroke = clickStroke
            buffers = bank.extras?.clicks(primary: primary, stroke: stroke) ?? []
            slot = "click-\(primary ? "primary" : "secondary")-\(stroke)"
        case .scroll:
            key = .scroll
            stroke = .down
            buffers = bank.extras?.scroll ?? []
            slot = "scroll"
        }
        guard !buffers.isEmpty else { return false }
        lastActivity = now()
        let index = picker.next(count: buffers.count, slot: slot, using: &random)
        let jitter = Float.random(in: -SampleVariants.gainJitterDB...SampleVariants.gainJitterDB, using: &random)
        graph.play(buffers[index], key: key, stroke: stroke, gainJitterDB: jitter, x: x)
        return true
    }

    /// Plays the typewriter bell 6 dB below the keys. Returns whether it played.
    @discardableResult
    func playDing() -> Bool {
        guard let ding = bank.extras?.ding, let graph = runningGraph() else { return false }
        lastActivity = now()
        graph.playDing(ding, gain: Self.dingGain)
        return true
    }

    /// −6 dB.
    static let dingGain: Float = 0.5

    func stop() {
        rebuildTask?.cancel()
        rebuildTask = nil
        for observer in hardwareObservers {
            var address = observer.address
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, observer.block
            )
        }
        hardwareObservers.removeAll()
        discardGraph()
        retryAfter = 0
        setOutputFailed(false)
    }

    private func runningGraph() -> AudioGraph? {
        if let graph, graph.engine.isRunning { return graph }
        if ProcessInfo.processInfo.systemUptime < retryAfter { return nil }

        observeHardware()
        discardGraph()
        let chosen = resolveOutput(outputDeviceUID)
        var started = startGraph(on: chosen?.id)
        if started == nil, let chosen {
            // The chosen device can vanish between listing and starting: play on the system output
            // instead of dropping the stroke. A later rebuild tries the chosen device again.
            Self.log.error("Output \(chosen.name, privacy: .public) did not start; using the system output")
            started = startGraph(on: nil)
        }
        guard let (candidate, output) = started else {
            retryAfter = ProcessInfo.processInfo.systemUptime + 1
            setOutputFailed(true)
            return nil
        }
        let spatial = candidate.spatial

        graph = candidate
        currentOutput = output
        if let output { observeDataSource(of: output) }
        Self.log.notice("Spatial graph \(spatial ? "on" : "off", privacy: .public)")
        onSpatialChange?(spatial)
        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: candidate.engine, queue: nil
        ) { [weak self, id = candidate.id] _ in
            // The notification originates on an internal audio queue. Rebuild after it returns.
            Task { @MainActor [weak self] in
                if self?.graph?.id == id { self?.scheduleRebuild() }
            }
        }
        setOutputFailed(false)
        return candidate
    }

    /// Builds and starts a graph on `device` (`nil`: the system output). Returns it with the
    /// device it plays through, or `nil` if the engine did not start.
    private func startGraph(on device: AudioDeviceID?) -> (AudioGraph, AudioDeviceID?)? {
        let output = device ?? AudioDevices.defaultOutput()
        let candidate = AudioGraph(format: bank.format, spatial: spatialMode.isActive(output: output))
        candidate.setMix(volume: volume, bass: bass, treble: treble)
        candidate.setTuning(tuning)
        candidate.setStereoWidth(stereoWidth)
        do {
            try candidate.start(device: device)
            return (candidate, output)
        } catch {
            candidate.stop()
            return nil
        }
    }

    /// Rebuilds the graph when the default output changes or a device is connected or removed
    /// (the saved output may have come back or gone away).
    private func observeHardware() {
        guard hardwareObservers.isEmpty else { return }
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = Self.systemAddress(selector)
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.scheduleRebuild() }
            }
            if AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
            ) == noErr {
                hardwareObservers.append((address, listener))
            }
        }
    }

    /// Headphones plugged into a built-in jack change the device's data source, not the device,
    /// so automatic spatial audio listens for it explicitly.
    private func observeDataSource(of device: AudioDeviceID) {
        guard dataSourceObserver?.device != device else { return }
        removeDataSourceObserver()
        var address = Self.dataSourceAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
        if AudioObjectAddPropertyListenerBlock(device, &address, .main, listener) == noErr {
            dataSourceObserver = (device, listener)
        }
    }

    private func removeDataSourceObserver() {
        guard let observer = dataSourceObserver else { return }
        var address = Self.dataSourceAddress
        AudioObjectRemovePropertyListenerBlock(observer.device, &address, .main, observer.block)
        dataSourceObserver = nil
    }

    /// Rebuilds a running graph after device changes settle. A sleeping player stays asleep:
    /// the next stroke builds its graph with the current devices anyway.
    private func scheduleRebuild() {
        guard graph != nil || rebuildTask != nil else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, !Task.isCancelled else { return }
            self.rebuildTask = nil
            self.discardGraph()
            self.prepare()
        }
    }

    private func discardGraph() {
        if let engineObserver {
            NotificationCenter.default.removeObserver(engineObserver)
            self.engineObserver = nil
        }
        removeDataSourceObserver()
        graph?.stop()
        graph = nil
        currentOutput = nil
    }

    private func setOutputFailed(_ value: Bool) {
        guard value != outputFailed else { return }
        outputFailed = value
        onOutputChange?(value)
    }
}

@MainActor
final class AudioGraph {
    private static let log = Logger(subsystem: "local.tacto.keyboard", category: "Audio")

    let id = UUID()
    let engine = AVAudioEngine()
    private let eq = AVAudioUnitEQ(numberOfBands: 2)
    private let keyboardEQ = AVAudioUnitEQ(numberOfBands: 4)
    /// Keeps bursts of overlapping strokes below full scale.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private let voiceMixer = AVAudioMixerNode()
    private let voices = (0..<16).map { _ in AVAudioPlayerNode() }
    private let clickVoices = (0..<4).map { _ in AVAudioPlayerNode() }
    /// The bell rings for almost a second; its own voice keeps clicks from cutting it short.
    private let dingVoice = AVAudioPlayerNode()
    private var nextVoice = 0
    private var nextClickVoice = 0
    private var tuning = KeyboardTuning()
    private var stereoWidth = 0.4
    /// Keyboard voices are placed in 3D (HRTF) instead of panned.
    let spatial: Bool

    /// `format` must be mono: panning and HRTF placement only apply to mono sources.
    init(format: AVAudioFormat, spatial: Bool = false) {
        self.spatial = spatial
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)!
        engine.attach(voiceMixer)
        engine.attach(keyboardEQ)
        engine.attach(eq)
        engine.attach(limiter)
        engine.connect(keyboardEQ, to: voiceMixer, format: stereo)
        engine.connect(voiceMixer, to: eq, format: stereo)
        engine.connect(eq, to: limiter, format: stereo)
        engine.connect(limiter, to: engine.mainMixerNode, format: stereo)
        // The limiter delays its output by its attack time: the shortest attack (1 ms instead
        // of the default 2 ms) halves that delay, and bursts still stay below full scale.
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.001, 0)

        let keyboardBus: AVAudioNode
        if spatial {
            let environment = AVAudioEnvironmentNode()
            environment.outputType = .headphones
            environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
            // Every key sits closer than the reference distance, so none is boosted or cut.
            environment.distanceAttenuationParameters.referenceDistance = 1
            environment.reverbParameters.enable = false
            // HRTF gain depends on the spectrum: untrimmed, the bundled packs land between
            // -0.4 and +2.2 dB of the panned mix. This trim centres them within ±1.5 dB.
            environment.outputVolume = 0.91
            keyboardBus = environment
        } else {
            keyboardBus = AVAudioMixerNode()
        }
        engine.attach(keyboardBus)
        engine.connect(keyboardBus, to: keyboardEQ, format: stereo)
        for voice in voices {
            engine.attach(voice)
            engine.connect(voice, to: keyboardBus, format: format)
            if spatial {
                voice.renderingAlgorithm = .HRTFHQ
                voice.sourceMode = .pointSource
            }
        }
        for voice in clickVoices + [dingVoice] {
            engine.attach(voice)
            engine.connect(voice, to: voiceMixer, format: format)
        }

        eq.bands[0].filterType = .lowShelf
        eq.bands[0].frequency = 320
        eq.bands[0].bypass = false
        eq.bands[1].filterType = .highShelf
        eq.bands[1].frequency = 2_900
        eq.bands[1].bypass = false

        let bands = keyboardEQ.bands
        bands[0].filterType = .lowShelf
        bands[0].frequency = 325
        bands[1].filterType = .parametric
        bands[1].frequency = 900
        bands[1].bandwidth = 1.6
        bands[2].filterType = .highShelf
        bands[2].frequency = 2_500
        bands[3].filterType = .parametric
        bands[3].frequency = 1_650
        bands[3].bandwidth = 1
        for band in bands { band.bypass = false }
    }

    func setTuning(_ tuning: KeyboardTuning) {
        self.tuning = tuning
        keyboardEQ.bypass = tuning == KeyboardTuning()
        keyboardEQ.bands[0].gain = tuning.bodyGain
        keyboardEQ.bands[1].gain = tuning.cavityGain
        keyboardEQ.bands[2].gain = tuning.edgeGain
        keyboardEQ.bands[3].gain = tuning.tapeGain
    }

    func setMix(volume: Double, bass: Double, treble: Double) {
        // The volume goes before the limiter, so it only acts on bursts near full scale.
        voiceMixer.outputVolume = Float(volume * 0.68)
        engine.mainMixerNode.outputVolume = 1
        eq.bands[0].gain = Float(bass)
        eq.bands[1].gain = Float(treble)
    }

    /// Stereo spread of the keyboard, `0` (mono) to `1` (leftmost key fully left).
    func setStereoWidth(_ width: Double) {
        stereoWidth = width.isFinite ? min(max(width, 0), 1) : 0
    }

    /// Starts the engine on `device`, or on the system output when it is `nil`.
    func start(device: AudioDeviceID? = nil) throws {
        let output = engine.isInManualRenderingMode ? nil : engine.outputNode.audioUnit
        if let output, var device {
            let status = AudioUnitSetProperty(
                output, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &device, UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                Self.log.error("Output device \(device, privacy: .public) refused (\(status, privacy: .public))")
            }
        }
        if let output { requestOutputBuffer(output) }
        engine.prepare()
        try engine.start()
        if let output, let frames = outputBufferFrames(output) {
            Self.log.notice("Output buffer \(frames, privacy: .public) frames")
        }
        for voice in voices + clickVoices + [dingVoice] { voice.play() }
    }

    /// Asks the output device for `LatencyBuffer.preferred` frames, within the range it accepts.
    /// A device that refuses keeps its own buffer: this only logs.
    private func requestOutputBuffer(_ unit: AudioUnit) {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioUnitGetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, &size
        ) != noErr || device == kAudioObjectUnknown {
            device = AudioDevices.defaultOutput() ?? AudioDeviceID(kAudioObjectUnknown)
        }
        let range = device == kAudioObjectUnknown ? nil : AudioDevices.bufferFrameRange(device)
        var frames = LatencyBuffer.clamp(LatencyBuffer.preferred, to: range)
        let status = AudioUnitSetProperty(
            unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0,
            &frames, UInt32(MemoryLayout<UInt32>.size)
        )
        if status != noErr {
            Self.log.error("Output buffer of \(frames, privacy: .public) frames refused (\(status, privacy: .public))")
        }
    }

    private func outputBufferFrames(_ unit: AudioUnit) -> UInt32? {
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioUnitGetProperty(
            unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, &size
        )
        return status == noErr ? frames : nil
    }

    /// Schedules `buffer` on the next free voice. `gainJitterDB` (clamped to
    /// ±`SampleVariants.gainJitterDB`) varies the level of this stroke on top of the tuning.
    /// `x` is the key's horizontal position (`KeyPosition.x`, `0...1`); `nil` plays it centred.
    func play(
        _ buffer: AVAudioPCMBuffer, key: SoundKey = .standard, stroke: Stroke = .down,
        gainJitterDB: Float = 0, x: Double? = nil
    ) {
        let voice: AVAudioPlayerNode
        if key.isClick {
            voice = clickVoices[nextClickVoice]
            nextClickVoice = (nextClickVoice + 1) % clickVoices.count
        } else {
            voice = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voices.count
            let x = x.map { $0.isFinite ? min(max($0, 0), 1) : 0.5 } ?? 0.5
            if spatial {
                voice.position = AVAudio3DPoint(x: Float((x - 0.5) * 0.6), y: -0.15, z: -0.45)
            } else {
                voice.pan = Float((x * 2 - 1) * stereoWidth)
            }
        }
        let limit = SampleVariants.gainJitterDB
        let jitter = pow(10, min(max(gainJitterDB, -limit), limit) / 20)
        voice.volume = tuning.gain(for: key, stroke: stroke) * jitter
        voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    /// Rings the bell centred, at `gain`, on its own voice.
    func playDing(_ buffer: AVAudioPCMBuffer, gain: Float) {
        dingVoice.volume = gain
        dingVoice.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    func stop() {
        for voice in voices + clickVoices + [dingVoice] { voice.stop() }
        engine.stop()
    }
}
