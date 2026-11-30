import SwiftUI

@main
struct TactoApp: App {
    @NSApplicationDelegateAdaptor(TactoDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: delegate.controller, stats: delegate.services.stats)
        } label: {
            Label {
                Text("Clack")
            } icon: {
                menuBarIcon
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: delegate.controller, services: delegate.services)
        }
    }

    private var menuBarIcon: Image {
        let model = delegate.controller
        let symbolName = model.inputStatus == .needsPermission ? "keyboard.badge.ellipsis" : "keyboard"
        let dimmed = !model.enabled || model.inputStatus != .listening || model.pauseSummary != nil
        guard dimmed, let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Clack") else {
            return Image(systemName: symbolName)
        }
        let image = NSImage(size: symbol.size, flipped: false) { bounds in
            symbol.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 0.4)
            return true
        }
        image.isTemplate = true
        return Image(nsImage: image)
    }
}

@MainActor
final class TactoDelegate: NSObject, NSApplicationDelegate {
    let controller: TactoController
    let services: AppServices
    private var welcomeWindow: NSWindowController?

    override init() {
        let controller = TactoController()
        self.controller = controller
        self.services = AppServices(controller: controller)
        super.init()
        services.showWelcome = { [weak self] in self?.showWelcome() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
        services.start()
        if services.shouldShowWelcome { showWelcome() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
        services.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let command = URLCommand.parse(url) {
                services.perform(command)
            }
        }
    }

    private func showWelcome() {
        if welcomeWindow?.window?.isVisible != true {
            let content = WelcomeView(model: controller, services: services) { [weak self] in
                self?.welcomeWindow?.close()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: content))
            window.title = "Bienvenida a Clack"
            window.identifier = NSUserInterfaceItemIdentifier("welcome")
            window.styleMask = [.titled, .closable]
            window.isRestorable = false
            window.center()
            welcomeWindow = NSWindowController(window: window)
        }
        NSApp.activate()
        welcomeWindow?.showWindow(nil)
    }
}
