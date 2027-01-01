import Foundation

/// Reads the text printed by `claude -p "/usage"`:
///     Current session: 10% used · resets Jan 1 at 12pm (Asia/Taipei)
///     Current week (all models): 34% used · resets Jan 5 at 12am (Asia/Taipei)
/// A window that has not started has no reset time. Signed out, neither line is printed.
enum ClaudeUsageText {
    static func parse(_ text: String, now: Date = Date()) -> UsageData? {
        var session: (Double, Date?)?, week: (Double, Date?)?, sonnet: (Double, Date?)?
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard line.hasPrefix("Current "), let colon = line.firstIndex(of: ":"),
                  let used = percent(line[line.index(after: colon)...]) else { continue }
            let value = (used, reset(line, now: now))
            let name = line[..<colon].lowercased()
            if name == "current session" { session = value }
            else if name.contains("sonnet") { sonnet = value }
            else if name == "current week" || name.contains("all models") { week = value }
        }
        guard session != nil || week != nil else { return nil }
        return UsageData(session: session?.0, sessionReset: session?.1, week: week?.0, weekReset: week?.1,
                         sonnet: sonnet?.0, sonnetReset: sonnet?.1, lastUpdated: now)
    }

    private static func percent(_ s: Substring) -> Double? {
        guard let end = s.range(of: "% used") else { return nil }
        return Double(s[..<end.lowerBound].trimmingCharacters(in: .whitespaces)).map { min(1, max(0, $0 / 100)) }
    }

    /// "Jan 5 at 12am", "Jan 1 at 12:30pm" or just "3pm", followed by the time zone in brackets. No year is given.
    private static func reset(_ line: String, now: Date) -> Date? {
        guard let r = line.range(of: "resets ") else { return nil }
        var when = String(line[r.upperBound...])
        var zone = TimeZone.current
        if let open = when.lastIndex(of: "("), let close = when.lastIndex(of: ")"), open < close {
            zone = TimeZone(identifier: String(when[when.index(after: open)..<close])) ?? zone
            when = String(when[..<open])
        }
        when = when.trimmingCharacters(in: .whitespaces)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone
        let parts = when.components(separatedBy: " at ")
        let clock = (parts.last ?? "").uppercased()
        guard let time = ["h:mma", "ha"].lazy.compactMap({ (p: String) -> Date? in f.dateFormat = p; return f.date(from: clock) }).first else { return nil }
        let hm = cal.dateComponents([.hour, .minute], from: time)
        if parts.count == 2 {
            f.dateFormat = "MMM d yyyy"
            let year = cal.component(.year, from: now)
            // Around New Year the reset can be in the next year.
            return [year, year + 1].lazy.compactMap { y -> Date? in
                f.date(from: "\(parts[0]) \(y)").flatMap { cal.date(bySettingHour: hm.hour!, minute: hm.minute!, second: 0, of: $0) }
            }.first { $0 > now.addingTimeInterval(-86_400) }
        }
        return cal.nextDate(after: now, matching: hm, matchingPolicy: .nextTime)
    }
}
