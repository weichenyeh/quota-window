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
    var sessionResetLabel: String? { Self.countdown(sessionReset) }
    var weekResetLabel: String? { Self.weekday(weekReset) }
    var sonnetResetLabel: String? { Self.weekday(sonnetReset) }

    /// "10% | 34%": session, then week.
    var menuBarLabel: String {
        [session, week].compactMap { $0.map { "\(Int(($0 * 100).rounded()))%" } }.joined(separator: " | ")
    }

    private static func countdown(_ date: Date?) -> String? {
        guard let secs = date?.timeIntervalSinceNow, secs > 60 else { return nil }
        let h = Int(secs / 60) / 60, m = Int(secs / 60) % 60
        return h > 0 ? "Resets in \(h) hr \(m) min" : "Resets in \(m) min"
    }

    private static func weekday(_ date: Date?) -> String? {
        guard let date else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE HH:mm"
        return "Resets " + f.string(from: date)
    }
}
