import AppKit
import SwiftUI

/// One break on screen, shared by the overlay on every display so they stay in step.
@Observable
final class BreakSession {
    let kind: BreakKind
    let startedAt = Date()
    let endsAt: Date
    let blinkGuidance: Bool
    let snoozeMinutes: Int
    /// Set when the break completes: the orb settles before the fade-out.
    var ending = false

    init(kind: BreakKind, endsAt: Date, settings: Settings) {
        self.kind = kind
        self.endsAt = endsAt
        blinkGuidance = kind == .short && settings.blinkGuidance
        snoozeMinutes = max(1, Int((settings.snoozeLength / 60).rounded()))
    }

    /// When the countdown ring starts: after the fade-in and the blink intro.
    var countdownStart: Date {
        startedAt.addingTimeInterval(BreakTiming.fadeIn + (blinkGuidance ? BreakTiming.blinkIntro : 0))
    }
}

struct BreakView: View {
    let session: BreakSession
    let onSnooze: () -> Void
    let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private enum Stage: Hashable { case blink, lookFar, rest(tip: Int) }

    @State private var stage: Stage
    @State private var shown = false
    @State private var openness: CGFloat = 1
    @State private var orbScale: CGFloat = 1
    @State private var lifted = false
    @State private var breathe = false
    @State private var ring: CGFloat

    init(session: BreakSession, onSnooze: @escaping () -> Void, onSkip: @escaping () -> Void) {
        self.session = session
        self.onSnooze = onSnooze
        self.onSkip = onSkip
        // Open on the right words: no blink text when blink guidance is off or the intro is already over.
        let stage: Stage = if session.kind == .long {
            .rest(tip: 0)
        } else if session.blinkGuidance, Date() < session.countdownStart {
            .blink
        } else {
            .lookFar
        }
        _stage = State(initialValue: stage)
        // A view rebuilt mid-break (a display was added) starts the ring at what's left, not full.
        let countdown = session.endsAt.timeIntervalSince(session.countdownStart)
        _ring = State(initialValue: countdown > 0 ? min(1, max(0, session.endsAt.timeIntervalSinceNow) / countdown) : 0)
    }

    private var accent: Color { Palette.accent(session.kind) }

