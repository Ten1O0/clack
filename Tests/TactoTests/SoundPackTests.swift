import AVFAudio
import Foundation
import Testing
@testable import Tacto

private var recordings: URL { PackCatalog.root }
private var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)! }

@Test func legacyAndUnknownProfilesMigrateToRecordedPacks() {
    #expect(PackCatalog.migrate("linear") == "cream")
    #expect(PackCatalog.migrate("tactile") == "mxbrown")
    #expect(PackCatalog.migrate("clicky") == "boxnavy")
    #expect(PackCatalog.migrate("deep") == "blackink")
    #expect(PackCatalog.migrate("holypanda") == "holypanda")
    #expect(PackCatalog.migrate("borrado") == "cream")
    #expect(PackCatalog.migrate(nil) == "cream")
    #expect(PackCatalog.bundled.count == 15)
    #expect(PackCatalog.bundled.map(\.order) == Array(0..<15))
    #expect(PackCatalog.bundled.first?.id == "cream")
}

@Test func kbsimPacksResolveByCategoryThenRow() throws {
    let pack = try #require(SoundPack(folder: recordings.appending(path: "cream"), format: format))
    let q = pack.buffers(keyCode: 12, stroke: .down)       // Q, fila 2
    let a = pack.buffers(keyCode: 0, stroke: .down)        // A, fila 3
    let space = pack.buffers(keyCode: 49, stroke: .down)
    let leftShift = pack.buffers(keyCode: 56, stroke: .down)  // sin "modifier" → row4
    #expect(q.first !== a.first)
    #expect(space.first !== pack.buffers(keyCode: 6, stroke: .down).first)  // Z (fila 4)
    #expect(leftShift.first === pack.buffers(keyCode: 6, stroke: .down).first)
    #expect(!pack.buffers(keyCode: 0, stroke: .up).isEmpty)
    #expect(!pack.buffers(keyCode: 160, stroke: .down).isEmpty)  // Mission Control, sin posición
}

@Test func missingRowsFallBackToTheNearestRowAndUnknownKeysToStandard() throws {
    // Black Ink has no row 3 press: the home row borrows the nearest row.
    let blackInk = try #require(SoundPack(folder: recordings.appending(path: "blackink"), format: format))
    let home = try #require(blackInk.buffers(keyCode: 0, stroke: .down).first)      // A, fila 3
    let qwerty = try #require(blackInk.buffers(keyCode: 12, stroke: .down).first)   // Q, fila 2
    #expect(home === qwerty)
    // Row 5 (Command) borrows row 4 in KBSim packs.
    #expect(blackInk.buffers(keyCode: 55, stroke: .down).first === blackInk.buffers(keyCode: 6, stroke: .down).first)

    // Silent Pink has true variants of a generic key plus its own modifiers.
    let silentPink = try #require(SoundPack(folder: recordings.appending(path: "silentpink"), format: format))
    // Six recordings, each in every pitch of `SampleVariants.cents`.
    #expect(silentPink.buffers(keyCode: 0, stroke: .down).count == 6 * SampleVariants.cents.count)
    #expect(silentPink.buffers(keyCode: 0xFF, stroke: .down).count == 6 * SampleVariants.cents.count)  // sin posición → standard
    let shift = try #require(silentPink.buffers(keyCode: 56, stroke: .down).first)
    #expect(!silentPink.buffers(keyCode: 0, stroke: .down).contains { $0 === shift })
}

@MainActor
@Test func soundBankNeverEvictsTheSelectedPack() throws {
    let bank = SoundBank(format: format)
    bank.selected = "cream"
    let selected = try #require(bank.pack("cream"))
    for id in ["topre", "blackink", "boxnavy"] { _ = bank.pack(id) }
    #expect(bank.pack("cream")?.buffers(keyCode: 0, stroke: .down).first
            === selected.buffers(keyCode: 0, stroke: .down).first)
    #expect(bank.pack("borrado") == nil)

    bank.selected = "topre"
    let topre = try #require(bank.pack("topre"))
    for id in ["cream", "holypanda", "mxbrown"] { _ = bank.pack(id) }
    #expect(bank.pack("topre")?.buffers(keyCode: 0, stroke: .down).first
            === topre.buffers(keyCode: 0, stroke: .down).first)
}
