import Foundation

/// `--demo` fills every card with sample numbers: no tool is run, nothing is read, sent or saved.
/// `--demo-schedule` also shows the prewarm controls; `--demo-signed-out` shows what a card says when it can't read a quota. The screenshots in the README are made this way.
enum Demo {
    static let schedule = CommandLine.arguments.contains("--demo-schedule")
    static let signedOut = CommandLine.arguments.contains("--demo-signed-out")
    static let on = schedule || signedOut || CommandLine.arguments.contains("--demo")

    static func fill() {
        if signedOut {
            ClaudeService.shared.errorMessage = ClaudeService.signInHint
            AutowakeService.shared.codexUnavailable = true
            CardLayout.shared.missing = ["ag-gemini", "ag-claude"]
            return
        }
        let now = Date()
        func after(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        ClaudeService.shared.usageData = UsageData(session: 0.36, sessionReset: after(1.7), week: 0.22, weekReset: after(76),
                                                   lastUpdated: now)
        AntigravityService.shared.usage = AntigravityUsage(groups: [
            AntigravityGroup(name: "Gemini Models", fiveHour: .init(remaining: 0.71, resetDate: after(3.2)),
                             weekly: .init(remaining: 0.90, resetDate: after(100))),
            AntigravityGroup(name: "Claude and GPT models", fiveHour: .init(remaining: 1, resetDate: nil),
                             weekly: .init(remaining: 0.45, resetDate: after(52))),
        ], lastUpdated: now)
        let autowake = AutowakeService.shared
        let iso = ISO8601DateFormatter()
        let codex: [String: Any] = ["enabled": schedule, "loaded": schedule, "read_at": iso.string(from: now),
                                    "used_percent": 58, "resets_at": Int(after(2.4).timeIntervalSince1970),
                                    "weekly_used_percent": 31, "weekly_resets_at": Int(after(60).timeIntervalSince1970)]
        autowake.codex = (try? JSONSerialization.data(withJSONObject: codex)).flatMap { CodexUsage.decode(String(decoding: $0, as: UTF8.self)) }
        if schedule {
            func status(_ on: Bool, _ weekday: String, _ weekend: String) -> AutowakeStatus {
                AutowakeStatus(enabled: on, weekday: weekday, weekend: weekend)
            }
            var agy = status(true, "15:00", "07:00")
            agy.groups = ["Gemini": PoolFlags(daily: false, weekly: true), "Claude": PoolFlags(daily: true, weekly: true)]
            autowake.services = ["claude": status(true, "16:00", "09:00"), "codex": status(false, "15:30", "15:30"), "antigravity": agy]
        }
        HabitsService.shared.providers = Dictionary(uniqueKeysWithValues: ["claude", "antigravity"].map {
            ($0, ProviderHabits(firstUse: [:], suggest: [:], contextMedian: 86_000, over300k: 0.04, cacheHit: 0.96, cold: 0, coldEvents: []))
        })
    }
}
