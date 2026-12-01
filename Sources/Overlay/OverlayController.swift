import AppKit
import SwiftUI

/// Puts the break overlay, the heads-up pill and the blink reminder on screen and takes them down, with fades.
/// Panels exist only while visible, so nothing renders between breaks.
final class OverlayController {
    private var breakPanels: [OverlayPanel] = []
    private var breakSession: BreakSession?
    private var breakActions: (snooze: () -> Void, skip: () -> Void)?
    private var headsUpPanel: OverlayPanel?
    private var blinkPanel: OverlayPanel?
    private var blinkTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    // MARK: - Break

    func showBreak(_ session: BreakSession, onSnooze: @escaping () -> Void, onSkip: @escaping () -> Void) {
        closeBreakPanels()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        breakSession = session
        breakActions = (onSnooze, onSkip)
        buildBreakPanels(fadeIn: true)
        // Rebuild on display changes, so a display plugged in mid-break gets the overlay too.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.breakSession != nil else { return }
                self.closeBreakPanels()
                self.buildBreakPanels(fadeIn: false)
            }
        }
    }

    /// Fades the overlay out. A completed break lets the orb settle first.
    func hideBreak(completed: Bool) {
        guard let session = breakSession else { return }
        breakSession = nil
        breakActions = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        let panels = breakPanels
        breakPanels = []
        session.ending = completed
        Task {
            if completed { try? await Task.sleep(for: .milliseconds(500)) }
            await fade(panels, to: 0, duration: BreakTiming.fadeOut, timing: .easeIn)
            panels.forEach { $0.orderOut(nil) }
        }
    }

    private func buildBreakPanels(fadeIn: Bool) {
        guard let session = breakSession, let actions = breakActions else { return }
        let mouseScreen = Self.mouseScreen
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, level: .screenSaver, acceptsKey: true)
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.host(BreakView(session: session, onSnooze: actions.snooze, onSkip: actions.skip))
            panel.setFrame(screen.frame, display: false)
            // Swallow typing so it doesn't land in the app underneath; Esc skips once the break has settled in.
            panel.onKeyDown = { event in
                if event.keyCode == 53, Date().timeIntervalSince(session.startedAt) > 1.5 { actions.skip() }
                return true
            }
            panel.alphaValue = fadeIn ? 0 : 1
            if screen == mouseScreen { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
            breakPanels.append(panel)
        }
        if fadeIn {
            let panels = breakPanels
            Task { await fade(panels, to: 1, duration: BreakTiming.fadeIn, timing: .easeOut) }
        }
    }

    private func closeBreakPanels() {
        breakPanels.forEach { $0.orderOut(nil) }
        breakPanels = []
    }

    // MARK: - Heads-up

    func showHeadsUp(kind: BreakKind, until: Date, onStart: @escaping () -> Void, onSnooze: @escaping () -> Void,
                     onSkip: @escaping () -> Void) {
        hideHeadsUp()
        hideBlink()
        let view = HeadsUpView(kind: kind, until: until, onStart: onStart, onSnooze: onSnooze, onSkip: onSkip)
        headsUpPanel = showPill(view, interactive: true)
    }

    func hideHeadsUp() {
        guard let panel = headsUpPanel else { return }
        headsUpPanel = nil
        Task {
            await fade([panel], to: 0, duration: 0.3, timing: .easeIn)
            panel.orderOut(nil)
        }
    }

    // MARK: - Blink reminder

    func showBlink() {
        guard breakSession == nil, headsUpPanel == nil, blinkPanel == nil else { return }
        guard let panel = showPill(BlinkReminderView(), interactive: false) else { return }
        blinkPanel = panel
        blinkTask = Task {
            try? await Task.sleep(for: .seconds(2.95))
            guard !Task.isCancelled else { return }
            hideBlink()
        }
    }

    func hideBlink() {
        blinkTask?.cancel()
        guard let panel = blinkPanel else { return }
        blinkPanel = nil
        Task {
            await fade([panel], to: 0, duration: 0.4, timing: .easeIn)
            panel.orderOut(nil)
        }
    }

    // MARK: - Helpers

    /// A pill centered under the menu bar of the screen with the mouse.
    private func showPill<Content: View>(_ view: Content, interactive: Bool) -> OverlayPanel? {
        guard let screen = Self.mouseScreen ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        // Fixed size: the countdown's changing digits must not resize the panel off center.
        hosting.sizingOptions = []
        let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height + 4)
        let panel = OverlayPanel(contentRect: NSRect(origin: origin, size: size), level: .statusBar, acceptsKey: false)
        panel.contentView = hosting
        panel.ignoresMouseEvents = !interactive
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        Task { await fade([panel], to: 1, duration: 0.35, timing: .easeOut) }
        return panel
    }

    private static var mouseScreen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    private func fade(_ panels: [NSWindow], to alpha: CGFloat, duration: TimeInterval,
                      timing: CAMediaTimingFunctionName) async {
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            panels.forEach { $0.animator().alphaValue = alpha }
        }
    }
}
