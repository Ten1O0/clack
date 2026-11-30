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
    private var deviceObserver: AudioObjectPropertyListenerBlock?
    private var rebuildTask: Task<Void, Never>?
    private var retryAfter: TimeInterval = 0
    private var outputFailed = false
    private var volume: Double = 0.65
    private var bass: Double = 0
    private var treble: Double = 0
    private var tuning = KeyboardTuning()
    private var stereoWidth = 0.4
    private var spatialMode = SpatialMode.automatic
    private var picker = VariationPicker()
    private var random = SeededRandom(seed: UInt64(Date().timeIntervalSince1970 * 1_000_000))

    private static var defaultOutput: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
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
        if let graph, graph.spatial != spatialMode.isActive {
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
        }
        guard !buffers.isEmpty else { return false }
        let index = picker.next(count: buffers.count, slot: slot, using: &random)
        let jitter = Float.random(in: -SampleVariants.gainJitterDB...SampleVariants.gainJitterDB, using: &random)
        graph.play(buffers[index], key: key, stroke: stroke, gainJitterDB: jitter, x: x)
        return true
    }

    func stop() {
        rebuildTask?.cancel()
        rebuildTask = nil
        if let deviceObserver {
            var address = Self.defaultOutput
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceObserver
            )
            self.deviceObserver = nil
        }
        discardGraph()
        retryAfter = 0
        setOutputFailed(false)
    }

    private func runningGraph() -> AudioGraph? {
        if let graph, graph.engine.isRunning { return graph }
        if ProcessInfo.processInfo.systemUptime < retryAfter { return nil }

        observeDefaultDevice()
        discardGraph()
        let spatial = spatialMode.isActive
        let candidate = AudioGraph(format: bank.format, spatial: spatial)
        candidate.setMix(volume: volume, bass: bass, treble: treble)
        candidate.setTuning(tuning)
        candidate.setStereoWidth(stereoWidth)
        do {
            try candidate.start()
        } catch {
            retryAfter = ProcessInfo.processInfo.systemUptime + 1
            setOutputFailed(true)
            return nil
        }

        graph = candidate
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

    private func observeDefaultDevice() {
        guard deviceObserver == nil else { return }
        var address = Self.defaultOutput
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
        ) == noErr {
            deviceObserver = listener
        }
    }

    private func scheduleRebuild() {
        guard deviceObserver != nil || graph != nil else { return }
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
        graph?.stop()
        graph = nil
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
        for voice in clickVoices {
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

    func start() throws {
        let output = engine.isInManualRenderingMode ? nil : engine.outputNode.audioUnit
        if let output { requestOutputBuffer(output) }
        engine.prepare()
        try engine.start()
        if let output, let frames = outputBufferFrames(output) {
            Self.log.notice("Output buffer \(frames, privacy: .public) frames")
        }
        for voice in voices + clickVoices { voice.play() }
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

    func stop() {
        for voice in voices + clickVoices { voice.stop() }
        engine.stop()
    }
}
