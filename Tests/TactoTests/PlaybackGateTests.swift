import Foundation
import Testing
@testable import Tacto

@Test func onlyHIDSystemEventsCountAsPhysicalInput() {
    #expect(!InputFilter.isSynthetic(sourceStateID: 1))
    #expect(InputFilter.isSynthetic(sourceStateID: 0))
    #expect(InputFilter.isSynthetic(sourceStateID: -1))
    #expect(InputFilter.isSynthetic(sourceStateID: 1_234_567))
}

@Test func modifierSoundsCanBeTurnedOff() {
    let silent = PlaybackGate(modifierSounds: false)
    #expect(!silent.allows(.key(code: 56, stroke: .down)))   // left Shift
    #expect(!silent.allows(.key(code: 55, stroke: .up)))     // left Command
    #expect(!silent.allows(.key(code: 57, stroke: .down)))   // Caps Lock
    #expect(silent.allows(.key(code: 0, stroke: .down)))
    #expect(silent.allows(.key(code: 49, stroke: .down)))
    #expect(silent.allows(.click(primary: true, stroke: .down)))
    #expect(PlaybackGate().allows(.key(code: 56, stroke: .down)))
}

@MainActor
@Test func inputSettingsPersistWithSafeDefaults() {
    let defaults = UserDefaults(suiteName: "clack-tests-\(UUID().uuidString)")!
    let first = TactoController(defaults: defaults)
    #expect(first.ignoreSynthetic)
    #expect(first.modifierSounds)
    first.ignoreSynthetic = false
    first.modifierSounds = false
    let second = TactoController(defaults: defaults)
    #expect(!second.ignoreSynthetic)
    #expect(!second.modifierSounds)
}
