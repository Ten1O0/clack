import CoreGraphics
import Foundation
import Testing
@testable import Tacto

private func snapshot(
    app: String? = nil, name: String? = nil, fullScreen: Bool = false,
    microphone: Bool = false, muted: Bool = false, focused: Bool = false
) -> TriggerSnapshot {
    TriggerSnapshot(
        frontmostBundleID: app, frontmostName: name, frontmostIsFullScreen: fullScreen,
        microphoneInUse: microphone, outputMuted: muted, focused: focused
    )
}

@Test func triggersOnlyPauseWhenEnabled() {
    let settings = TriggerSettings(excludedApps: ["us.zoom.xos"], fullScreen: true, microphone: false, muted: true, focus: false)
    #expect(SleepTriggers.reasons(snapshot(app: "us.zoom.xos", name: "Zoom"), settings: settings) == [.excludedApp("Zoom")])
    #expect(SleepTriggers.reasons(snapshot(microphone: true), settings: settings).isEmpty)
    #expect(SleepTriggers.reasons(snapshot(focused: true), settings: settings).isEmpty)
    #expect(SleepTriggers.reasons(snapshot(fullScreen: true, muted: true), settings: settings) == [.fullScreen, .systemMuted])
    #expect(SleepTriggers.reasons(snapshot(app: "com.apple.Terminal", name: "Terminal"), settings: settings).isEmpty)
}

@Test func excludedAppWithoutANameUsesItsBundleID() {
    let settings = TriggerSettings(excludedApps: ["com.example.app"])
    #expect(SleepTriggers.reasons(snapshot(app: "com.example.app"), settings: settings) == [.excludedApp("com.example.app")])
}

@Test func defaultsOnlyPauseWhenTheMacIsMuted() {
    let defaults = TriggerSettings()
    #expect(defaults.muted && !defaults.fullScreen && !defaults.microphone && !defaults.focus && defaults.excludedApps.isEmpty)
}

@Test func aWindowCoversTheScreenOnlyWhenItFillsIt() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    #expect(SleepTriggers.isFullScreen(windows: [screen], screens: [screen]))
    #expect(SleepTriggers.isFullScreen(windows: [CGRect(x: -0.5, y: 0, width: 1440.5, height: 900)], screens: [screen]))
    #expect(!SleepTriggers.isFullScreen(windows: [CGRect(x: 0, y: 40, width: 1440, height: 860)], screens: [screen]))
    #expect(!SleepTriggers.isFullScreen(windows: [], screens: [screen]))
    let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    #expect(SleepTriggers.isFullScreen(windows: [second], screens: [screen, second]))
}

@Test func onlyAnotherProcessRecordingCountsAsMicrophoneInUse() {
    // A headset playing music has no process capturing input.
    #expect(!SleepTriggers.capturesInput([(pid: 200, runningInput: false), (pid: 300, runningInput: false)], ownPID: 100))
    #expect(SleepTriggers.capturesInput([(pid: 200, runningInput: false), (pid: 300, runningInput: true)], ownPID: 100))
    #expect(!SleepTriggers.capturesInput([(pid: 100, runningInput: true)], ownPID: 100))
    #expect(!SleepTriggers.capturesInput([], ownPID: 100))
}

@Test func pauseSummaryListsReasonsInPriorityOrder() {
    #expect(PauseReason.summary(of: []) == nil)
    #expect(PauseReason.summary(of: [.systemMuted, .excludedApp("Zoom")]) == "Zoom, sonido del Mac silenciado")
    #expect(PauseReason.summary(of: [.microphoneInUse]) == "micrófono en uso")
}

@MainActor
@Test func controllerPausesOnTriggersAndPersistsTheirSettings() {
    let defaults = UserDefaults(suiteName: "clack-tests-\(UUID().uuidString)")!
    let model = TactoController(defaults: defaults)
    model.triggerSettings.excludedApps = ["com.apple.Terminal"]
    model.updateTriggers(snapshot(app: "com.apple.Terminal", name: "Terminal"))
    #expect(model.pauseSummary == "Terminal")
    #expect(model.pausedByTriggers)
    model.updateTriggers(snapshot(app: "com.apple.Safari", name: "Safari"))
    #expect(model.pauseSummary == nil)
    #expect(!model.pausedByTriggers)
    #expect(TactoController(defaults: defaults).triggerSettings.excludedApps == ["com.apple.Terminal"])
}
