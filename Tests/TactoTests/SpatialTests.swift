import AVFAudio
import AudioToolbox
import Foundation
import Testing
@testable import Tacto

private var monoFormat: AVAudioFormat { PackCatalog.format }

@MainActor
@Test func stereoPanFollowsKeyPosition() throws {
    let press = try #require(packPress("cream"))
    let left = try renderStereo(press, x: 0, width: 1)
    let center = try renderStereo(press, x: 0.5, width: 1)
    let mono = try renderStereo(press, x: 0, width: 0)
    #expect(energy(left.l) > 1.5 * energy(left.r))
    #expect(abs(energy(center.l) - energy(center.r)) < 0.05 * energy(center.l))
    #expect(abs(energy(mono.l) - energy(mono.r)) < 0.05 * energy(mono.l))
}

@MainActor
@Test func spatialGraphRendersAndLocalizesLeftKeys() throws {
    let out = try renderStereo(try #require(packPress("cream")), x: 0, width: 1, spatial: true)
    #expect(peak(out.l) > 0.01 && energy(out.l) > energy(out.r))
}

@MainActor
@Test func spatialModeKeepsTheStereoLevel() throws {
    // Switching modes must not jump in level: a centred key stays within 3 dB in every pack.
    for info in PackCatalog.bundled {
        let press = try #require(packPress(info.id))
        let stereo = try renderStereo(press, x: 0.5, width: 0.4)
        let spatial = try renderStereo(press, x: 0.5, width: 0.4, spatial: true)
        let ratio = (energy(spatial.l) + energy(spatial.r)) / (energy(stereo.l) + energy(stereo.r))
        let decibels = 10 * log10(ratio)
        #expect(abs(decibels) < 3, "\(info.id): spatial vs stereo \(decibels) dB")
    }
}

@Test func spatialModeTitlesAreSpanish() {
    #expect(SpatialMode.allCases.map(\.title) == ["Automático", "Siempre", "Nunca"])
    #expect(SpatialMode(rawValue: "automatic") == .automatic)
}

@Test func latencyBufferClampsToTheDeviceRange() {
    #expect(LatencyBuffer.clamp(256, to: 512...4096) == 512)
    #expect(LatencyBuffer.clamp(256, to: 14...4096) == 256)
    #expect(LatencyBuffer.clamp(256, to: nil) == 256)
}

@MainActor
@Test func latencyLimiterUsesTheShortestAttack() throws {
    let graph = AudioGraph(format: monoFormat)
    let limiter = try #require(graph.engine.attachedNodes.compactMap { $0 as? AVAudioUnitEffect }
        .first { $0.audioComponentDescription.componentSubType == kAudioUnitSubType_PeakLimiter })
    var attack: AudioUnitParameterValue = 0
    #expect(AudioUnitGetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, &attack) == noErr)
    #expect(abs(attack - 0.001) < 1e-6)
}

private func packPress(_ id: String) -> AVAudioPCMBuffer? {
    SoundPack(folder: PackCatalog.root.appending(path: id), format: monoFormat)?
        .buffers(keyCode: 0, stroke: .down).first
}

/// Offline render of one keyboard stroke at horizontal position `x`, returning both channels.
@MainActor
private func renderStereo(
    _ buffer: AVAudioPCMBuffer, x: Double?, width: Double, spatial: Bool = false
) throws -> (l: [Float], r: [Float]) {
    let graph = AudioGraph(format: monoFormat, spatial: spatial)
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: monoFormat.sampleRate, channels: 2))
    let chunk: AVAudioFrameCount = 512
    try graph.engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: chunk)
    graph.setMix(volume: 0.65, bass: 0, treble: 0)
    graph.setTuning(KeyboardTuning())
    graph.setStereoWidth(width)
    try graph.start()
    defer { graph.stop() }
    graph.play(buffer, key: .standard, stroke: .down, x: x)

    let output = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: chunk))
    var left: [Float] = [], right: [Float] = []
    for _ in 0..<24 {
        #expect(try graph.engine.renderOffline(chunk, to: output) == .success)
        let frames = Int(output.frameLength)
        left.append(contentsOf: UnsafeBufferPointer(start: output.floatChannelData![0], count: frames))
        right.append(contentsOf: UnsafeBufferPointer(start: output.floatChannelData![1], count: frames))
    }
    return (left, right)
}

private func peak(_ samples: [Float]) -> Float {
    samples.map(abs).max() ?? 0
}

private func energy(_ samples: [Float]) -> Float {
    samples.reduce(0) { $0 + $1 * $1 }
}

