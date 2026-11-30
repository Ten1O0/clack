import SwiftUI

@main
struct TactoApp: App {
    @NSApplicationDelegateAdaptor(TactoDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: delegate.controller)
        } label: {
            Label("Clack", systemImage: delegate.controller.inputStatus == .listening ? "keyboard" : "keyboard.badge.ellipsis")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class TactoDelegate: NSObject, NSApplicationDelegate {
    let controller = TactoController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }
}
