import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

enum Palette {
    static let mint = Color(hex: 0x8FE0C8)
    static let mintCore = Color(hex: 0xD6FFF2)
    static let warm = Color(hex: 0xF2C9A0)
    static let warmCore = Color(hex: 0xFFF1E2)
    static let glow = Color(hex: 0x9FE3CF)
    /// The break backdrop, top to bottom.
    static let night = [Color(hex: 0x0A1826), Color(hex: 0x10323F), Color(hex: 0x1F5A57)]
    static let accent = Color(light: Color(hex: 0x2FA98C), dark: Color(hex: 0x5FD1B3))

    static func accent(_ kind: BreakKind) -> Color { kind == .long ? warm : mint }
    static func core(_ kind: BreakKind) -> Color { kind == .long ? warmCore : mintCore }
}

extension Color {
    init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

/// The app's one motif: a soft glowing orb. It blinks by squashing to a line.
struct Orb: View {
    var size: CGFloat
    var kind: BreakKind = .short
    /// 1 open, ~0 closed.
    var openness: CGFloat = 1

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Palette.core(kind), Palette.accent(kind)],
                                 center: UnitPoint(x: 0.42, y: 0.36), startRadius: 0, endRadius: size * 0.62))
            .frame(width: size, height: size)
            .scaleEffect(x: 1, y: max(openness, 0.04))
            .shadow(color: Palette.accent(kind).opacity(0.55), radius: size / 3)
            .accessibilityHidden(true)
    }
}

/// An orb that blinks twice, for the heads-up pill and the blink reminder.
struct BlinkingOrb: View {
    var size: CGFloat
    var kind: BreakKind = .short
    @State private var openness: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Orb(size: size, kind: kind, openness: openness)
            .task {
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(350))
                for _ in 0..<2 {
                    withAnimation(.easeIn(duration: 0.18)) { openness = 0.04 }
                    try? await Task.sleep(for: .milliseconds(260))
                    withAnimation(.easeOut(duration: 0.3)) { openness = 1 }
                    try? await Task.sleep(for: .milliseconds(520))
                }
            }
    }
}
