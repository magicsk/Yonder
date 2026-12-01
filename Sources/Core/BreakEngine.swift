import Foundation

enum BreakKind: String, Codable {
    /// Look far away (20-20-20).
    case short
    /// Get up and rest.
    case long
}

/// What the Mac reported for one tick. The app fills it from `SystemProbes` and the user's smart-pause settings.
struct Signals: Equatable {
    /// Seconds since the last keyboard, mouse or trackpad input.
    var idle: TimeInterval = 0
    /// Screen locked, display asleep, or another user's session in front.
    var locked = false
    /// A player or browser keeps the display awake (video), so no input still means eyes on the screen.
    var watching = false
    /// A game, video, call or listed app is in front and wants no interruption; says which, for the menu.
    var smartPause: String?
}

/// The break timer. Pure state: the app feeds it ticks and user actions and acts on the events it returns, which keeps
/// every rule here testable with plain values.
///
/// Time accrues only while the user is at the screen. A due break waits while something holds it (a game, a video, a
/// call), and time keeps accruing, since that is still screen time; the break comes once the hold has been clear for a
/// few seconds. Being away long enough counts as a break.
struct BreakEngine {
    enum Phase: Equatable {
        case counting
        case headsUp(BreakKind, until: Date)
        case onBreak(BreakKind, endsAt: Date)
    }

    enum Outcome: Equatable {
        case taken, skipped, snoozed
        /// Dropped by a manual pause; not counted.
        case canceled
    }

    enum Event: Equatable {
        case headsUp(BreakKind, until: Date)
        /// The heads-up went away but the break is still due (the user left, or a video started).
        case headsUpCanceled
        case breakStarted(BreakKind, endsAt: Date)
        /// A due break was resolved, from the heads-up or the overlay.
        case finished(BreakKind, Outcome)
        case blink
    }

    /// Why breaks wait right now, for the menu.
    enum Hold: Equatable {
        case manual(until: Date?)
        case schedule
        case smart(String)
    }

    var settings: Settings
    private(set) var phase: Phase = .counting
    /// Active screen time since the last break of any kind, and since the last long one.
    private(set) var sinceBreak: TimeInterval = 0
    private(set) var sinceLong: TimeInterval = 0
    private(set) var sinceBlink: TimeInterval = 0
    /// How long the user has been away, counting the idle time before they were judged away.
    private(set) var away: TimeInterval = 0
    /// Input-idle seconds spent watching video since the last input. They don't count as away when the video ends;
    /// new input (idle dropping below them) starts a fresh idle period.
    private var watchedIdle: TimeInterval = 0
    /// How long nothing has held breaks.
    private(set) var clear: TimeInterval = BreakTiming.clearBeforeBreak
    /// Manual pause; `.distantFuture` until resumed.
    private(set) var pausedUntil: Date?
    private(set) var hold: Hold?

    init(settings: Settings) {
        self.settings = settings
    }

    var isAway: Bool { away > 0 }
    var untilBreak: TimeInterval { max(0, settings.shortInterval - sinceBreak) }
    /// The kind of the next break: long once the long interval is (nearly) up, so it replaces a short one.
    var nextKind: BreakKind {
        settings.longEnabled && sinceLong >= settings.longInterval - settings.shortInterval / 2 ? .long : .short
    }

    // MARK: - Tick

