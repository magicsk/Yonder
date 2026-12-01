import Foundation

/// Everything the user can change. Stored as one JSON value in UserDefaults; `Settings()` is the recommended setup.
struct Settings: Codable, Equatable {
    // Look-far break: the 20-20-20 rule (AOA, AAO): every 20 minutes, 20 seconds looking 20 feet (6 m) away.
    var shortInterval: TimeInterval = 20 * 60
    var shortDuration: TimeInterval = 20
    /// A few seconds of slow, full blinks before the look-far countdown starts.
    var blinkGuidance = true

    // Longer rest: NIOSH field studies found a 5-minute break each hour cut eye soreness without losing output.
    var longEnabled = true
    var longInterval: TimeInterval = 60 * 60
    var longDuration: TimeInterval = 5 * 60

    /// A small "blink" reminder between breaks: blink rate drops on screens, and blink prompts restore it.
    var blinkEnabled = true
    var blinkInterval: TimeInterval = 5 * 60

    var headsUpLead: TimeInterval = 10
    var snoozeLength: TimeInterval = 5 * 60
    /// No input for this long means the user stepped away, and the timer stops.
    var awayAfter: TimeInterval = 120

    // Smart pause: hold a due break while one of these is going on.
    var pauseForGames = true
    var pauseForVideo = true
    var pauseForCalls = true
    var pausedApps: [PausedApp] = []

    // Active hours.
    var scheduleEnabled = false
    /// Minutes after midnight.
    var scheduleFrom = 9 * 60
    var scheduleTo = 18 * 60
    /// `Calendar` weekdays, 1 = Sunday.
    var scheduleDays: Set<Int> = [2, 3, 4, 5, 6]

    var showTimeInMenuBar = false
    var soundEnabled = true
    var soundName = "Glass"

    struct PausedApp: Codable, Equatable, Hashable, Identifiable {
        var bundleID: String
        var name: String
        var id: String { bundleID }
    }

    /// How long a break of `kind` keeps the overlay up: the fade-in, the blink intro (look-far only), then the
    /// countdown itself, so the 20 seconds are all looking far.
    func breakLength(_ kind: BreakKind) -> TimeInterval {
        switch kind {
        case .short: BreakTiming.fadeIn + (blinkGuidance ? BreakTiming.blinkIntro : 0) + shortDuration
        case .long: BreakTiming.fadeIn + longDuration
        }
    }

    /// Whether `date` falls inside the active hours (always true with the schedule off). A range that ends before it
    /// starts runs overnight, and its late part counts for the day it started.
    func isWithinSchedule(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard scheduleEnabled else { return true }
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let weekday = parts.weekday ?? 1
        if scheduleFrom == scheduleTo { return scheduleDays.contains(weekday) }
        if scheduleFrom < scheduleTo {
            return scheduleDays.contains(weekday) && minute >= scheduleFrom && minute < scheduleTo
        }
        if minute >= scheduleFrom { return scheduleDays.contains(weekday) }
        let yesterday = weekday == 1 ? 7 : weekday - 1
        return minute < scheduleTo && scheduleDays.contains(yesterday)
    }
}

/// Fixed timings of the break sequence, shared by the engine and the overlay.
enum BreakTiming {
    static let fadeIn: TimeInterval = 0.8
    /// Two slow blinks before the look-far countdown.
    static let blinkIntro: TimeInterval = 4
    static let fadeOut: TimeInterval = 0.6
    /// Idle, locked or asleep this long counts as a break already taken.
    static let naturalBreak: TimeInterval = 5 * 60
    /// A held break waits until nothing has paused it for this long.
    static let clearBeforeBreak: TimeInterval = 15
    /// No blink reminder this close to a break.
    static let blinkQuietZone: TimeInterval = 60
}
