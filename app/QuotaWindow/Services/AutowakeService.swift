import Foundation
import Combine

struct PoolFlags {
    var daily: Bool
    var weekly: Bool
    var pendingAt: Date?
    var pendingKind: String?
    var lastDetectionAt: Date?
    var lastDetectionKind: String?
    var lastFireTime: Date?
    var lastFireOK: Bool?
    var lastFireDetail: String?
}

/// One service's prewarm schedule and last run, as reported by `prewarm status --json`
/// on the Mac that sends the requests.
struct AutowakeStatus {
    var enabled: Bool
    var weekday: String?         // "HH:mm", Mon–Fri
    var weekend: String?         // "HH:mm", Sat–Sun
    var lastTime: Date?
    var lastOutcome: String?     // "ok", "disabled", "used_up", "failed"…
    var lastDetail: String?
    /// Sign-in on that Mac, checked inside its login session (never over SSH):
    /// ok / needs_sign_in / no_session (check hasn't run: nobody logged in) / error / unknown
    var authState: String = "unknown"
    /// End of its Claude Code login: it ends somewhere between these two days
    /// (from `claude auth status --text`). Using Claude does not extend it.
    var signInEarly: Date?
    var signInLate: Date?
    /// Set by the server from 3 days before `signInEarly`, the same rule that turns Kuma red.
    var signInWarning: String?
    var models: [String: String] = [:]     // group → model used by the newest run
    var groups: [String: PoolFlags] = [:]  // "Gemini" / "Claude"
    var watchLastPoll: Date?
    var watchLastOkPoll: Date?
    var watchLastError: String?
    var watchLoaded: Bool = true
    var catalogCount: Int?
    var catalogChangedAt: Date?
    var catalogCheckedAt: Date?
    var catalogAdded: [String] = []
    var catalogRemoved: [String] = []

    var lastOK: Bool { lastOutcome == "ok" }

    /// A plain sentence when sign-in needs attention, nil when fine.
    var authProblem: String? {
        // On the Mac in use a check that is late only means it was asleep.
        if AutowakeService.shared.isLocal {
            return authState == "needs_sign_in" ? "Signed out, so prewarm can't send. Sign in again in Terminal" : nil
        }
        switch authState {
        case "needs_sign_in": return "Signed out on the always-on Mac — screen-share in and sign in again"
        case "no_session":    return "Nobody is logged in on the always-on Mac — prewarm can't run until someone logs in"
        case "error":         return "Couldn't check sign-in on the always-on Mac"
        default:              return nil
        }
    }

    /// Whether a window that started at `start` was opened by this prewarm run.
    /// True when a prewarm request (the daily prewarm, or an On-reset send for `group`)
    /// landed within 15 minutes of when this window began.
    func opened(windowStart start: Date, group: String? = nil) -> Bool {
        let near: (Date?) -> Bool = { t in t.map { abs($0.timeIntervalSince(start)) < 15 * 60 } ?? false }
        if lastOK && near(lastTime) { return true }
        if let g = group.flatMap({ groups[$0] }), g.lastFireOK == true, near(g.lastFireTime) { return true }
        return false
    }

    /// Next scheduled run after `now`, or nil when off.
    func nextRun(after now: Date = Date()) -> Date? {
        nextRun(enabled: enabled, after: now)
    }

    func nextRun(enabled isOn: Bool, after now: Date = Date()) -> Date? {
        guard isOn else { return nil }
        let cal = Calendar.current
        var best: Date?
        // Calendar weekday: 1 = Sunday … 7 = Saturday
        for day in 1...7 {
            guard let t = (day == 1 || day == 7) ? weekend : weekday else { continue }
            let p = t.split(separator: ":").compactMap { Int($0) }
            guard p.count == 2,
                  let d = cal.nextDate(after: now, matching: DateComponents(hour: p[0], minute: p[1], weekday: day),
                                       matchingPolicy: .nextTime) else { continue }
            if best == nil || d < best! { best = d }
        }
        return best
    }

    /// Today's scheduled slot (Mon–Fri = weekday, Sat–Sun = weekend).
    func todaySlot(on date: Date = Date()) -> Date? {
        let cal = Calendar.current
        let wd = cal.component(.weekday, from: date)
        let t = (wd == 1 || wd == 7) ? weekend : weekday
        guard let t else { return nil }
        let p = t.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        return cal.date(bySettingHour: p[0], minute: p[1], second: 0, of: date)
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
        case "used_up": result = "skipped (quota used up)"
        default: result = lastDetail ?? (lastOutcome ?? "?")
        }
        return "Last \(f.string(from: t)) \(result)"
    }
}