    /// Advances the timer by `elapsed` seconds of wall time ending at `now`.
    mutating func tick(now: Date, elapsed: TimeInterval, signals: Signals) -> [Event] {
        if case .onBreak(let kind, let endsAt) = phase {
            hold = nil
            // Locking the screen during a break counts it as taken.
            guard signals.locked || now >= endsAt else { return [] }
            return finish(kind, .taken)
        }

        if let pausedUntil {
            if now < pausedUntil {
                hold = .manual(until: pausedUntil == .distantFuture ? nil : pausedUntil)
                return []
            }
            self.pausedUntil = nil
            resetCycle()
        }

        let active = !signals.locked && (signals.idle < settings.awayAfter || signals.watching)
        // Idle time spent watching a video isn't time away, so a video ending doesn't count as a break.
        let awayIdle = signals.locked ? 0 : max(0, signals.idle - watchedIdle)
        if signals.watching {
            watchedIdle = signals.idle
        } else if signals.idle < watchedIdle {
            watchedIdle = 0
        }
        // A hold seen at any point, even while away, restarts the clear window.
        if signals.smartPause != nil { clear = 0 }

        if !settings.isWithinSchedule(now) {
            hold = .schedule
            // Nothing accrues, but time away still counts, so yesterday's screen time doesn't carry into the morning.
            guard active else { return goAway(for: elapsed, idle: awayIdle) }
            away = 0
            return cancelHeadsUp()
        }

        guard active else {
            hold = nil
            return goAway(for: elapsed, idle: awayIdle)
        }
        away = 0
        sinceBreak += elapsed
        sinceLong += elapsed
        sinceBlink += elapsed

        if let reason = signals.smartPause {
            hold = .smart(reason)
            return cancelHeadsUp()
        }
        hold = nil
        clear += elapsed

        switch phase {
        case .counting:
            if sinceBreak >= settings.shortInterval, clear >= BreakTiming.clearBeforeBreak {
                let kind = nextKind
                guard settings.headsUpLead > 0 else { return startBreak(kind, now: now) }
                let until = now.addingTimeInterval(settings.headsUpLead)
                phase = .headsUp(kind, until: until)
                return [.headsUp(kind, until: until)]
            }
            if settings.blinkEnabled, sinceBlink >= settings.blinkInterval {
                sinceBlink = 0
                if untilBreak > BreakTiming.blinkQuietZone { return [.blink] }
            }
            return []
        case .headsUp(let kind, let until):
            // Settings changed during the heads-up (a longer interval, longer rests off): announce it afresh. A short
            // one that comes due as long meanwhile just stays short.
            guard sinceBreak >= settings.shortInterval, kind == .short || nextKind == .long else {
                return cancelHeadsUp()
            }
            return now >= until ? startBreak(kind, now: now) : []
        case .onBreak:
            return []
        }
    }

    /// The Mac slept for `duration`: count it as time away.
    mutating func registerAway(_ duration: TimeInterval) -> [Event] {
        if case .onBreak(let kind, _) = phase { return finish(kind, .taken) }
        return goAway(for: duration, idle: 0)
    }

    private mutating func goAway(for elapsed: TimeInterval, idle: TimeInterval) -> [Event] {
        away = max(away + elapsed, idle)
        if away >= BreakTiming.naturalBreak { resetCycle() }
        // A break that came due as the user left waits for their return.
        return cancelHeadsUp()
    }

    // MARK: - User actions

    /// Starts a break now: from the heads-up's "Start now", the menu's "Break now", or a preview.
    mutating func startBreak(_ kind: BreakKind? = nil, now: Date) -> [Event] {
        let kind = kind ?? phaseKind ?? nextKind
        let endsAt = now.addingTimeInterval(settings.breakLength(kind))
        phase = .onBreak(kind, endsAt: endsAt)
        return [.breakStarted(kind, endsAt: endsAt)]
    }

    /// Asks again in `settings.snoozeLength` of active time. A snoozed long break stays long.
    mutating func snooze() -> [Event] {
        guard let kind = phaseKind else { return [] }
        phase = .counting
        sinceBreak = max(0, settings.shortInterval - settings.snoozeLength)
        return [.finished(kind, .snoozed)]
    }

    mutating func skip() -> [Event] {
        guard let kind = phaseKind else { return [] }
        return finish(kind, .skipped)
    }

    /// Pauses until `date`, or until `resume()` with nil. Drops a break in progress.
    mutating func pause(until date: Date?) -> [Event] {
        pausedUntil = date ?? .distantFuture
        hold = .manual(until: date)
        guard let kind = phaseKind else { return [] }
        phase = .counting
        return [.finished(kind, .canceled)]
    }

    /// Ends a manual pause and starts a fresh cycle.
    mutating func resume() {
        guard pausedUntil != nil else { return }
        pausedUntil = nil
        hold = nil
        resetCycle()
    }

    // MARK: - Helpers

    private var phaseKind: BreakKind? {
        switch phase {
        case .counting: nil
        case .headsUp(let kind, _), .onBreak(let kind, _): kind
        }
    }

    private mutating func finish(_ kind: BreakKind, _ outcome: Outcome) -> [Event] {
        phase = .counting
        sinceBreak = 0
        sinceBlink = 0
        if kind == .long { sinceLong = 0 }
        return [.finished(kind, outcome)]
    }

    private mutating func cancelHeadsUp() -> [Event] {
        guard case .headsUp = phase else { return [] }
        phase = .counting
        return [.headsUpCanceled]
    }

    private mutating func resetCycle() {
        sinceBreak = 0
        sinceLong = 0
        sinceBlink = 0
    }
}
