import AVFAudio
import CoreAudio

@MainActor
final class AudioPlayer {
    var onOutputChange: ((Bool) -> Void)?

    private lazy var library = SoundLibrary()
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
    private var lastSample = 0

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

    func prepare() {
        retryAfter = 0
        _ = runningGraph()
    }

    func updateTuning(_ tuning: KeyboardTuning) {
        self.tuning = tuning
        graph?.setTuning(tuning)
    }

    @discardableResult
    func play(_ profile: SwitchProfile, _ key: SoundKey, _ stroke: Stroke) -> Bool {
        guard let graph = runningGraph() else { return false }
        let buffers = library.buffers(profile, key, stroke)
        guard !buffers.isEmpty else { return false }
        if buffers.count > 1 {
            lastSample = (lastSample + Int.random(in: 1..<buffers.count)) % buffers.count
        }
        graph.play(buffers[buffers.count == 1 ? 0 : lastSample], key: key, stroke: stroke)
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
        let candidate = AudioGraph(format: library.format)
        candidate.setMix(volume: volume, bass: bass, treble: treble)
        candidate.setTuning(tuning)
        do {
            try candidate.start()
        } catch {
            retryAfter = ProcessInfo.processInfo.systemUptime + 1
            setOutputFailed(true)
            return nil
        }

        graph = candidate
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
    let id = UUID()
    let engine = AVAudioEngine()
    private let eq = AVAudioUnitEQ(numberOfBands: 2)
    private let keyboardEQ = AVAudioUnitEQ(numberOfBands: 4)
    private let voices = (0..<16).map { _ in AVAudioPlayerNode() }
    private let clickVoices = (0..<4).map { _ in AVAudioPlayerNode() }
    private var nextVoice = 0
    private var nextClickVoice = 0
    private var tuning = KeyboardTuning()

    init(format: AVAudioFormat) {
        let voiceMixer = AVAudioMixerNode()
        let keyboardMixer = AVAudioMixerNode()
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)!
        engine.attach(voiceMixer)
        engine.attach(keyboardMixer)
        engine.attach(keyboardEQ)
        engine.attach(eq)
        engine.connect(keyboardMixer, to: keyboardEQ, format: stereo)
        engine.connect(keyboardEQ, to: voiceMixer, format: stereo)
        engine.connect(voiceMixer, to: eq, format: stereo)
        engine.connect(eq, to: engine.mainMixerNode, format: stereo)
        for voice in voices {
            engine.attach(voice)
            engine.connect(voice, to: keyboardMixer, format: format)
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
        engine.mainMixerNode.outputVolume = Float(volume * 0.68)
        eq.bands[0].gain = Float(bass)
        eq.bands[1].gain = Float(treble)
    }

    func start() throws {
        engine.prepare()
        try engine.start()
        for voice in voices + clickVoices { voice.play() }
    }

    func play(_ buffer: AVAudioPCMBuffer, key: SoundKey = .standard, stroke: Stroke = .down) {
        let voice: AVAudioPlayerNode
        if key.isClick {
            voice = clickVoices[nextClickVoice]
            nextClickVoice = (nextClickVoice + 1) % clickVoices.count
        } else {
            voice = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voices.count
        }
        voice.volume = tuning.gain(for: key, stroke: stroke)
        voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    func stop() {
        for voice in voices + clickVoices { voice.stop() }
        engine.stop()
    }
}
