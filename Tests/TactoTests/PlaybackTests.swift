import AVFAudio
import CoreGraphics
import Testing
@testable import Tacto

@Test func releaseRequiresARealPressAndAutoRepeatStaysSilent() {
    var input = InputState()
    #expect(input.keyStroke(.keyUp, code: 49, flags: [], isRepeat: false) == nil)
    #expect(input.keyStroke(.keyDown, code: 49, flags: [], isRepeat: false) == .down)
    #expect(input.keyStroke(.keyDown, code: 49, flags: [], isRepeat: true) == nil)
    #expect(input.keyStroke(.keyDown, code: 36, flags: [], isRepeat: false) == .down)
    #expect(input.keyStroke(.keyUp, code: 49, flags: [], isRepeat: false) == .up)
    #expect(input.keyStroke(.keyUp, code: 36, flags: [], isRepeat: false) == .up)
    #expect(SoundKey(keyCode: 49) == .space)
    #expect(SoundKey(keyCode: 36) == .enter)
}

@Test func releasingOneShiftWhileTheOtherIsDownPlaysItsRelease() {
    var input = InputState()
    let leftShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x0002)
    let bothShifts = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x0006)
    let rightShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x0004)
    #expect(input.keyStroke(.flagsChanged, code: 56, flags: leftShift, isRepeat: false) == .down)
    #expect(input.keyStroke(.flagsChanged, code: 60, flags: bothShifts, isRepeat: false) == .down)
    #expect(input.keyStroke(.flagsChanged, code: 56, flags: rightShift, isRepeat: false) == .up)
    #expect(input.keyStroke(.flagsChanged, code: 60, flags: [], isRepeat: false) == .up)
}

@Test func mouseButtonsHaveIndependentDownAndUpEvents() {
    var input = InputState()
    #expect(input.clickStroke(.rightMouseUp, button: 1) == nil)
    #expect(input.clickStroke(.leftMouseDown, button: 0) == .down)
    #expect(input.clickStroke(.rightMouseDown, button: 1) == .down)
    #expect(input.clickStroke(.rightMouseUp, button: 1) == .up)
    #expect(input.clickStroke(.leftMouseUp, button: 0) == .up)
}

@MainActor
@Test func extrasProvideRecordedClicksScrollAndDing() throws {
    let extras = try #require(SoundBank(format: PackCatalog.format).extras)
    #expect(!extras.clicks(primary: true, stroke: .down).isEmpty)
    #expect(!extras.clicks(primary: false, stroke: .up).isEmpty)
    #expect(!extras.scroll.isEmpty && extras.ding != nil)
    let pitches = SampleVariants.cents.count
    #expect(extras.clicks(primary: true, stroke: .down).count % pitches == 0)
    #expect(extras.scroll.count % pitches == 0)
    #expect(!PackCatalog.bundled.contains { $0.id == "extras" })
    #expect(PackCatalog.info("extras") == nil)
    #expect(ExtrasPack(folder: PackCatalog.root.appending(path: "no-existe"), format: PackCatalog.format) == nil)
}

