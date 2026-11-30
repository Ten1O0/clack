import Foundation
import Testing
@testable import Tacto

@MainActor
private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "clack-tests-\(UUID().uuidString)")!
}

@MainActor
@Test func tuningIsKeptPerPackAndCanBeAppliedToAll() {
    let model = TactoController(defaults: freshDefaults())
    model.profile = "cream"
    model.tuning.foam = 0.5
    model.profile = "topre"
    #expect(model.tuning == KeyboardTuning())
    model.tuning.keycaps = .thick
    model.profile = "cream"
    #expect(model.tuning.foam == 0.5)
    #expect(model.tuning.keycaps == .original)

    model.applyTuningToAllPacks()
    model.profile = "topre"
    #expect(model.tuning.foam == 0.5)
    #expect(PackCatalog.bundled.allSatisfy { model.tuningByPack[$0.id]?.foam == 0.5 })
}

@MainActor
@Test func tuningPersistsPerPackAcrossLaunches() {
    let defaults = freshDefaults()
    let first = TactoController(defaults: defaults)
    first.profile = "holypanda"
    first.tuning.stops = 0.25
    let second = TactoController(defaults: defaults)
    #expect(second.profile == "holypanda")
    #expect(second.tuning.stops == 0.25)
}

@MainActor
@Test func legacySharedTuningMigratesToEveryPack() throws {
    let defaults = freshDefaults()
    defaults.set(try JSONEncoder().encode(KeyboardTuning(foam: 0.5)), forKey: "keyboardTuning")
    let model = TactoController(defaults: defaults)
    #expect(PackCatalog.bundled.allSatisfy { model.tuningByPack[$0.id]?.foam == 0.5 })
    #expect(defaults.object(forKey: "keyboardTuning") == nil)
    #expect(defaults.data(forKey: "keyboardTuningByPack") != nil)
}

@MainActor
@Test func savedTuningValuesAreSanitized() throws {
    let defaults = freshDefaults()
    let broken = ["cream": KeyboardTuning(foam: 7, stops: -3)]
    defaults.set(try JSONEncoder().encode(broken), forKey: "keyboardTuningByPack")
    let model = TactoController(defaults: defaults)
    model.profile = "cream"
    #expect(model.tuning.foam == 1)
    #expect(model.tuning.stops == 0)
}

@MainActor
@Test(.enabled(if: AudioDevices.defaultOutput() != nil))
func previewUsesThePreviewedPacksTuningAndRestoresTheSelectedOne() {
    let model = TactoController(defaults: freshDefaults())
    model.profile = "cream"
    model.tuning.foam = 0.5
    model.profile = "topre"
    model.tuning.keycaps = .thick
    model.profile = "cream"
    #expect(model.playbackTuning.foam == 0.5)

    model.preview("topre")
    #expect(model.previewing == "topre")
    #expect(model.playbackTuning == model.tuning(for: "topre"))
    model.preview("topre")   // a second tap stops the preview
    #expect(model.previewing == nil)
    #expect(model.playbackTuning == model.tuning)
    model.stop()
}
