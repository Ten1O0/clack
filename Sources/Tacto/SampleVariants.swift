import AVFAudio

/// Pitch variants of a recording, so repeated strokes of one key never sound identical.
enum SampleVariants {
    static let cents: [Double] = [-20, 0, 20]

    /// Largest random gain change per stroke, in decibels.
    static let gainJitterDB: Float = 0.8

    /// The original buffer first, then one copy per non-zero entry of `cents`.
    static func expand(_ buffer: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
        [buffer] + cents.filter { $0 != 0 }.map { pitched(buffer, cents: $0) }
    }

    /// `buffer` resampled by `2^(cents/1200)` with cubic (Catmull-Rom) interpolation: higher
    /// pitch is shorter, lower pitch is longer. `cents == 0` returns the same buffer.
    static func pitched(_ buffer: AVAudioPCMBuffer, cents: Double) -> AVAudioPCMBuffer {
        let source = Int(buffer.frameLength)
        guard cents != 0, source > 0, let input = buffer.floatChannelData else { return buffer }
        let ratio = pow(2, cents / 1200)
        let length = max(1, Int((Double(source) / ratio).rounded()))
        guard let output = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(length)),
              let samples = output.floatChannelData else { return buffer }
        output.frameLength = AVAudioFrameCount(length)

        let last = source - 1
        for channel in 0..<Int(buffer.format.channelCount) {
            let x = input[channel], y = samples[channel]
            for frame in 0..<length {
                let position = Double(frame) * ratio
                let index = Int(position)
                let t = Float(position - Double(index))
                let p0 = x[min(max(index - 1, 0), last)]
                let p1 = x[min(index, last)]
                let p2 = x[min(index + 1, last)]
                let p3 = x[min(index + 2, last)]
                let a = 3 * (p1 - p2) + p3 - p0
                let b = 2 * p0 - 5 * p1 + 4 * p2 - p3
                y[frame] = p1 + 0.5 * t * (p2 - p0 + t * (b + t * a))
            }
        }
        return output
    }
}

/// Chooses a random variant per slot without repeating the slot's previous choice.
struct VariationPicker {
    private var last: [String: Int] = [:]

    mutating func next(count: Int, slot: String, using rng: inout some RandomNumberGenerator) -> Int {
        guard count > 1 else {
            last[slot] = 0
            return 0
        }
        let choice: Int
        if let previous = last[slot], previous < count {
            let other = Int.random(in: 0..<(count - 1), using: &rng)
            choice = other >= previous ? other + 1 : other
        } else {
            choice = Int.random(in: 0..<count, using: &rng)
        }
        last[slot] = choice
        return choice
    }
}

/// SplitMix64: small, fast and reproducible for a given seed.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
