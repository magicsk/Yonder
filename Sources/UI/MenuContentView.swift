import SwiftUI

/// The menu bar icon, with the minutes left when the user turned that on, and an arrow while an update waits (found
/// in the background, it's otherwise only offered inside the menu).
struct MenuBarLabel: View {
    let model: AppModel
    let updates: Updates

    var body: some View {
        let text = [model.menuMinutes.map { "\($0)m" }, updates.waiting.map { _ in "↓" }].compactMap { $0 }
        if !text.isEmpty {
            Label(text.joined(separator: " "), systemImage: model.menuSymbol).labelStyle(.titleAndIcon)
                .accessibilityLabel(["Yonder",
                                     model.menuMinutes.map { "\($0) minutes to the next break" },
                                     updates.waiting.map { _ in "update available" }]
                    .compactMap { $0 }.joined(separator: ", "))
        } else {
            Image(systemName: model.menuSymbol)
                .accessibilityLabel("Yonder")
        }
    }
}

/// The popover under the menu bar icon.
struct MenuContentView: View {
    let model: AppModel
    let updates: Updates
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let status = model.status
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Orb(size: 22, kind: model.engine.nextKind)
                    .opacity(model.engine.hold == nil ? 1 : 0.35)
                    .padding(4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    if let detail = status.detail {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if model.engine.hold == nil, model.engine.phase == .counting, !model.engine.isAway {
                ProgressView(value: model.progress)
                    .tint(Palette.accent)
                    .animation(.smooth, value: model.progress)
            }

            HStack(spacing: 8) {
                Button {
                    model.breakNow()
                } label: {
                    Label("Break now", systemImage: "eye")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.accent)

                if case .manual = model.engine.hold {
                    Button {
                        model.resume()
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                } else {
                    Menu {
                        Button("For 30 minutes") { model.pause(until: .now.addingTimeInterval(30 * 60)) }
                        Button("For 1 hour") { model.pause(until: .now.addingTimeInterval(60 * 60)) }
                        Button("For 2 hours") { model.pause(until: .now.addingTimeInterval(2 * 60 * 60)) }
                        Button("Until tomorrow") { model.pause(until: Self.tomorrowMorning) }
                        Divider()
                        Button("Until I resume") { model.pause(until: nil) }
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
            }
            .controlSize(.large)
            .disabled(model.engine.phase != .counting)

            Divider()

            Label("Today: \(model.stats.taken) taken · \(model.stats.skipped) skipped", systemImage: "chart.bar")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let version = updates.waiting {
                Button {
                    updates.check()
                } label: {
                    Label("Yonder \(version) is available…", systemImage: "arrow.down.circle.fill")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .tint(Palette.accent)
                .disabled(!updates.canCheck)
            }

            Divider()

            HStack {
                Button("Settings…") {
                    openWindow(id: "settings")
                    NSApp.activate()
                }
                Spacer()
                Button("Quit Yonder") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
    }

    /// 5:00 tomorrow morning (or this morning, before 5).
    private static var tomorrowMorning: Date {
        Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 5, minute: 0),
                                  matchingPolicy: .nextTime) ?? .now.addingTimeInterval(12 * 60 * 60)
    }
}
