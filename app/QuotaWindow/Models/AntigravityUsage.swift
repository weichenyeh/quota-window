import Foundation

/// One Antigravity quota window as reported by `agy -p /usage`.
/// `resetDate == nil` means no window is running (agy reports 1970-01-01).
struct AntigravityWindow {
    var remaining: Double      // 0–1
    var resetDate: Date?

    var used: Double { max(0, min(1, 1 - remaining)) }
    var isActive: Bool { resetDate != nil }

    // Same wording as UsageData.sessionResetLabel / weeklyResetLabel so both cards read alike.
    var sessionResetLabel: String? {
        guard let date = resetDate else { return "Not started" }
        let secs = date.timeIntervalSince(Date())
        guard secs > 60 else { return nil }
        let totalMins = Int(secs / 60)
        let h = totalMins / 60
        let m = totalMins % 60
        if h > 0 { return "Resets in \(h) hr \(m) min" }
        return "Resets in \(m) min"
    }

    var weeklyResetLabel: String? {
        guard let date = resetDate else { return "Not started" }
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return "Resets \(f.string(from: date))"
    }
}

/// A model group in Antigravity (quotas are counted per group).
struct AntigravityGroup: Identifiable {
    var name: String
    var fiveHour: AntigravityWindow?
    var weekly: AntigravityWindow?
    /// agy reports the five-hour limit as `disabled` once the weekly quota is used up.
    var fiveHourDisabled = false
    var weekUsedUp: Bool { fiveHourDisabled || (weekly.map { $0.remaining <= 0 } ?? false) }
    var id: String { name }
}

struct AntigravityUsage {
    var groups: [AntigravityGroup]
    var lastUpdated: Date

    var isStale: Bool { Date().timeIntervalSince(lastUpdated) > 15 * 60 }

    func group(named rawName: String) -> AntigravityGroup? {
        groups.first { $0.name.caseInsensitiveCompare(rawName) == .orderedSame }
    }

    /// Parses the tab-separated output of `agy -p /usage`:
    /// `<group>\t<Five Hour|Weekly> Limit Remaining\t<pct>%\t<ISO-8601 reset>`
    static func parse(_ text: String, now: Date = Date()) -> AntigravityUsage? {
        let iso = ISO8601DateFormatter()
        var order: [String] = []
        var byName: [String: AntigravityGroup] = [:]

        for line in text.split(whereSeparator: \.isNewline) {
            let cols = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            if cols.count >= 3, cols[2].lowercased() == "disabled", cols[1].lowercased().contains("five hour") {
                let name = cols[0]
                if byName[name] == nil {
                    order.append(name)
                    byName[name] = AntigravityGroup(name: name)
                }
                byName[name]?.fiveHourDisabled = true
                continue
            }
            guard cols.count >= 4,
                  let pct = Double(cols[2].replacingOccurrences(of: "%", with: "")) else { continue }
            var reset = iso.date(from: cols[3])
            if let r = reset, r.timeIntervalSince1970 < 86_400 { reset = nil }   // 1970 = no window
            let window = AntigravityWindow(remaining: pct / 100, resetDate: reset)

            let name = cols[0]
            if byName[name] == nil {
                order.append(name)
                byName[name] = AntigravityGroup(name: name)
            }
            let label = cols[1].lowercased()
            if label.contains("five hour") { byName[name]?.fiveHour = window }
            else if label.contains("weekly") { byName[name]?.weekly = window }
        }
        guard !order.isEmpty else { return nil }
        return AntigravityUsage(groups: order.compactMap { byName[$0] }, lastUpdated: now)
    }
}
