import Foundation

/// Shares the current Claude and Codex numbers with local tools (the AI assistant home page):
/// percent left and reset times only, no account data. ~/.cache/quotawindow/usage.json
enum UsageExport {
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/quotawindow/usage.json")

    static func entry(fiveUsed: Double?, fiveReset: Date?, weekUsed: Double?, weekReset: Date?, at: Date) -> [String: Any] {
        var e: [String: Any] = ["at": Int(at.timeIntervalSince1970)]
        if let fiveUsed { e["five"] = Int(((1 - min(1, max(0, fiveUsed))) * 100).rounded()) }
        if let weekUsed { e["week"] = Int(((1 - min(1, max(0, weekUsed))) * 100).rounded()) }
        if let fiveReset { e["five_reset"] = Int(fiveReset.timeIntervalSince1970) }
        if let weekReset { e["week_reset"] = Int(weekReset.timeIntervalSince1970) }
        return e
    }

    static func write(claude: UsageData?, codex: CodexUsage?) {
        var out: [String: Any] = [:]
        if let c = claude {
            out["claude"] = entry(fiveUsed: c.sessionPercentage, fiveReset: c.resetDate, weekUsed: c.weeklyPercentage,
                                  weekReset: c.weeklyResetDate, at: c.lastUpdated)
        }
        if let c = codex {
            let day = { (t: Double?) in t.map { Date(timeIntervalSince1970: $0) } }
            out["codex"] = entry(fiveUsed: c.usedPercent.map { $0 / 100 }, fiveReset: day(c.resetsAt), weekUsed: c.weeklyUsedPercent.map { $0 / 100 },
                                 weekReset: day(c.weeklyResetsAt), at: c.readAt)
        }
        guard !out.isEmpty, let data = try? JSONSerialization.data(withJSONObject: out, options: .sortedKeys) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
