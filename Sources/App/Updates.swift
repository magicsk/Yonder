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
    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    var enabled: Bool { controller != nil }

    func start() {
        #if !DEBUG
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        #endif
    }

    func check() {
        // An agent app must come forward, or Sparkle's window opens behind the app in front.
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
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
