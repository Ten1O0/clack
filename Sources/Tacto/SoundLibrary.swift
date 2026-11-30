import AVFAudio

enum SoundKey: String, CaseIterable, Hashable {
    case standard, space, enter, delete, modifier, primaryClick, secondaryClick

    init(keyCode: UInt16) {
        switch keyCode {
        case 49: self = .space
        case 36, 52, 76: self = .enter
        case 51, 117: self = .delete
        case 54...63: self = .modifier
        default: self = .standard
        }
    }

    var isClick: Bool { self == .primaryClick || self == .secondaryClick }
}

enum Stroke: CaseIterable, Hashable {
    case down, up
}

struct SoundLibrary {
    static let sampleRate: Double = 48_000

    let format: AVAudioFormat
    let recordings: RecordedSoundLibrary
    private var samples: [SampleKey: [AVAudioPCMBuffer]] = [:]

    init() {
        format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)!
        recordings = RecordedSoundLibrary(format: format)
        var random = SampleRandom()
        for profile in SynthesisProfile.allCases {
            for key in SoundKey.allCases where !key.isClick || profile == .linear {
                for stroke in Stroke.allCases {
                    samples[SampleKey(profile: profile, key: key, stroke: stroke)] = (0..<5).map { _ in
                        makeSample(profile, key, stroke, random: &random)
                    }
                }
            }
        }
    }

    func buffers(_ profile: SwitchProfile, _ key: SoundKey, _ stroke: Stroke) -> [AVAudioPCMBuffer] {
        let recorded = recordings.buffers(profile, key, stroke)
        if !recorded.isEmpty { return recorded }
        return samples[SampleKey(profile: key.isClick ? .linear : profile.synthesis, key: key, stroke: stroke)] ?? []
    }

    private struct SampleKey: Hashable {
        let profile: SynthesisProfile
        let key: SoundKey
        let stroke: Stroke
    }

    private func makeSample(
        _ profile: SynthesisProfile,
        _ key: SoundKey,
        _ stroke: Stroke,
        random: inout SampleRandom
    ) -> AVAudioPCMBuffer {
        let voice = SoundVoice(profile: profile, key: key, stroke: stroke)
        let frameCount = Int(voice.duration * Self.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount))!
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let data = buffer.floatChannelData![0]

        // Damped resonances model the keycap and case. Short filtered noise bursts model the impacts.
        let pitch = 1 + 0.065 * random.next()
        var body = Resonance(hertz: voice.bodyFrequency * pitch, decay: voice.bodyDecay)
        var shell = Resonance(hertz: voice.shellFrequency * pitch, decay: voice.shellDecay)
        let contactScale = 1 + 0.16 * random.next()
        let rebound = Int((voice.reboundTime + 0.0008 * random.next()) * Self.sampleRate)
        var noise = 0.0
        var contact = 0.0
        var reboundContact = 0.0

        for frame in 0..<frameCount {
            let white = random.next()
            noise += voice.noiseFilter * (white - noise)
            if frame == 0 { contact = 1 }
            if frame == rebound { reboundContact = 1 }
            let impact = frame == 0 ? 1.0 : 0.0
            let bounce = frame == rebound ? voice.reboundLevel : 0
            let resonances = voice.bodyLevel * body.next(impact - 0.3 * bounce)
                + voice.shellLevel * shell.next(impact + bounce)
            let scrape = contactScale * voice.noiseLevel * (0.76 * noise + 0.24 * white)
                * (contact + reboundContact * voice.reboundLevel)
            let fade = min(1, Double(frameCount - 1 - frame) / 180)
            data[frame] = Float(voice.gain * fade * (resonances + scrape))
            contact *= voice.contactDecay
            reboundContact *= 0.973
        }
        return buffer
    }
}

private struct SoundVoice {
    var bodyFrequency: Double
    var shellFrequency: Double
    var bodyDecay: Double
    var shellDecay: Double
    var bodyLevel: Double
    var shellLevel: Double
    var noiseLevel: Double
    var noiseFilter: Double
    var contactDecay: Double
    var reboundTime: Double
    var reboundLevel: Double
    var duration = 0.068
    var gain = 1.0

