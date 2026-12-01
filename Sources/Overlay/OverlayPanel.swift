import AppKit
import SwiftUI

/// A borderless panel that floats above everything, fullscreen apps included, on every Space. It can take keyboard
/// focus (for Esc and shortcuts) without activating the app, so the app in front keeps its place.
final class OverlayPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?
    private let acceptsKey: Bool

    init(contentRect: NSRect, level: NSWindow.Level, acceptsKey: Bool) {
        self.acceptsKey = acceptsKey
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    /// Sees key presses before the hosted SwiftUI view does; returning true consumes them.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onKeyDown, onKeyDown(event) { return }
        super.sendEvent(event)
    }

    /// During a break, Command shortcuts (Cmd-Q, Cmd-W) would reach this app instead of the one underneath: drop them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKeyDown != nil || super.performKeyEquivalent(with: event)
    }

    /// Hosts `view` so it fills the panel.
    func host<Content: View>(_ view: Content) {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting
    }
}
