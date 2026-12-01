import Foundation
import Testing
@testable import Yonder

/// Drives a `BreakEngine` one second at a time from a fixed start date.
private struct Harness {
    var engine: BreakEngine
    var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var events: [BreakEngine.Event] = []

    init(_ configure: (inout Settings) -> Void = { _ in }) {
        var settings = Settings()
        configure(&settings)
        engine = BreakEngine(settings: settings)
    }

    /// Ticks once per second for `seconds`, collecting events.
    mutating func run(_ seconds: Int, _ signals: Signals = Signals()) {
        for _ in 0..<seconds {
            now = now.addingTimeInterval(1)
            events += engine.tick(now: now, elapsed: 1, signals: signals)
        }
    }

    mutating func take() -> [BreakEngine.Event] {
        defer { events = [] }
        return events
    }
}

private func minutes(_ m: Int) -> Int { m * 60 }

/// Whole one-second ticks that cover a break of `kind`.
private func ticks(_ kind: BreakKind, _ settings: Settings = Settings()) -> Int {
    Int(settings.breakLength(kind).rounded(.up))
}

@Suite struct BreakEngineTests {
    @Test func defaultsFollowTheRecommendations() {
        let settings = Settings()
        #expect(settings.shortInterval == 20 * 60)
        #expect(settings.shortDuration == 20)
        #expect(settings.longInterval == 60 * 60)
        #expect(settings.longDuration == 5 * 60)
        // The 20 seconds are all look-far time: the fade-in and blink intro come first.
        #expect(settings.breakLength(.short) == BreakTiming.fadeIn + BreakTiming.blinkIntro + 20)
    }

