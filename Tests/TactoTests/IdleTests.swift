import Testing
@testable import Tacto

@MainActor
@Test(.enabled(if: AudioDevices.defaultOutput() != nil))
func engineSleepsWhenIdleAndWakesOnTheNextStroke() {
    var clock = 100.0
    let player = AudioPlayer(idleTimeout: 30, now: { clock })
    defer { player.stop() }
    #expect(player.play(.key(code: 0, stroke: .down), pack: "cream"))
    #expect(player.isAwake)
    clock = 129; player.sleepIfIdle(); #expect(player.isAwake)
    clock = 131; player.sleepIfIdle(); #expect(!player.isAwake)
    // Review Focus 3: the first stroke after sleeping still plays.
    #expect(player.play(.key(code: 0, stroke: .down), pack: "cream"))
    #expect(player.isAwake)
    clock = 150; player.sleepIfIdle(); #expect(player.isAwake)
}

@MainActor
@Test func aPlayerThatNeverPlayedHasNothingToPutToSleep() {
    let player = AudioPlayer(idleTimeout: 30, now: { 1_000 })
    player.sleepIfIdle()
    #expect(!player.isAwake)
}

@MainActor
@Test(.enabled(if: AudioDevices.defaultOutput() != nil))
func aChosenOutputThatFailsToStartFallsBackToTheSystemOutput() {
    let player = AudioPlayer()
    defer { player.stop() }
    // A device that was listed but is gone by the time the engine starts.
    player.resolveOutput = { _ in OutputDevice(id: 0x7FFF_FFF0, uid: "gone", name: "Desconectado") }
    player.update(outputDeviceUID: "gone")
    #expect(player.play(.key(code: 0, stroke: .down), pack: "cream"))
    #expect(player.isAwake)
}
