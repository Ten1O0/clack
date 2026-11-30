import Foundation
import Observation
import os

@MainActor
@Observable
final class AppServices {
    let stats: StatsStore
    var hotkey: HotkeyChoice {
        didSet {
            guard oldValue != hotkey else { return }
            defaults.set(hotkey.rawValue, forKey: "hotkey")
            hotkeyUnavailable = !globalHotkey.register(hotkey)
        }
    }
    private(set) var hotkeyUnavailable = false
    private(set) var loginItemEnabled = false
    private(set) var loginItemNeedsApproval = false
    private(set) var loginItemUpdateFailed = false
    private(set) var shouldShowWelcome: Bool
    @ObservationIgnored var showWelcome: (() -> Void)?

    private let controller: TactoController
    private let defaults: UserDefaults
    private let globalHotkey = GlobalHotkey()
    @ObservationIgnored private var statsTimer: Timer?

    private static let log = Logger(subsystem: "local.tacto.keyboard", category: "Stats")

    init(controller: TactoController, defaults: UserDefaults = .standard) {
        self.controller = controller
        self.defaults = defaults
        stats = StatsStore(url: URL.applicationSupportDirectory.appending(path: "Clack/stats.json"))
        defaults.register(defaults: ["hotkey": HotkeyChoice.none.rawValue, "welcomeShown": false])
        hotkey = defaults.string(forKey: "hotkey").flatMap(HotkeyChoice.init(rawValue:)) ?? .none
        shouldShowWelcome = !defaults.bool(forKey: "welcomeShown")
        globalHotkey.onPress = { [weak controller] in controller?.enabled.toggle() }
        controller.onPlayed = { [weak stats] sound, pack in
            switch sound {
            case .key: stats?.record(.key, pack: pack)
            case .click: stats?.record(.click, pack: nil)
            case .ding: stats?.record(.ding, pack: nil)
            case .scroll: stats?.record(.scroll, pack: nil)
            }
        }
    }

    func start() {
        guard statsTimer == nil else { return }
        hotkeyUnavailable = !globalHotkey.register(hotkey)
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushStats() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer
    }

    func stop() {
        globalHotkey.unregister()
        statsTimer?.invalidate()
        statsTimer = nil
        flushStats()
    }

    private func flushStats() {
        do {
            try stats.flush()
        } catch {
            Self.log.error("Could not save daily statistics: \(error.localizedDescription)")
        }
    }

    func refreshLoginItem() {
        loginItemNeedsApproval = LoginItem.needsApproval
        loginItemEnabled = loginItemNeedsApproval || LoginItem.isEnabled
    }

    func setLoginItemEnabled(_ enabled: Bool) {
        loginItemUpdateFailed = false
        do {
            try LoginItem.set(enabled)
        } catch {
            loginItemUpdateFailed = true
        }
        refreshLoginItem()
    }

    func completeWelcome() {
        defaults.set(true, forKey: "welcomeShown")
        shouldShowWelcome = false
    }

    func perform(_ command: URLCommand) {
        switch command {
        case .on: controller.enabled = true
        case .off: controller.enabled = false
        case .toggle: controller.enabled.toggle()
        case let .profile(id): controller.profile = id
        case let .volume(value): controller.volume = value
        }
    }
}