    init(profile: SynthesisProfile, key: SoundKey, stroke: Stroke) {
        switch profile {
        case .linear:
            self = .init(480, 1_630, 0.008, 0.0032, 0.21, 0.13, 0.28, 0.20, 0.974, 0.0047, 0.13)
        case .tactile:
            self = .init(650, 2_370, 0.0045, 0.0024, 0.17, 0.23, 0.43, 0.34, 0.953, 0.0033, 0.29)
        case .clicky:
            self = .init(710, 3_540, 0.0045, 0.0036, 0.11, 0.27, 0.53, 0.64, 0.948, 0.0054, 0.77)
        case .deep:
            self = .init(258, 975, 0.014, 0.0055, 0.29, 0.11, 0.33, 0.14, 0.980, 0.0061, 0.19)
            duration = 0.092
        }

        switch key {
        case .space:
            bodyFrequency *= 0.67
            shellFrequency *= 0.78
            bodyDecay *= 1.3
            bodyLevel *= 1.19
            duration += 0.014
        case .enter:
            bodyFrequency *= 0.82
            shellFrequency *= 0.91
            reboundLevel += 0.08
        case .delete:
            bodyFrequency *= 0.94
            shellFrequency *= 1.19
            noiseLevel *= 0.91
        case .modifier:
            bodyLevel *= 0.86
            shellFrequency *= 1.08
            gain *= 0.88
        case .primaryClick, .secondaryClick:
            let isPrimary = key == .primaryClick
            bodyFrequency = isPrimary ? 1_240 : 1_540
            shellFrequency = isPrimary ? 4_150 : 3_700
            bodyDecay = 0.0028
            shellDecay = 0.0014
            bodyLevel = 0.12
            shellLevel = 0.21
            noiseLevel = 0.54
            noiseFilter = 0.72
            contactDecay = 0.946
            reboundTime = 0.0036
            reboundLevel = 0.27
            duration = 0.036
        case .standard:
            break
        }

        if stroke == .up {
            bodyFrequency *= 1.18
            shellFrequency *= 1.12
            bodyDecay *= 0.67
            shellDecay *= 0.77
            bodyLevel *= 0.67
            contactDecay -= 0.011
            reboundLevel *= 0.53
            gain *= 0.73
            duration *= 0.73
        }
    }

    private init(
        _ bodyFrequency: Double, _ shellFrequency: Double,
        _ bodyDecay: Double, _ shellDecay: Double,
        _ bodyLevel: Double, _ shellLevel: Double,
        _ noiseLevel: Double, _ noiseFilter: Double, _ contactDecay: Double,
        _ reboundTime: Double, _ reboundLevel: Double
    ) {
        self.bodyFrequency = bodyFrequency
        self.shellFrequency = shellFrequency
        self.bodyDecay = bodyDecay
        self.shellDecay = shellDecay
        self.bodyLevel = bodyLevel
        self.shellLevel = shellLevel
        self.noiseLevel = noiseLevel
        self.noiseFilter = noiseFilter
        self.contactDecay = contactDecay
        self.reboundTime = reboundTime
        self.reboundLevel = reboundLevel
    }
}

private struct Resonance {
    let damping: Double
    let coefficient: Double
    let scale: Double
    var previous = 0.0
    var beforePrevious = 0.0

    init(hertz: Double, decay: Double) {
        let angle = 2 * Double.pi * hertz / SoundLibrary.sampleRate
        let radius = exp(-1 / (decay * SoundLibrary.sampleRate))
        damping = radius * radius
        coefficient = 2 * radius * cos(angle)
        scale = sin(angle)
    }

    mutating func next(_ impulse: Double) -> Double {
        let sample = impulse * scale + coefficient * previous - damping * beforePrevious
        beforePrevious = previous
        previous = sample
        return sample
    }
}

private struct SampleRandom {
    var state: UInt64 = 0xAB83D1276824702C

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return Double(state >> 40) / 8_388_608 - 1
    }
}
