import Foundation
import Combine

/// One service's Autowake schedule and last run, as reported by the Mac mini.
struct AutowakeStatus {
    var enabled: Bool
    var times: [String]          // "HH:mm", daily
    var lastTime: Date?
    var lastOutcome: String?     // "ok", "disabled", "error"…
    var lastDetail: String?
    var models: [String: String] = [:]     // group → model used by the last run
    var catalogCount: Int?
    var catalogChangedAt: Date?
    var catalogCheckedAt: Date?
    var catalogAdded: [String] = []
    var catalogRemoved: [String] = []

    var lastOK: Bool { lastOutcome == "ok" }

    /// Whether a window that started at `start` was opened by this prewarm run.
    func opened(windowStart start: Date) -> Bool {
        guard let t = lastTime else { return false }
        return abs(t.timeIntervalSince(start)) < 15 * 60
    }

    /// Next daily trigger after `now`, or nil when off.
    func nextRun(after now: Date = Date()) -> Date? {
        guard enabled else { return nil }
        let cal = Calendar.current
        return times.compactMap { t -> Date? in
            let p = t.split(separator: ":").compactMap { Int($0) }
            guard p.count == 2 else { return nil }
            return cal.nextDate(after: now, matching: DateComponents(hour: p[0], minute: p[1]),
                                matchingPolicy: .nextTime)
        }.min()
    }

    /// "Next 06:00 tomorrow" / "Off".
    var nextLabel: String {
        guard let next = nextRun() else { return "Off" }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let day = Calendar.current.isDateInToday(next) ? "today" : "tomorrow"
        return "Next \(f.string(from: next)) \(day)"
    }

    /// "Last today 06:00 OK".
    var lastLabel: String? {
        guard let t = lastTime else { return nil }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(t) ? "'today' HH:mm" : "M/d HH:mm"
        let result: String
        switch lastOutcome {
        case "ok": result = "OK"
        case "disabled": result = "skipped (off)"
        default: result = lastDetail ?? (lastOutcome ?? "?")
        }
        return "Last \(f.string(from: t)) \(result)"
    }
}

/// Reads Autowake status that `facts.py gather` fetched from the Mac mini over SSH
/// (`~/.cache/mind-facts/autowake.json`), and refreshes it every 15 minutes.
/// The Mac mini stays the only place that schedules or triggers anything.
final class AutowakeService: ObservableObject {

    static let shared = AutowakeService()

    @Published var services: [String: AutowakeStatus] = [:]
    @Published var gatheredAt: Date?

    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private var cacheFile: String { "\(home)/.cache/mind-facts/autowake.json" }
    private var factsScript: String { "\(home)/Developer/Mind/99 Tools/Scripts/facts.py" }
    private let queue = DispatchQueue(label: "AutowakeService")
    private var running = false

    /// Re-gathers from the Mac mini when the snapshot is older than `maxAge`, then reloads.
    func refresh(maxAge: TimeInterval = 15 * 60) {
        load()
        let age = gatheredAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > maxAge, !running, FileManager.default.fileExists(atPath: factsScript) else { return }
        running = true
        queue.async { [weak self] in
            guard let self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [self.factsScript, "gather"]
            proc.standardOutput = Pipe(); proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            DispatchQueue.main.async {
                self.running = false
                self.load()
            }
        }
    }

    func load() {
        guard let data = FileManager.default.contents(atPath: cacheFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let iso = ISO8601DateFormatter()
        let plain = DateFormatter(); plain.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        func date(_ v: Any?) -> Date? {
            guard let s = v as? String else { return nil }
            return iso.date(from: s) ?? plain.date(from: s)
        }

        gatheredAt = date(json["gathered_at"])
        var result: [String: AutowakeStatus] = [:]
        for (name, raw) in (json["services"] as? [String: Any]) ?? [:] {
            guard let s = raw as? [String: Any] else { continue }
            let times = (s["daily_times"] as? [String]) ?? [(s["daily_time"] as? String)].compactMap { $0 }
            let enabled = (s["enabled"] as? Bool) ?? ((s["loaded"] as? Bool) ?? false)
            let last = (s["last_run"] as? [String: Any]) ?? (s["last_daily"] as? [String: Any])
            var status = AutowakeStatus(enabled: enabled, times: times,
                                        lastTime: date(last?["time"]),
                                        lastOutcome: last?["outcome"] as? String,
                                        lastDetail: last?["detail"] as? String)
            // Models come from whichever run is newer: the daily one or a manual test run.
            let once = s["last_once"] as? [String: Any]
            let newest = [last, once].compactMap { $0 }.max { (date($0["time"]) ?? .distantPast) < (date($1["time"]) ?? .distantPast) }
            status.models = (newest?["models"] as? [String: String]) ?? [:]
            if let cat = s["catalog"] as? [String: Any] {
                status.catalogCount = cat["count"] as? Int
                status.catalogChangedAt = date(cat["changed_at"])
                status.catalogCheckedAt = date(cat["checked_at"])
                status.catalogAdded = (cat["added"] as? [String]) ?? []
                status.catalogRemoved = (cat["removed"] as? [String]) ?? []
            }
            result[name] = status
        }
        services = result
    }
}