@Test func recordedPacksLoadTheirOwnPressesReleasesAndLargeKeys() throws {
    let format = PackCatalog.format
    let rowKeys: [UInt16] = [122, 18, 12, 0, 6]       // F1, 1, Q, A, Z
    let keys: [UInt16] = [0, 49, 36, 51, 56, 55]       // A, Space, Return, Delete, Shift, Command
    var signatures: Set<[Float]> = []
    for info in PackCatalog.bundled {
        let pack = try #require(SoundPack(folder: PackCatalog.root.appending(path: info.id), format: format))
        #expect(pack.info == info)
        var presses: [ObjectIdentifier: AVAudioPCMBuffer] = [:]
        for code in rowKeys {
            for buffer in pack.buffers(keyCode: code, stroke: .down) { presses[ObjectIdentifier(buffer)] = buffer }
        }
        #expect(presses.count >= 4)
        #expect(Set(presses.values.map { Array(channel($0, 0)) }).count == presses.count)
        signatures.insert(Array(channel(try #require(pack.buffers(keyCode: 0, stroke: .down).first), 0)))
        for stroke in Stroke.allCases where stroke == .down || info.releases {
            let standard = try #require(pack.buffers(keyCode: 0, stroke: stroke).first)
            for code in keys {
                let chosen = try #require(pack.buffers(keyCode: code, stroke: stroke).first)
                #expect(peak(Array(channel(chosen, 0))) > 0.005)
                #expect(peak(Array(channel(chosen, 0))) < 0.71)
                if [49, 36, 51].contains(code) { #expect(chosen !== standard) }
            }
        }
    }
    #expect(signatures.count == PackCatalog.bundled.count)
}

@MainActor
@Test func audioGraphMixesOverlappingSoundsAndAppliesVolumeAndEQ() throws {
    let format = PackCatalog.format
    // Topre's home-row press carries most of its energy below the bass shelf.
    let topre = try #require(SoundPack(folder: PackCatalog.root.appending(path: "topre"), format: format))
    let deep = try #require(topre.buffers(keyCode: 0, stroke: .down).first)
    let click = try #require(recordedClick())
    let oneVoice = try render(format, buffers: [deep])
    let twoVoices = try render(format, buffers: [deep, click])
    let louderBass = try render(format, buffers: [deep], bass: 6)
    let brighter = try render(format, buffers: [click], treble: 6)
    let muted = try render(format, buffers: [deep, click], volume: 0)
    #expect(peak(oneVoice) > 0.03)
    #expect(energy(twoVoices) > energy(oneVoice))
    #expect(twoVoices != oneVoice)
    #expect(energy(louderBass) > 1.3 * energy(oneVoice))
    #expect(energy(brighter) > 1.3 * energy(try render(format, buffers: [click])))
    #expect(peak(muted) < 0.0001)
}

@MainActor
@Test func keyboardModsAffectTheRecordingWithoutChangingMouseClicks() throws {
    let format = PackCatalog.format
    let cream = try #require(SoundPack(folder: PackCatalog.root.appending(path: "cream"), format: format))
    let press = try #require(cream.buffers(keyCode: 0, stroke: .down).first)
    let release = try #require(cream.buffers(keyCode: 0, stroke: .up).first)
    let space = try #require(cream.buffers(keyCode: 49, stroke: .down).first)
    let click = try #require(recordedClick())

    let dry = try render(format, buffers: [press])
    let foam = try render(format, buffers: [press], tuning: KeyboardTuning(foam: 1))
    let caps = try render(format, buffers: [press], tuning: KeyboardTuning(keycaps: .thick))
    let rigid = try render(format, buffers: [press], tuning: KeyboardTuning(mount: .rigid))
    let tape = try render(format, buffers: [press], tuning: KeyboardTuning(tape: true))
    let stops = try render(format, buffers: [press], tuning: KeyboardTuning(stops: 1))
    #expect(energy(foam) < 0.65 * energy(dry))
    #expect(energy(caps) < 0.9 * energy(dry))
    #expect(energy(rigid) > 1.15 * energy(dry))
    #expect(energy(tape) > 1.05 * energy(dry))
    #expect(energy(stops) < 0.12 * energy(dry))

    let dryRelease = try render(format, buffers: [release], stroke: .up)
    let stoppedRelease = try render(format, buffers: [release], stroke: .up, tuning: KeyboardTuning(stops: 1))
    #expect(abs(energy(stoppedRelease) - energy(dryRelease)) < 0.001)

    let drySpace = try render(format, buffers: [space], key: .space)
    let stabilized = try render(format, buffers: [space], key: .space, tuning: KeyboardTuning(stabilizers: 1))
    #expect(energy(stabilized) < 0.18 * energy(drySpace))

    let dryClick = try render(format, buffers: [click], key: .primaryClick)
    let dampedClick = try render(format, buffers: [click], key: .primaryClick, tuning: KeyboardTuning(foam: 1, stops: 1))
    #expect(abs(energy(dampedClick) - energy(dryClick)) < 0.001)
}

@MainActor
private func render(
    _ format: AVAudioFormat, buffers: [AVAudioPCMBuffer], volume: Double = 0.65, bass: Double = 0, treble: Double = 0,
    key: SoundKey = .standard, stroke: Stroke = .down, tuning: KeyboardTuning = KeyboardTuning()
) throws -> [Float] {
    let graph = AudioGraph(format: format)
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2))
    let chunk: AVAudioFrameCount = 512
    try graph.engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: chunk)
    graph.setMix(volume: volume, bass: bass, treble: treble)
    graph.setTuning(tuning)
    try graph.start()
    defer { graph.stop() }
    for buffer in buffers { graph.play(buffer, key: key, stroke: stroke) }

    let output = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: chunk))
    var samples: [Float] = []
    for _ in 0..<12 {
        #expect(try graph.engine.renderOffline(chunk, to: output) == .success)
        samples.append(contentsOf: channel(output, 0))
    }
    return samples
}

@MainActor
private func recordedClick() -> AVAudioPCMBuffer? {
    SoundBank(format: PackCatalog.format).extras?.clicks(primary: true, stroke: .down).first
}

private func channel(_ buffer: AVAudioPCMBuffer, _ index: Int) -> UnsafeBufferPointer<Float> {
    UnsafeBufferPointer(start: buffer.floatChannelData![index], count: Int(buffer.frameLength))
}

private func peak(_ samples: [Float]) -> Float {
    samples.map(abs).max() ?? 0
}

private func energy(_ samples: [Float]) -> Float {
    samples.reduce(0) { $0 + $1 * $1 }
}
