import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var model: AppModel
    let updates: Updates
    static let windowTitle = "Yonder Settings"

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralTab(model: model, updates: updates) }
            Tab("Breaks", systemImage: "eye") { BreaksTab(model: model) }
            Tab("Pausing", systemImage: "moon") { PausingTab(model: model) }
        }
        .frame(width: 500)
        .frame(minHeight: 460)
        .onAppear {
            // macOS activates apps cooperatively: an agent app launched in the background (as on first run) may not
            // come forward, which would leave Settings behind other windows.
            NSApp.activate()
            NSApp.windows.first { $0.title == Self.windowTitle }?.orderFrontRegardless()
        }
    }
}

// MARK: - General

struct GeneralTab: View {
    @Bindable var model: AppModel
    let updates: Updates
    private let sounds = ["Glass", "Tink", "Purr", "Blow", "Pop"]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Yonder").font(.title3.weight(.semibold))
                        Text("Look up. Look far. Rest your eyes.").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Toggle("Open at login", isOn: Binding { model.launchAtLogin } set: { model.setLaunchAtLogin($0) })
                Toggle("Show minutes until the next break in the menu bar", isOn: $model.settings.showTimeInMenuBar)
            }
            Section {
                Toggle("Play a sound when a break ends", isOn: $model.settings.soundEnabled)
                Picker("Sound", selection: $model.settings.soundName) {
                    ForEach(sounds, id: \.self) { Text($0).tag($0) }
                }
                .disabled(!model.settings.soundEnabled)
                .onChange(of: model.settings.soundName) { _, name in model.playSound(name) }
            } footer: {
                Text("You're looking away during a break, so a soft sound tells you it's over.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: Bundle.main.shortVersion)
                if updates.enabled {
                    Toggle("Check for updates automatically",
                           isOn: Binding { updates.automaticallyChecks } set: { updates.setAutomaticallyChecks($0) })
                    Button("Check for Updates…") { updates.check() }
                        .disabled(!updates.canCheck)
                }
            } footer: {
                if !updates.enabled {
                    Text("Development builds don't update themselves.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Breaks

struct BreaksTab: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                minutesPicker("Every", $model.settings.shortInterval, [10, 15, 20, 25, 30, 40, 45, 60])
                secondsPicker("For", $model.settings.shortDuration, [10, 15, 20, 30, 45, 60])
                Toggle("Start with two slow blinks", isOn: $model.settings.blinkGuidance)
            } header: {
                Text("Look far away")
            } footer: {
                Text("The 20-20-20 rule eye doctors recommend: every 20 minutes, look at something 20 feet (6 m) away for 20 seconds.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Take a longer rest", isOn: $model.settings.longEnabled)
                minutesPicker("Every", $model.settings.longInterval, [40, 60, 90, 120])
                    .disabled(!model.settings.longEnabled)
                minutesPicker("For", $model.settings.longDuration, [2, 3, 5, 10, 15])
                    .disabled(!model.settings.longEnabled)
            } header: {
                Text("Longer rest")
            } footer: {
                Text("In NIOSH studies, a 5-minute break each hour reduced eye strain without lowering output. It takes the place of a look-far break.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Remind me to blink", isOn: $model.settings.blinkEnabled)
                minutesPicker("Every", $model.settings.blinkInterval, [3, 5, 10, 15])
                    .disabled(!model.settings.blinkEnabled)
            } header: {
                Text("Blinking")
            } footer: {
                Text("People blink less and less fully at a screen. A small pill under the menu bar reminds you, nothing more.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Heads-up before a break", selection: $model.settings.headsUpLead) {
                    Text("Off").tag(TimeInterval(0))
                    ForEach([5, 10, 30], id: \.self) { Text("\($0) seconds").tag(TimeInterval($0)) }
                }
                minutesPicker("Snooze for", $model.settings.snoozeLength, [2, 5, 10])
            }

            Section {
                HStack {
                    Button("Preview Break") { model.breakNow(.short) }
                    Button("Preview Rest") { model.breakNow(.long) }
                    Spacer()
                    Button("Restore Defaults") { model.restoreDefaults() }
                        .disabled(model.isUsingRecommended)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func minutesPicker(_ title: String, _ value: Binding<TimeInterval>, _ options: [Int]) -> some View {
        Picker(title, selection: value) {
            ForEach(options, id: \.self) { Text("\($0) min").tag(TimeInterval($0 * 60)) }
        }
    }

    private func secondsPicker(_ title: String, _ value: Binding<TimeInterval>, _ options: [Int]) -> some View {
        Picker(title, selection: value) {
            ForEach(options, id: \.self) { Text("\($0) seconds").tag(TimeInterval($0)) }
        }
    }
}

// MARK: - Pausing

struct PausingTab: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Consider me away after", selection: $model.settings.awayAfter) {
                    ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) min without input").tag(TimeInterval($0 * 60)) }
                }
            } header: {
                Text("When you step away")
            } footer: {
                Text("The timer only runs while you use the Mac. Five minutes away, or locking the screen, counts as a break.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Playing a game", isOn: $model.settings.pauseForGames)
                Toggle("Watching a video", isOn: $model.settings.pauseForVideo)
                Toggle("In a call or meeting", isOn: $model.settings.pauseForCalls)
            } header: {
                Text("Hold breaks while")
            } footer: {
                Text("A break that comes due waits until you're done, then starts. Video counts when it's fullscreen or you're just watching; a call when an app uses the camera or microphone.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.settings.pausedApps) { app in
                    HStack {
                        AppIcon(bundleID: app.bundleID)
                        Text(app.name)
                        Spacer()
                        Button {
                            model.settings.pausedApps.removeAll { $0 == app }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(app.name)")
                    }
                }
                AddAppMenu { app in
                    if !model.settings.pausedApps.contains(app) { model.settings.pausedApps.append(app) }
                }
            } header: {
                Text("Also hold breaks while using")
            }

            Section {
                Toggle("Only remind me during set hours", isOn: $model.settings.scheduleEnabled)
                Group {
                    DatePicker("From", selection: timeBinding(\.scheduleFrom), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: timeBinding(\.scheduleTo), displayedComponents: .hourAndMinute)
                    LabeledContent("On") { WeekdayPicker(days: $model.settings.scheduleDays) }
                }
                .disabled(!model.settings.scheduleEnabled)
            } header: {
                Text("Active hours")
            } footer: {
                Text("Pause from the menu bar for a while, or until you resume.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Minutes after midnight, edited as a time of day.
    private func timeBinding(_ keyPath: WritableKeyPath<Settings, Int>) -> Binding<Date> {
        Binding {
            let minutes = model.settings[keyPath: keyPath]
            // Wall-clock components, so a daylight-saving day still shows the saved time.
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.settings[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

/// Seven round toggles in the locale's week order.
private struct WeekdayPicker: View {
    @Binding var days: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
                let on = days.contains(weekday)
                Button {
                    if on { days.remove(weekday) } else { days.insert(weekday) }
                } label: {
                    Text(symbols[weekday - 1])
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(on ? Palette.accent : Color.secondary.opacity(0.15)))
                        .foregroundStyle(on ? Color(light: .white, dark: .black.opacity(0.8)) : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.weekdaySymbols[weekday - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// "Add App…": the running apps, or any app from a file panel.
private struct AddAppMenu: View {
    let add: (Settings.PausedApp) -> Void

    var body: some View {
        Menu("Add App…") {
            let apps = NSWorkspace.shared.runningApplications
                .filter {
                    $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                        && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            ForEach(apps, id: \.processIdentifier) { app in
                Button(app.localizedName ?? app.bundleIdentifier ?? "App") {
                    add(.init(bundleID: app.bundleIdentifier ?? "", name: app.localizedName ?? ""))
                }
            }
            Divider()
            Button("Choose…") { choose() }
        }
        .fixedSize()
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        add(.init(bundleID: id, name: name))
    }
}

private struct AppIcon: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "app").frame(width: 20, height: 20)
        }
    }
}

extension Bundle {
    var shortVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