/// Reads Codex quota and talks to the `prewarm` command: on this Mac, or over SSH when another
/// always-on Mac does the scheduling. Status is read every 15 minutes and after every change.
/// The app itself never schedules or sends anything.
final class AutowakeService: ObservableObject {

    static let shared = AutowakeService()

    @Published var services: [String: AutowakeStatus] = [:]
    @Published var gatheredAt: Date?
    @Published var busy: Set<String> = []          // services with a command in flight
    @Published var lastError: String?

    /// Which Mac runs prewarm: "local", or the SSH host set by `QW_SERVER=… ./install.sh app`.
    var host: String { Demo.on ? "local" : UserDefaults.standard.string(forKey: "serverHost") ?? "local" }
    var isLocal: Bool { host == "local" }
    /// False on a Mac that only looks at quota; the cards then leave out every schedule control.
    var canSchedule: Bool {
        if Demo.on { return Demo.schedule }
        return !isLocal || FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.quotawindow/prewarm.py")
    }
    var codexProblem: String {
        isLocal ? "Run “codex login” in Terminal, then refresh" : "\(host) unavailable · Refresh to retry"
    }
    private let prewarm = "~/.local/bin/prewarm"
    private let queue = DispatchQueue(label: "AutowakeService")
    private var loading = false
    private let quotaQueue = DispatchQueue(label: "CodexUsage")
    private var queryingCodex = false
    @Published var codex: CodexUsage?
    @Published var codexUnavailable = false

    func refreshCodex(maxAge: TimeInterval = 60) {
        guard !Demo.on, !queryingCodex, CardLayout.shared.isVisible("codex") else { return }
        if let usage = codex, Date().timeIntervalSince(usage.readAt) < maxAge { return }
        queryingCodex = true
        quotaQueue.async { [weak self] in
            guard let self else { return }
            let (text, code) = self.readCodexCard()
            let parsed = code == 0 ? CodexUsage.decode(text) : nil
            DispatchQueue.main.async {
                self.queryingCodex = false
                self.codexUnavailable = parsed == nil
                self.codex = parsed
            }
        }
    }

    func refresh(maxAge: TimeInterval = 15 * 60) {
        refreshCodex(maxAge: min(maxAge, 60))
        let age = gatheredAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard canSchedule, !Demo.on, age > maxAge, !loading else { return }
        loading = true
        queue.async { [weak self] in
            guard let self else { return }
            let (out, _) = self.shell("\(self.prewarm) status --json", timeout: 60)
            DispatchQueue.main.async {
                self.loading = false
                if let parsed = Self.parse(out) {
                    self.services = parsed
                    self.gatheredAt = Date()
                }
            }
        }
    }

    /// on / off / set / now, then re-read status.
    func perform(_ service: String, _ args: [String]) {
        guard !Demo.on else { return }
        busy.insert(service)
        lastError = nil
        let cmd = ([prewarm] + args.prefix(1) + [service] + args.dropFirst()).joined(separator: " ")
        queue.async { [weak self] in
            guard let self else { return }
            let (_, code) = self.shell(cmd, timeout: 380)
            let (out, _) = self.shell("\(self.prewarm) status --json", timeout: 60)
            DispatchQueue.main.async {
                self.busy.remove(service)
                if code != 0 { self.lastError = "\(args.first ?? "") \(service) failed (exit \(code))" }
                if let parsed = Self.parse(out) {
                    self.services = parsed
                    self.gatheredAt = Date()
                    if service == "codex" {
                        self.refreshCodex(maxAge: 0)
                        if let status = parsed[service] {
                            let saved = args.first == "set" && args.count >= 3
                            if (saved && (status.weekday != args[1] || status.weekend != args[2] || !status.enabled))
                                || (args.first == "on" && !status.enabled) || (args.first == "off" && status.enabled) {
                                self.lastError = "codex · Settings not confirmed. Refresh and retry."
                            }
                        } else { self.lastError = "codex · Schedule unavailable" }
                    }
                } else { self.lastError = service + " · Cannot confirm settings. Refresh and retry." }
            }
        }
    }

