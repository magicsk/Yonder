import SwiftUI

/// The glass pill under the menu bar a few seconds before a break.
struct HeadsUpView: View {
    let kind: BreakKind
    let until: Date
    let onStart: () -> Void
    let onSnooze: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            BlinkingOrb(size: 18, kind: kind)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
                Text("\(kind == .long ? "Long break" : "Eye break") in \(seconds)")
                    .font(.system(size: 14, weight: .medium, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.smooth, value: seconds)
            }
            HStack(spacing: 6) {
                Button("Start now", action: onStart)
                Button("Snooze", action: onSnooze)
                Button("Skip", action: onSkip)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            // The pill never takes key focus (typing stays in the app in front); draw its buttons as active anyway.
            .environment(\.controlActiveState, .key)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(16)
        .fixedSize()
    }
}

/// The small reminder to blink between breaks.
struct BlinkReminderView: View {
    var body: some View {
        HStack(spacing: 10) {
            BlinkingOrb(size: 18)
            Text("Blink")
                .font(.system(size: 14, weight: .medium, design: .rounded))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(16)
        .fixedSize()
        .accessibilityLabel("Blink")
    }
}