    var body: some View {
        ZStack {
            Backdrop(reduceTransparency: reduceTransparency)

            VStack(spacing: 44) {
                ZStack {
                    Circle().stroke(.white.opacity(0.12), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: ring)
                        .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if stage == .lookFar, !reduceMotion {
                        Ripples(color: accent).offset(y: -24).transition(.opacity)
                    }
                    Orb(size: 120, kind: session.kind, openness: openness)
                        .scaleEffect(orbScale * (breathe ? 0.85 : 1))
                        .offset(y: lifted ? -24 : 0)
                }
                .frame(width: 220, height: 220)

                VStack(spacing: 12) {
                    Text(title)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text(subtitle)
                        .font(.system(size: 19, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                    if session.kind == .long {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(remaining(at: context.date))
                                .font(.system(size: 28, weight: .light, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.top, 8)
                        }
                    }
                }
                .id(stage)
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
                .accessibilityElement(children: .combine)
            }
            .scaleEffect(shown || reduceMotion ? 1 : 0.96)

            VStack(spacing: 14) {
                Spacer()
                HStack(spacing: 12) {
                    Button("Snooze \(session.snoozeMinutes) min", action: onSnooze)
                    Button("Skip", action: onSkip)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                // Only the mouse's display holds key focus; the others' buttons must not look disabled.
                .environment(\.controlActiveState, .key)
                Text("esc to skip")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.bottom, 56)
        }
        .foregroundStyle(.white.opacity(0.92))
        .environment(\.colorScheme, .dark)
        .task { await play() }
        .onChange(of: session.ending) { _, ending in
            guard ending, !reduceMotion else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                orbScale = 1
                lifted = false
                breathe = false
            }
        }
    }

    // MARK: - Text

    private var distance: String {
        Locale.current.measurementSystem == .us ? "20 feet" : "6 meters"
    }

    private static let tips = [
        "Stand up and roll your shoulders back.",
        "Look out a window, as far as you can see.",
        "Roll your eyes slowly in a wide circle.",
        "Get a glass of water.",
        "Close your eyes for a few slow breaths.",
    ]

    private var title: String {
        switch stage {
        case .blink: "Blink slowly"
        case .lookFar: "Look far away"
        case .rest: "Time for a longer rest"
        }
    }

    private var subtitle: String {
        switch stage {
        case .blink: "Close your eyes fully, twice."
        case .lookFar: "Find something at least \(distance) away and let your eyes relax."
        case .rest(let tip): Self.tips[tip % Self.tips.count]
        }
    }

    private func remaining(at date: Date) -> String {
        let seconds = max(0, Int(session.endsAt.timeIntervalSince(date).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - Sequence

    private func play() async {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { shown = true }

        if session.kind == .long {
            stage = .rest(tip: 0)
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) { breathe = true }
            }
            startRing()
            var tip = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(45))
                tip += 1
                withAnimation(.smooth(duration: 0.5)) { stage = .rest(tip: tip) }
            }
            return
        }

        // A view rebuilt mid-break (a display was added) joins at the current point instead of restarting.
        if session.blinkGuidance, Date() < session.countdownStart {
            stage = .blink
            try? await Task.sleep(for: .seconds(BreakTiming.fadeIn))
            for _ in 0..<2 where !Task.isCancelled {
                if reduceMotion {
                    withAnimation(.easeInOut(duration: 0.3)) { openness = 0.3 }
                } else {
                    withAnimation(.easeIn(duration: 0.5)) { openness = 0.04 }
                }
                try? await Task.sleep(for: .milliseconds(850))
                withAnimation(.easeOut(duration: 0.6)) { openness = 1 }
                try? await Task.sleep(for: .milliseconds(1150))
            }
        } else if Date() < session.countdownStart {
            try? await Task.sleep(for: .seconds(session.countdownStart.timeIntervalSinceNow))
        }
        guard !Task.isCancelled else { return }
        withAnimation(.smooth(duration: 0.5)) { stage = .lookFar }
        if !reduceMotion {
            withAnimation(.easeInOut(duration: 4)) {
                orbScale = 28 / 120
                lifted = true
            }
        }
        startRing()
    }

    /// One linear animation from what's left (set in `init`) to empty, not a per-frame timer.
    private func startRing() {
        withAnimation(.linear(duration: max(0, session.endsAt.timeIntervalSinceNow))) { ring = 0 }
    }
}

/// Three rings that drift out from the distant orb, staggered, over and over.
private struct Ripples: View {
    let color: Color
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { canvas, size in
                let t = context.date.timeIntervalSince(start)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for ring in 0..<3 {
                    let local = t - Double(ring) * 2
                    guard local >= 0 else { continue }
                    let progress = local.truncatingRemainder(dividingBy: 6) / 6
                    let radius = 14 * (1 + 2.2 * progress)
                    let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                        width: radius * 2, height: radius * 2))
                    canvas.stroke(circle, with: .color(color.opacity(0.35 * (1 - progress))), lineWidth: 1.5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Blurred desktop under a deep teal gradient; opaque with Reduce Transparency.
struct Backdrop: View {
    var reduceTransparency: Bool

    var body: some View {
        ZStack {
            if !reduceTransparency { VisualEffectBlur() }
            LinearGradient(colors: Palette.night, startPoint: .top, endPoint: .bottom)
                .opacity(reduceTransparency ? 1 : 0.8)
            RadialGradient(colors: [Palette.glow.opacity(0.18), .clear], center: .center, startRadius: 0,
                           endRadius: 460)
        }
        .ignoresSafeArea()
    }
}

private struct VisualEffectBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
