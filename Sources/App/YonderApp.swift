import AppKit
import SwiftUI

@main
struct YonderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(model: delegate.model)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)

        Window(SettingsView.windowTitle, id: "settings") {
            SettingsView(model: delegate.model)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        // An agent app shows nothing on its own, so the first launch opens Settings once.
        .defaultLaunchBehavior(AppModel.isFirstLaunch && !AppDelegate.isTesting ? .presented : .suppressed)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        model.start()
        #if DEBUG
        if let preview = UserDefaults.standard.string(forKey: "preview") { model.runPreview(preview) }
        #endif
    }
}
