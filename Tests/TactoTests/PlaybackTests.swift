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

@Test func everyProfileHasDistinctAndBoundedVariationsForEachStroke() throws {
    let library = SoundLibrary()
    var profileSignatures: Set<[Float]> = []
    let originals = SwitchProfile.allCases.filter { !$0.isRecorded }
    for profile in originals {
        let firstKey = try #require(library.buffers(profile, .standard, .down).first)
        profileSignatures.insert(Array(channel(firstKey, 0).prefix(128)))
        for key in SoundKey.allCases {
            let down = library.buffers(profile, key, .down)
            let up = library.buffers(profile, key, .up)
            #expect(down.count == 5 && up.count == 5)
            let attacks = Set(down.map { Array(channel($0, 0).prefix(128)) })
            #expect(attacks.count == down.count)
            let downAttack = try #require(down.first)
            let upAttack = try #require(up.first)
            #expect(downAttack.frameLength > upAttack.frameLength)
            for buffer in down + up {
                let samples = channel(buffer, 0)
                let peak = try #require(samples.map(abs).max())
                #expect(peak > 0.05 && peak < 0.85)
                #expect(samples.last == 0)
            }
        }
    }
    #expect(profileSignatures.count == originals.count)
}

@Test func recordedProfilesLoadTheirOwnPressesReleasesAndLargeKeys() throws {
    let library = SoundLibrary()
    var signatures: Set<[Float]> = []
    let profiles = SwitchProfile.allCases.filter(\.isRecorded)
    for profile in profiles {
        let presses = library.recordings.buffers(profile, .standard, .down)
        #expect(presses.count >= 4)
        #expect(Set(presses.map { Array(channel($0, 0)) }).count == presses.count)
        signatures.insert(Array(channel(try #require(presses.first), 0)))
        for stroke in Stroke.allCases {
            let standard = try #require(library.recordings.buffers(profile, .standard, stroke).first)
            for key in SoundKey.allCases where !key.isClick {
                let recorded = try #require(library.recordings.buffers(profile, key, stroke).first)
                let chosen = try #require(library.buffers(profile, key, stroke).first)
                #expect(chosen === recorded)
                #expect(peak(Array(channel(chosen, 0))) > 0.005)
                #expect(peak(Array(channel(chosen, 0))) < 0.71)
                if key == .space || key == .enter || key == .delete { #expect(chosen !== standard) }
            }
        }
    }
    #expect(signatures.count == profiles.count)
}

@MainActor
@Test func audioGraphMixesOverlappingSoundsAndAppliesVolumeAndEQ() throws {
    let library = SoundLibrary()
    let deep = try #require(library.buffers(.deep, .space, .down).first)
    let click = try #require(library.buffers(.clicky, .standard, .down).first)
    let oneVoice = try render(library, buffers: [deep])
    let twoVoices = try render(library, buffers: [deep, click])
    let louderBass = try render(library, buffers: [deep], bass: 6)
    let brighter = try render(library, buffers: [click], treble: 6)
    let muted = try render(library, buffers: [deep, click], volume: 0)
    #expect(peak(oneVoice) > 0.03)
    #expect(peak(twoVoices) < 1)
    #expect(twoVoices != oneVoice)
    #expect(energy(louderBass) > 1.3 * energy(oneVoice))
    #expect(energy(brighter) > 1.3 * energy(try render(library, buffers: [click])))
    #expect(peak(muted) < 0.0001)
}

@MainActor
@Test func keyboardModsAffectTheRecordingWithoutChangingMouseClicks() throws {
    let library = SoundLibrary()
    let press = try #require(library.buffers(.cream, .standard, .down).first)
    let release = try #require(library.buffers(.cream, .standard, .up).first)
    let space = try #require(library.buffers(.cream, .space, .down).first)
    let click = try #require(library.buffers(.cream, .primaryClick, .down).first)

    let dry = try render(library, buffers: [press])
    let foam = try render(library, buffers: [press], tuning: KeyboardTuning(foam: 1))
    let caps = try render(library, buffers: [press], tuning: KeyboardTuning(keycaps: .thick))
    let rigid = try render(library, buffers: [press], tuning: KeyboardTuning(mount: .rigid))
    let tape = try render(library, buffers: [press], tuning: KeyboardTuning(tape: true))
    let stops = try render(library, buffers: [press], tuning: KeyboardTuning(stops: 1))
    #expect(energy(foam) < 0.65 * energy(dry))
    #expect(energy(caps) < 0.9 * energy(dry))
    #expect(energy(rigid) > 1.15 * energy(dry))
    #expect(energy(tape) > 1.05 * energy(dry))
    #expect(energy(stops) < 0.12 * energy(dry))

    let dryRelease = try render(library, buffers: [release], stroke: .up)
    let stoppedRelease = try render(library, buffers: [release], stroke: .up, tuning: KeyboardTuning(stops: 1))
    #expect(abs(energy(stoppedRelease) - energy(dryRelease)) < 0.001)

    let drySpace = try render(library, buffers: [space], key: .space)
    let stabilized = try render(library, buffers: [space], key: .space, tuning: KeyboardTuning(stabilizers: 1))
    #expect(energy(stabilized) < 0.18 * energy(drySpace))

    let dryClick = try render(library, buffers: [click], key: .primaryClick)
    let dampedClick = try render(library, buffers: [click], key: .primaryClick, tuning: KeyboardTuning(foam: 1, stops: 1))
    #expect(abs(energy(dampedClick) - energy(dryClick)) < 0.001)
}

@MainActor
private func render(
    _ library: SoundLibrary, buffers: [AVAudioPCMBuffer], volume: Double = 0.65, bass: Double = 0, treble: Double = 0,
    key: SoundKey = .standard, stroke: Stroke = .down, tuning: KeyboardTuning = KeyboardTuning()
) throws -> [Float] {
    let graph = AudioGraph(format: library.format)
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: library.format.sampleRate, channels: 2))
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

private func channel(_ buffer: AVAudioPCMBuffer, _ index: Int) -> UnsafeBufferPointer<Float> {
    UnsafeBufferPointer(start: buffer.floatChannelData![index], count: Int(buffer.frameLength))
}

private func peak(_ samples: [Float]) -> Float {
    samples.map(abs).max() ?? 0
}

private func energy(_ samples: [Float]) -> Float {
    samples.reduce(0) { $0 + $1 * $1 }
}
