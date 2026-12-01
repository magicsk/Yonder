import AppKit
import SwiftUI
import Testing
@testable import Yonder

/// Renders the menu and each Settings tab to PNGs for a visual check, in light and dark, without opening any window
/// on screen. Runs only when asked: `TEST_RUNNER_YONDER_RENDER_DIR=<dir> xcodebuild test …`.
@Suite struct ViewRenderTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["YONDER_RENDER_DIR"]

    @Test(.enabled(if: directory != nil))
    func renderMenuAndSettings() throws {
        let directory = URL(filePath: try #require(Self.directory))
        let defaults = try #require(UserDefaults(suiteName: "yonder.render"))
        defaults.removePersistentDomain(forName: "yonder.render")
        let model = AppModel(defaults: defaults)
        model.settings.pausedApps = [.init(bundleID: "com.apple.Safari", name: "Safari")]
        model.settings.scheduleEnabled = true
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            try render(MenuContentView(model: model, updates: Updates()), appearance,
                       directory.appending(path: "menu-\(name).png"))
            try render(GeneralTab(model: model, updates: Updates()).frame(width: 500), appearance,
                       directory.appending(path: "settings-general-\(name).png"))
            try render(BreaksTab(model: model).frame(width: 500, height: 900), appearance,
                       directory.appending(path: "settings-breaks-\(name).png"))
            try render(PausingTab(model: model).frame(width: 500, height: 900), appearance,
                       directory.appending(path: "settings-pausing-\(name).png"))
        }
    }

    @Test(.enabled(if: directory != nil))
    func renderBreakOpening() throws {
        let directory = URL(filePath: try #require(Self.directory))
        for guidance in [true, false] {
            var settings = Settings()
            settings.blinkGuidance = guidance
            let session = BreakSession(kind: .short, endsAt: .now.addingTimeInterval(settings.breakLength(.short)),
                                       settings: settings)
            let view = BreakView(session: session, onSnooze: {}, onSkip: {}).frame(width: 900, height: 600)
            try render(view, .darkAqua, directory.appending(path: "break-open-guidance-\(guidance).png"))
        }
    }

    private func render<V: View>(_ view: V, _ appearance: NSAppearance.Name, _ url: URL) throws {
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = appearance == .darkAqua ? NSColor(white: 0.12, alpha: 1) : .windowBackgroundColor
        window.contentView = hosting
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        window.orderOut(nil)
    }
}
