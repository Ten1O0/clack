import AVFAudio
import Testing
@testable import Tacto

@MainActor
private func renderDing(_ ding: AVAudioPCMBuffer, gain: Float, thenClicks clicks: [AVAudioPCMBuffer] = []) throws -> [Float] {
    let graph = AudioGraph(format: PackCatalog.format)
    let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: PackCatalog.format.sampleRate, channels: 2))
    let chunk: AVAudioFrameCount = 1_024
    try graph.engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: chunk)
    graph.setMix(volume: 1, bass: 0, treble: 0)
    try graph.start()
    defer { graph.stop() }
    graph.playDing(ding, gain: gain)
    for click in clicks { graph.play(click, key: .primaryClick) }
    let output = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: chunk))
    var samples: [Float] = []
    for _ in 0..<40 {
        #expect(try graph.engine.renderOffline(chunk, to: output) == .success)
        samples += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
    }
    return samples
}

private func energy(_ samples: ArraySlice<Float>) -> Float { samples.reduce(0) { $0 + $1 * $1 } }

@MainActor
@Test func theBellRingsAtTheRequestedGainAndClicksDoNotCutIt() throws {
    let extras = try #require(SoundBank(format: PackCatalog.format).extras)
    let ding = try #require(extras.ding)
    let full = try renderDing(ding, gain: 1)
    let half = try renderDing(ding, gain: AudioPlayer.dingGain)
    let ratio = energy(half[...]) / energy(full[...])
    #expect(abs(ratio - 0.25) < 0.05)   // −6 dB in amplitude is a quarter of the energy

    // Six clicks steal all four click voices; the bell's tail (0.4–0.7 s) must survive.
    let clicks = Array(repeating: try #require(extras.clicks(primary: true, stroke: .down).first), count: 6)
    let withClicks = try renderDing(ding, gain: 1, thenClicks: clicks)
    let tail = 19_200..<33_600
    #expect(abs(energy(withClicks[tail]) - energy(full[tail])) < 0.01 * energy(full[tail]) + 1e-6)
}