    @Test func headsUpThenBreakAfterTwentyActiveMinutes() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(20) - 1)
        #expect(h.take().isEmpty)
        h.run(1)
        guard case .headsUp(.short, _) = h.take().first else { Issue.record("no heads-up"); return }
        h.run(10)
        guard case .breakStarted(.short, let endsAt) = h.take().last else { Issue.record("no break"); return }
        #expect(endsAt == h.now.addingTimeInterval(Settings().breakLength(.short)))
        h.run(ticks(.short))
        #expect(h.take() == [.finished(.short, .taken)])
        #expect(h.engine.sinceBreak == 0)
    }

    @Test func idleTimeDoesNotCount() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(10))
        h.run(minutes(2), Signals(idle: 150)) // reading or away, under the natural-break threshold
        #expect(h.engine.sinceBreak == Double(minutes(10)))
        #expect(h.engine.isAway)
        h.run(1)
        #expect(!h.engine.isAway)
    }

    @Test func fiveMinutesAwayCountsAsABreak() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(15))
        // Idle grows past the away threshold; the idle seconds before it count toward the natural break.
        for second in 121...300 { h.run(1, Signals(idle: Double(second))) }
        #expect(h.engine.sinceBreak == 0)
        #expect(h.engine.sinceLong == 0)
    }

    @Test func videoKeepsCountingWithoutInput() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(10), Signals(idle: 600, watching: true))
        #expect(h.engine.sinceBreak == Double(minutes(10)))
        #expect(!h.engine.isAway)
    }

    @Test func aHeldBreakSurvivesAVideoEndingWithoutInput() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(18))
        // Ten minutes of hands-off video holds the due break...
        for second in 1...minutes(10) {
            h.run(1, Signals(idle: Double(second), watching: true, smartPause: "Video"))
        }
        #expect(h.take().isEmpty)
        // ...then the video ends and the user sits a moment before touching anything.
        for second in 601...630 { h.run(1, Signals(idle: Double(second))) }
        #expect(h.engine.sinceBreak == Double(minutes(28)), "the video's idle time is not a natural break")
        h.run(Int(BreakTiming.clearBeforeBreak))
        guard case .headsUp = h.take().first else { Issue.record("the held break never came"); return }
    }

    @Test func aShortVideoDoesNotCountAsTimeAway() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(18))
        for second in 1...90 { h.run(1, Signals(idle: Double(second), watching: true)) }
        // The video ends; the user sits without input until 5 minutes after their last input.
        for second in 91...300 { h.run(1, Signals(idle: Double(second))) }
        #expect(h.engine.sinceBreak > 0, "only 3.5 minutes away since the video ended: not a natural break")
        // Five minutes after the video ended, it is one.
        for second in 301...390 { h.run(1, Signals(idle: Double(second))) }
        #expect(h.engine.sinceBreak == 0)
    }

    @Test func turningLongRestsOffDuringTheHeadsUpReannounces() {
        var h = Harness {
            $0.blinkEnabled = false
            $0.shortInterval = Double(minutes(60))
        }
        h.run(minutes(60))
        guard case .headsUp(.long, _) = h.take().first else { Issue.record("expected a long heads-up"); return }
        h.engine.settings.longEnabled = false
        h.run(1)
        #expect(h.take() == [.headsUpCanceled])
        h.run(1)
        guard case .headsUp(.short, _) = h.take().first else {
            Issue.record("the short heads-up should come on the next tick")
            return
        }
    }

    @Test func smartPauseHoldsADueBreakUntilClear() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(25), Signals(smartPause: "Game"))
        #expect(h.take().isEmpty)
        #expect(h.engine.hold == .smart("Game"))
        #expect(h.engine.sinceBreak == Double(minutes(25)), "screen time keeps accruing while a break is held")
        h.run(Int(BreakTiming.clearBeforeBreak) - 1)
        #expect(h.take().isEmpty)
        h.run(1)
        guard case .headsUp = h.take().first else { Issue.record("no heads-up once clear"); return }
    }

    @Test func smartPauseDuringHeadsUpCancelsIt() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(20))
        _ = h.take()
        h.run(1, Signals(smartPause: "Call"))
        #expect(h.take() == [.headsUpCanceled])
        #expect(h.engine.phase == .counting)
    }

    @Test func everyThirdBreakIsLong() {
        var h = Harness {
            $0.blinkEnabled = false
            $0.headsUpLead = 0
        }
        var kinds: [BreakKind] = []
        for _ in 0..<3 {
            h.run(minutes(20))
            for case .breakStarted(let kind, _) in h.take() { kinds.append(kind) }
            h.run(ticks(kinds.last ?? .short, h.engine.settings))
            _ = h.take()
        }
        #expect(kinds == [.short, .short, .long])
        #expect(h.engine.sinceLong == 0)
    }

    @Test func snoozeAsksAgainLater() {
        var h = Harness {
            $0.blinkEnabled = false
            $0.headsUpLead = 0
        }
        h.run(minutes(20))
        _ = h.take()
        #expect(h.engine.snooze() == [.finished(.short, .snoozed)])
        h.run(minutes(5) - 1)
        #expect(h.take().isEmpty)
        h.run(1)
        guard case .breakStarted = h.take().first else { Issue.record("no break after snooze"); return }
    }

    @Test func skipResetsTheCycle() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(20))
        #expect(h.engine.skip() == [.finished(.short, .skipped)])
        #expect(h.engine.phase == .counting)
        #expect(h.engine.sinceBreak == 0)
    }

    @Test func manualPauseFreezesAndResumeStartsFresh() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(10))
        _ = h.engine.pause(until: h.now.addingTimeInterval(3600))
        h.run(minutes(30))
        #expect(h.take().isEmpty)
        #expect(h.engine.sinceBreak == Double(minutes(10)))
        h.engine.resume()
        #expect(h.engine.sinceBreak == 0)
        #expect(h.engine.hold == nil)
    }

    @Test func timedPauseEndsByItself() {
        var h = Harness { $0.blinkEnabled = false }
        _ = h.engine.pause(until: h.now.addingTimeInterval(60))
        h.run(61)
        #expect(h.engine.pausedUntil == nil)
        #expect(h.engine.hold == nil)
    }

    @Test func breakNowWorksWhilePausedAndEnds() {
        var h = Harness { $0.blinkEnabled = false }
        _ = h.engine.pause(until: nil)
        _ = h.engine.startBreak(.short, now: h.now)
        h.run(ticks(.short))
        #expect(h.take() == [.finished(.short, .taken)])
    }

    @Test func lockingDuringABreakCountsItTaken() {
        var h = Harness { $0.blinkEnabled = false }
        _ = h.engine.startBreak(.long, now: h.now)
        h.run(1, Signals(locked: true))
        #expect(h.take() == [.finished(.long, .taken)])
    }

    @Test func sleepCountsAsAway() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(15))
        _ = h.engine.registerAway(600)
        #expect(h.engine.sinceBreak == 0)
    }

    @Test func blinkNudgeSkipsTheMinuteBeforeABreak() {
        var h = Harness {
            $0.longEnabled = false
            $0.blinkInterval = 390
        }
        h.run(minutes(20) - 1)
        let blinks = h.take().filter { $0 == .blink }.count
        // At 6.5 and 13 min; the one at 19.5 min would land 30 s before the break, inside the quiet zone.
        #expect(blinks == 2)
    }

    @Test func outsideActiveHoursNothingCounts() {
        var h = Harness {
            $0.scheduleEnabled = true
            $0.scheduleDays = []
        }
        h.run(minutes(30))
        #expect(h.engine.sinceBreak == 0)
        #expect(h.engine.hold == .schedule)
    }

    @Test func awayOutsideActiveHoursStillCountsAsABreak() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(19))
        h.engine.settings.scheduleEnabled = true
        h.engine.settings.scheduleDays = []
        h.run(minutes(6), Signals(locked: true)) // locked overnight, outside active hours, Mac awake
        h.engine.settings.scheduleEnabled = false
        h.run(minutes(1))
        #expect(h.take().isEmpty, "yesterday's screen time must not bring a break right after unlocking")
        #expect(h.engine.sinceBreak == Double(minutes(1)))
    }

    @Test func raisingTheIntervalDuringTheHeadsUpCancelsIt() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(20))
        _ = h.take()
        h.engine.settings.shortInterval = Double(minutes(60))
        h.run(1)
        #expect(h.take() == [.headsUpCanceled])
        h.run(30)
        #expect(h.take().isEmpty)
    }

    @Test func aHoldWhileLockedRestartsTheClearWindow() {
        var h = Harness { $0.blinkEnabled = false }
        h.run(minutes(20) - 1, Signals(smartPause: "Game"))
        h.run(14)
        h.run(10, Signals(locked: true, smartPause: "Game"))
        h.run(1)
        #expect(h.take().isEmpty)
        h.run(14)
        guard case .headsUp = h.take().first else { Issue.record("no heads-up after a full clear window"); return }
    }

    @Test func overnightScheduleBelongsToTheDayItStarted() throws {
        var settings = Settings()
        settings.scheduleEnabled = true
        settings.scheduleFrom = 22 * 60
        settings.scheduleTo = 2 * 60
        settings.scheduleDays = [6] // Friday
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func date(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        }
        // 2026-12-04 is a Friday.
        #expect(settings.isWithinSchedule(date(4, 23), calendar: calendar))
        #expect(settings.isWithinSchedule(date(5, 1), calendar: calendar))
        #expect(!settings.isWithinSchedule(date(5, 3), calendar: calendar))
        #expect(!settings.isWithinSchedule(date(5, 23), calendar: calendar))
        #expect(!settings.isWithinSchedule(date(4, 12), calendar: calendar))
    }
}
