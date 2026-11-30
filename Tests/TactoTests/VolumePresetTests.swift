import Testing
@testable import Tacto

@Test func volumePresetMatchesWithinTolerance() {
    #expect(VolumePreset.matching(0.6) == .balanced)
    #expect(VolumePreset.matching(0.604) == .balanced)
    #expect(VolumePreset.matching(0.605) == .balanced)
    #expect(VolumePreset.matching(0.62) == nil)
    #expect(VolumePreset.loud.value == 0.9)
}
