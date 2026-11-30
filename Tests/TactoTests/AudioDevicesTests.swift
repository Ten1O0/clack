import CoreAudio
import Testing
@testable import Tacto

private let speakers = OutputDevice(id: 41, uid: "BuiltInSpeakerDevice", name: "Altavoces del MacBook")
private let airpods = OutputDevice(id: 77, uid: "AA-BB-CC:output", name: "AirPods")

@Test func savedOutputResolvesOnlyWhileConnected() {
    let connected = [speakers, airpods]
    #expect(AudioDevices.resolve(uid: "AA-BB-CC:output", in: connected) == airpods)
    // Review Focus 4: a saved device that is gone falls back to the system output.
    #expect(AudioDevices.resolve(uid: "AA-BB-CC:output", in: [speakers]) == nil)
    #expect(AudioDevices.resolve(uid: nil, in: connected) == nil)
}

@Test func outputListOnlyHasDevicesWithAUIDAndAName() {
    for device in AudioDevices.outputs() {
        #expect(!device.uid.isEmpty)
        #expect(!device.name.isEmpty)
    }
    if let system = AudioDevices.defaultOutput() {
        #expect(AudioDevices.outputs().contains { $0.id == system })
    }
}

@Test func automaticSpatialModeFollowsTheChosenOutput() {
    #expect(SpatialMode.always.isActive(output: nil))
    #expect(!SpatialMode.off.isActive(output: nil))
    #expect(!SpatialMode.automatic.isActive(output: AudioDeviceID(kAudioObjectUnknown)))
}
