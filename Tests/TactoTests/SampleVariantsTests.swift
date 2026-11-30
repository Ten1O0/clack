import AVFAudio
import Foundation
import Testing
@testable import Tacto

private var recordings: URL { PackCatalog.root }
private var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)! }

@Test func pitchedVariantsChangeLengthByTheCentRatio() throws {
    let buffer = try #require(SoundPack(folder: recordings.appending(path: "cream"), format: format)?
        .buffers(keyCode: 0, stroke: .down).first)
    let up = SampleVariants.pitched(buffer, cents: 20)
    let expected = Double(buffer.frameLength) / pow(2, 20.0 / 1200)
    #expect(abs(Double(up.frameLength) - expected) <= 1)
    #expect(SampleVariants.pitched(buffer, cents: 0) === buffer)

    let down = SampleVariants.pitched(buffer, cents: -20)
    #expect(abs(Double(down.frameLength) - Double(buffer.frameLength) * pow(2, 20.0 / 1200)) <= 1)
    // Same recording, a touch higher or lower: the level barely moves.
    #expect(abs(peak(up) - peak(buffer)) < 0.1 * peak(buffer))
    #expect(abs(peak(down) - peak(buffer)) < 0.1 * peak(buffer))
}

@Test func packsServeEveryRecordingInThreePitches() throws {
    let pack = try #require(SoundPack(folder: recordings.appending(path: "silentpink"), format: format))
    let variants = pack.buffers(keyCode: 0, stroke: .down)
    #expect(variants.count == 6 * SampleVariants.cents.count)
    #expect(Set(variants.map(ObjectIdentifier.init)).count == variants.count)
    let lengths = variants.prefix(3).map(\.frameLength)
    #expect(lengths[1] > lengths[0] && lengths[2] < lengths[0])   // original, −20 cents, +20 cents
}

@Test func pickerNeverRepeatsTheSameVariantTwiceInARow() {
    var picker = VariationPicker(), rng = SeededRandom(seed: 7), last = -1
    var seen: Set<Int> = []
    for _ in 0..<1_000 {
        let i = picker.next(count: 3, slot: "0-down", using: &rng)
        #expect(i != last && (0..<3).contains(i)); last = i
        seen.insert(i)
    }
    #expect(seen.count == 3)
    #expect(picker.next(count: 1, slot: "x", using: &rng) == 0)
    // Each slot remembers its own last pick.
    let other = picker.next(count: 3, slot: "0-up", using: &rng)
    #expect((0..<3).contains(other))
    #expect(picker.next(count: 3, slot: "0-down", using: &rng) != last)
}

@Test func seededRandomIsReproducible() {
    var a = SeededRandom(seed: 42), b = SeededRandom(seed: 42), c = SeededRandom(seed: 43)
    let first = (0..<8).map { _ in a.next() }
    #expect(first == (0..<8).map { _ in b.next() })
    #expect(first != (0..<8).map { _ in c.next() })
}

@MainActor
@Test func gainJitterIsBoundedToEightTenthsOfADecibel() throws {
    let press = try #require(SoundPack(folder: recordings.appending(path: "cream"), format: format)?
        .buffers(keyCode: 0, stroke: .down).first)
    let dry = energy(try render(format, buffers: [press]))
    let louder = energy(try render(format, buffers: [press], gainJitterDB: 0.8))
    let quieter = energy(try render(format, buffers: [press], gainJitterDB: -0.8))
    let excessive = energy(try render(format, buffers: [press], gainJitterDB: 6))
    #expect(abs(louder / dry - pow(10, 0.08)) < 0.02)
    #expect(abs(quieter / dry - pow(10, -0.08)) < 0.02)
    #expect(abs(excessive - louder) < 0.001 * louder)
}

@MainActor
@Test func burstsOfOverlappingStrokesNeverClip() throws {
    // Review Focus 2: 40 pulsaciones solapadas a volumen máximo y con estabilizadores a 0.
    let press = try #require(louderPackPress())
    let pitches = SampleVariants.cents.map { SampleVariants.pitched(press, cents: $0) }
    let buffers = (0..<40).map { pitches[$0 % pitches.count] }
    #expect(peak(try render(format, buffers: buffers, volume: 1, gainJitterDB: 0.8)) < 1)
}

/// The loudest recorded press (A key, any pitch variant) among the bundled packs.
private func louderPackPress() -> AVAudioPCMBuffer? {
    PackCatalog.bundled
        .compactMap { SoundPack(folder: recordings.appending(path: $0.id), format: format) }
        .flatMap { $0.buffers(keyCode: 0, stroke: .down) }
        .max { peak($0) < peak($1) }
}

@MainActor
private func render(
    _ format: AVAudioFormat, buffers: [AVAudioPCMBuffer], volume: Double = 0.65, gainJitterDB: Float = 0
) throws -> [Float] {
    let graph = AudioGraph(format: format)
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2))
    let chunk: AVAudioFrameCount = 512
    try graph.engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: chunk)
    graph.setMix(volume: volume, bass: 0, treble: 0)
    graph.setTuning(KeyboardTuning())
    try graph.start()
    defer { graph.stop() }
    for buffer in buffers { graph.play(buffer, key: .standard, stroke: .down, gainJitterDB: gainJitterDB) }

    let output = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: chunk))
    var samples: [Float] = []
    for _ in 0..<24 {
        #expect(try graph.engine.renderOffline(chunk, to: output) == .success)
        for index in 0..<2 {
            samples.append(contentsOf: UnsafeBufferPointer(start: output.floatChannelData![index], count: Int(output.frameLength)))
        }
    }
    return samples
}

private func peak(_ buffer: AVAudioPCMBuffer) -> Float {
    peak(Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))))
}

private func peak(_ samples: [Float]) -> Float {
    samples.map(abs).max() ?? 0
}

private func energy(_ samples: [Float]) -> Float {
    samples.reduce(0) { $0 + $1 * $1 }
}
