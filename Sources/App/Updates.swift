import AppKit
import Sparkle

/// Sparkle updates from the public GitHub releases: `scripts/release.sh` publishes the notarized zip and
/// `appcast.xml` with each release, and `SUFeedURL` points at the latest one. Debug builds never check, so a build run
/// from Xcode doesn't replace itself.
@Observable
final class Updates: NSObject, SPUStandardUserDriverDelegate {
    /// A scheduled check found this version while another app was in front: the menu offers it rather than a window
    /// that takes focus from whatever is being typed.
    private(set) var waiting: String?
    /// Mirrors Sparkle's own state (key-value observed), so Settings stays in step with its update window. The
    /// notifications can come off the main thread (a defaults change from another process), hence the hop.
    private(set) var canCheck = false
    private(set) var automaticallyChecks = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    var enabled: Bool { controller != nil }

    func start() {
        #if !DEBUG
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        let updater = controller.updater
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                guard let value = change.newValue else { return }
                DispatchQueue.main.async { self?.canCheck = value }
            },
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] _, change in
                guard let value = change.newValue else { return }
                DispatchQueue.main.async { self?.automaticallyChecks = value }
            },
        ]
        self.controller = controller
        #endif
    }

    func setAutomaticallyChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        automaticallyChecks = enabled // right away, so the toggle doesn't flick back until the observer's hop
    }

    func check() {
        // An agent app must come forward, or Sparkle's window opens behind the app in front.
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    // Gentle reminders (sparkle-project.org/documentation/gentle-reminders): Sparkle shows a scheduled update itself
    // only when it may take focus (right after launch); otherwise the menu shows it.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        let version = update.displayVersionString
        if !handleShowingUpdate { MainActor.assumeIsolated { waiting = version } }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { waiting = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { waiting = nil }
    }
}
