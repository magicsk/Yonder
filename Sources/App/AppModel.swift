import AppKit
import Observation
import OSLog
import ServiceManagement

private let log = Logger(subsystem: "eu.magicsk.yonder", category: "breaks")

/// Owns the break engine and connects it to the Mac: a 1-second tick, the system probes, lock and sleep, the overlays,
/// the sound and today's numbers.
@Observable
final class AppModel {
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            engine.settings = settings
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Keys.settings) }
            updateMenuBar()
        }
    }

    private(set) var engine: BreakEngine
    private(set) var stats: DayStats

    // The menu bar label reads only these, so it redraws when they change, not every tick.
    private(set) var menuSymbol = "eye"
    private(set) var menuMinutes: Int?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let overlay = OverlayController()
    @ObservationIgnored private var snapshot = SystemSnapshot()
    @ObservationIgnored private var videoEngaged = false
    @ObservationIgnored private var busyVideoProbes = 0
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var lockReasons: Set<String> = []
    @ObservationIgnored private var sleptAt: Date?
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    private enum Keys {
        static let settings = "settings"
        static let stats = "stats"
        static let launchedBefore = "launchedBefore"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let settings = defaults.data(forKey: Keys.settings)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        self.settings = settings
        engine = BreakEngine(settings: settings)
        stats = defaults.data(forKey: Keys.stats)
            .flatMap { try? JSONDecoder().decode(DayStats.self, from: $0) } ?? DayStats()
    }

    /// Read once per process, so the Settings scene and `start()` agree even after `start()` records the launch.
    static let isFirstLaunch = !UserDefaults.standard.bool(forKey: Keys.launchedBefore)

    func start() {
        if Self.isFirstLaunch {
            defaults.set(true, forKey: Keys.launchedBefore)
            // Only an installed copy starts at login, not one run from a build folder or Downloads.
            if Bundle.main.bundlePath.hasPrefix("/Applications/") { setLaunchAtLogin(true) }
        }
        observeSystem()
        // The first audio and camera queries load their plug-ins (~0.4 s); do it off the main thread.
        Task.detached(priority: .utility) { SystemProbes.warmUp() }
        lastTick = Date()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                guard let self else { return }
                self.tick()
            }
        }
    }

    // MARK: - Tick

    private func tick() {
        let now = Date()
        // Clamped: a long gap is sleep, which `didWake` reports as time away.
        let elapsed = min(max(now.timeIntervalSince(lastTick), 0), 10)
        lastTick = now
        ticks += 1
        let idle = SystemProbes.idleSeconds()
        // Every 5 s, and every second just before and during the heads-up, so a fresh reading decides whether the
        // break shows. Never during a break (the engine ignores probes then, and the scan would cost animation frames).
        let aboutToBreak: Bool
        switch engine.phase {
        case .headsUp: aboutToBreak = true
        // Active right now by the engine's own rule (not its last tick), so the first tick back from being away, or
        // the end of a video, is read fresh before a due break can start.
        case .counting:
            let activeNow = lockReasons.isEmpty && (idle < settings.awayAfter || snapshot.videoAppName != nil)
            aboutToBreak = engine.hold == nil && activeNow && engine.untilBreak <= 2
        case .onBreak: aboutToBreak = false
        }
        let onBreak = if case .onBreak = engine.phase { true } else { false }
        if !onBreak, ticks % 5 == 0 || aboutToBreak {
            snapshot = SystemProbes.snapshot()
            updateVideo(idle: idle)
        }
        var signals = Signals(idle: idle, locked: !lockReasons.isEmpty, watching: snapshot.videoAppName != nil)
        signals.smartPause = smartPauseReason()
        let hold = engine.hold
        apply(engine.tick(now: now, elapsed: elapsed, signals: signals))
        if engine.hold != hold { log.info("Hold: \(String(describing: self.engine.hold), privacy: .public)") }
        if stats.day != DayStats.today() { stats = DayStats() }
        updateMenuBar()
    }

    /// Video counts once it's watched: fullscreen, or no input for 30 s. Moving the mouse twice in a row (two probes
    /// with input in the last 5 s) means the user is working beside it again.
    private func updateVideo(idle: TimeInterval) {
        guard snapshot.videoAppName != nil else {
            videoEngaged = false
            busyVideoProbes = 0
            return
        }
        if snapshot.frontmostIsFullscreen || idle >= 30 {
            videoEngaged = true
            busyVideoProbes = 0
        } else if idle < 5 {
            busyVideoProbes += 1
            if busyVideoProbes >= 2 { videoEngaged = false }
        } else {
            busyVideoProbes = 0
        }
    }

    private func smartPauseReason() -> String? {
        if settings.pauseForCalls, snapshot.inCall { return "In a call" }
        if settings.pauseForVideo, videoEngaged, let app = snapshot.videoAppName { return "Video in \(app)" }
        guard let front = snapshot.frontmost else { return nil }
        if settings.pauseForGames, front.isGame { return "Playing \(front.name)" }
        if settings.pausedApps.contains(where: { $0.bundleID == front.bundleID }) { return "Using \(front.name)" }
        return nil
    }

    // MARK: - Events

    private func apply(_ events: [BreakEngine.Event]) {
        for event in events {
            log.info("Event: \(String(describing: event), privacy: .public)")
            switch event {
            case .headsUp(let kind, let until):
                overlay.showHeadsUp(kind: kind, until: until,
                                    onStart: { [weak self] in self?.breakNow() },
                                    onSnooze: { [weak self] in self?.snooze() },
                                    onSkip: { [weak self] in self?.skip() })
            case .headsUpCanceled:
                overlay.hideHeadsUp()
            case .breakStarted(let kind, let endsAt):
                overlay.hideHeadsUp()
                overlay.hideBlink()
                overlay.showBreak(BreakSession(kind: kind, endsAt: endsAt, settings: settings),
                                  onSnooze: { [weak self] in self?.snooze() },
                                  onSkip: { [weak self] in self?.skip() })
            case .finished(_, let outcome):
                overlay.hideHeadsUp()
                overlay.hideBreak(completed: outcome == .taken)
                stats.record(outcome)
                if let data = try? JSONEncoder().encode(stats) { defaults.set(data, forKey: Keys.stats) }
                if outcome == .taken, settings.soundEnabled { playSound(settings.soundName) }
            case .blink:
                overlay.showBlink()
            }
        }
        updateMenuBar()
    }

    // MARK: - Actions

    func breakNow(_ kind: BreakKind? = nil) {
        apply(engine.startBreak(kind, now: Date()))
    }

    func snooze() { apply(engine.snooze()) }
    func skip() { apply(engine.skip()) }
    func pause(until date: Date?) { apply(engine.pause(until: date)) }

    func resume() {
        engine.resume()
        updateMenuBar()
    }

    /// Everything but the paused-apps list matches `Settings()`.
    var isUsingRecommended: Bool {
        var recommended = Settings()
        recommended.pausedApps = settings.pausedApps
        return settings == recommended
    }

    func restoreDefaults() {
        let apps = settings.pausedApps
        settings = Settings()
        settings.pausedApps = apps
    }

    func playSound(_ name: String) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = 0.4
        sound.play()
    }

    /// Whether the app opens at login, as the system reports it. Stored, so Settings updates when the first launch
    /// registers it after the window is already showing.
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("Launch at login: \(error.localizedDescription, privacy: .public)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Status

    /// The menu's headline and an optional second line.
    var status: (title: String, detail: String?) {
        switch engine.hold {
        case .manual(let until?):
            return ("Paused until \(until.formatted(date: .omitted, time: .shortened))", nil)
        case .manual(nil):
            return ("Paused", "Breaks are off until you resume.")
        case .schedule:
            return ("Outside active hours", "Breaks follow your schedule.")
        case .smart(let reason):
            let due = engine.untilBreak == 0
            return (due ? "Break after this" : nextBreakText, "Holding breaks: \(reason.lowercasedFirst)")
        case nil:
            break
        }
        switch engine.phase {
        case .onBreak: return ("On a break", nil)
        case .headsUp: return ("Break starting", nil)
        case .counting:
            if engine.isAway { return ("Away", "The timer waits while you're away.") }
            return (nextBreakText, nil)
        }
    }

    private var nextBreakText: String {
        let minutes = Int((engine.untilBreak / 60).rounded(.up))
        let name = engine.nextKind == .long ? "Long break" : "Next break"
        return minutes <= 1 ? "\(name) in under a minute" : "\(name) in \(minutes) min"
    }

    /// 0…1 toward the next break.
    var progress: Double {
        guard settings.shortInterval > 0 else { return 0 }
        return min(1, engine.sinceBreak / settings.shortInterval)
    }

    private func updateMenuBar() {
        let symbol = engine.hold == nil ? "eye" : "eye.slash"
        if menuSymbol != symbol { menuSymbol = symbol }
        var minutes: Int?
        if settings.showTimeInMenuBar, engine.hold == nil, engine.phase == .counting {
            minutes = Int((engine.untilBreak / 60).rounded(.up))
        }
        if menuMinutes != minutes { menuMinutes = minutes }
    }

    // MARK: - System

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func flag(_ center: NotificationCenter, _ name: Notification.Name, _ reason: String, _ on: Bool) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if on { self.lockReasons.insert(reason) } else { self.lockReasons.remove(reason) }
                }
            }
        }
        flag(distributed, .init("com.apple.screenIsLocked"), "locked", true)
        flag(distributed, .init("com.apple.screenIsUnlocked"), "locked", false)
        flag(workspace, NSWorkspace.screensDidSleepNotification, "display", true)
        flag(workspace, NSWorkspace.screensDidWakeNotification, "display", false)
        flag(workspace, NSWorkspace.sessionDidResignActiveNotification, "session", true)
        flag(workspace, NSWorkspace.sessionDidBecomeActiveNotification, "session", false)

        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleptAt = Date() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                if let sleptAt = self.sleptAt { self.apply(self.engine.registerAway(now.timeIntervalSince(sleptAt))) }
                self.sleptAt = nil
                self.lastTick = now
            }
        }
    }

    #if DEBUG
    // MARK: - Preview (QA)

    /// `open Yonder.app --args -preview short|long|blink` shows one piece right away.
    func runPreview(_ name: String) {
        switch name {
        case "short": breakNow(.short)
        case "long": breakNow(.long)
        case "blink": overlay.showBlink()
        default: break
        }
    }
    #endif
}

/// Breaks taken and skipped today.
struct DayStats: Codable, Equatable {
    var day = DayStats.today()
    var taken = 0
    var skipped = 0

    /// The local calendar day (ISO 8601 formatting alone would use UTC).
    static func today() -> String {
        Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    mutating func record(_ outcome: BreakEngine.Outcome) {
        if day != Self.today() { self = DayStats() }
        switch outcome {
        case .taken: taken += 1
        case .skipped: skipped += 1
        case .snoozed, .canceled: break
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