    func readCodexCard() -> (String, Int32) {
        let installed = ".codex-autowake/bin/codex_autowake.py"
        guard isLocal else { return shell("/usr/bin/python3 ~/\(installed) card", timeout: 52) }
        guard let codex = Tools.find("codex"), let bundled = Bundle.main.path(forResource: "codex_autowake", ofType: "py") else { return ("", -1) }
        let own = NSHomeDirectory() + "/" + installed
        let script = FileManager.default.fileExists(atPath: own) ? own : bundled
        let out = Tools.run("/usr/bin/python3", ["-I", "-B", script, "card"], in: Tools.workDir, env: ["QW_CODEX": codex], timeout: 52)
        return (out.text, out.status)
    }

    /// Runs a `prewarm` command where prewarm lives.
    private func shell(_ command: String, timeout: TimeInterval) -> (String, Int32) {
        if isLocal {
            let out = Tools.run("/bin/sh", ["-c", command], timeout: timeout)
            return (out.text, out.status)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        proc.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", host, command]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do { try proc.run() } catch { return ("", -1) }
        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if proc.isRunning { proc.terminate(); return ("", -2) }
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (text, proc.terminationStatus)
    }

    static func parse(_ text: String) -> [String: AutowakeStatus]? {
        guard let line = text.split(separator: "\n").last,
              let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        let iso = ISO8601DateFormatter()
        let plain = DateFormatter(); plain.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        func date(_ v: Any?) -> Date? {
            guard let s = v as? String else { return nil }
            return iso.date(from: s) ?? plain.date(from: s)
        }
        var result: [String: AutowakeStatus] = [:]
        for (name, raw) in json {
            guard let s = raw as? [String: Any] else { continue }
            let last = s["last"] as? [String: Any]
            var status = AutowakeStatus(enabled: (s["enabled"] as? Bool) ?? false,
                                        weekday: s["weekday"] as? String, weekend: s["weekend"] as? String,
                                        lastTime: date(last?["time"]),
                                        lastOutcome: last?["outcome"] as? String,
                                        lastDetail: last?["detail"] as? String)
            let auth = s["auth"] as? [String: Any]
            status.authState = (auth?["state"] as? String) ?? "unknown"
            let ends = auth?["sign_in_ends"] as? [String: Any]
            let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"
            status.signInEarly = (ends?["early"] as? String).flatMap(day.date(from:))
            status.signInLate = (ends?["late"] as? String).flatMap(day.date(from:))
            status.signInWarning = auth?["warning"] as? String
            status.models = (s["models"] as? [String: String]) ?? [:]
            if let rawGroups = s["groups"] as? [String: Any] {
                var parsedGroups: [String: PoolFlags] = [:]
                for (gname, gval) in rawGroups {
                    guard let gd = gval as? [String: Any] else { continue }
                    let pend = gd["pending"] as? [String: Any]
                    let det = gd["last_detection"] as? [String: Any]
                    let fire = gd["last_fire"] as? [String: Any]
                    parsedGroups[gname] = PoolFlags(
                        daily: (gd["daily"] as? Bool) ?? false,
                        weekly: (gd["weekly"] as? Bool) ?? false,
                        pendingAt: date(pend?["next_allowed_at"]),
                        pendingKind: pend?["kind"] as? String,
                        lastDetectionAt: date(det?["time"]),
                        lastDetectionKind: det?["kind"] as? String,
                        lastFireTime: date(fire?["time"]),
                        lastFireOK: fire?["ok"] as? Bool,
                        lastFireDetail: fire?["detail"] as? String
                    )
                }
                status.groups = parsedGroups
            }
            if let w = s["watch"] as? [String: Any] {
                status.watchLastPoll = date(w["last_poll"])
                status.watchLastOkPoll = date(w["last_ok_poll"])
                status.watchLastError = w["last_error"] as? String
                status.watchLoaded = (w["agent_loaded"] as? Bool) ?? true
            }
            if let cat = s["catalog"] as? [String: Any] {
                status.catalogCount = cat["count"] as? Int
                status.catalogChangedAt = date(cat["changed_at"])
                status.catalogCheckedAt = date(cat["checked_at"])
                status.catalogAdded = (cat["added"] as? [String]) ?? []
                status.catalogRemoved = (cat["removed"] as? [String]) ?? []
            }
            result[name] = status
        }
        return result.isEmpty ? nil : result
    }
}
