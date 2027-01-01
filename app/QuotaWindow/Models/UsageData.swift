import Foundation

/// Claude subscription quota. A nil share means Claude Code did not report that window.
struct UsageData {
    var session: Double?
    var sessionReset: Date?
    var week: Double?
    var weekReset: Date?
    var sonnet: Double?
    var sonnetReset: Date?
    var lastUpdated: Date

    var isStale: Bool { Date().timeIntervalSince(lastUpdated) > 600 }
    var sessionResetLabel: String? { ResetText.label(sessionReset) }
    var weekResetLabel: String? { ResetText.label(weekReset) }
    var sonnetResetLabel: String? { ResetText.label(sonnetReset) }

    /// "10% | 34%": session, then week.
    var menuBarLabel: String {
        [session, week].compactMap { $0.map { "\(Int(($0 * 100).rounded()))%" } }.joined(separator: " | ")
    }
}

/// How every card, tooltip and notification writes a reset: the time, then what is left.
/// "Resets 13:26 · 2h 24m", "Resets Fri 09:12 · 6d 11h". The weekday alone can't tell today from a week ahead.
enum ResetText {
    static func label(_ date: Date?, now: Date = Date()) -> String? { date.map { "Resets " + when($0, now: now) } }

    static func when(_ date: Date, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: date) + " · " + left(date.timeIntervalSince(now))
    }

    private static func left(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return "now" }
        if m < 60 { return "\(m)m" }
        return m < 1440 ? "\(m / 60)h \(m % 60)m" : "\(m / 1440)d \(m % 1440 / 60)h"
    }
}
