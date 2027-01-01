import SwiftUI

struct CodexCard: View {
    @EnvironmentObject var service: AutowakeService
    let expanded: Bool
    let toggle: () -> Void

    private func clock(_ epoch: Double?) -> String {
        guard let epoch else { return "—" }
        return Date(timeIntervalSince1970: epoch).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
    }

    private func evidence(_ u: CodexUsage) -> String {
        switch u.outcome {
        case "failed": return "Prewarm failed"
        case "disabled": return "No request sent"
        case "running": return "Prewarm in progress"
        default: break
        }
        switch u.comparison {
        case "aligned": return "New window matches prewarm time"
        case "unchanged": return "Reset unchanged"
        default: return "Window start unconfirmed"
        }
    }

    private var pool: QuotaPool {
        let u = service.codex
        let aw = service.services["codex"]
        func reset(_ epoch: Double?) -> Date? {
            guard let epoch, epoch > Date().timeIntervalSince1970 else { return nil }
            return Date(timeIntervalSince1970: epoch)
        }
        let session = reset(u?.resetsAt), week = reset(u?.weeklyResetsAt)
        let error = service.codexUnavailable || u?.error != nil ? service.codexProblem :
            (u?.stale == true ? "Out of date · Refresh to check quota" :
                (u != nil && session == nil && week == nil ? "No current limit data" : nil))
        return QuotaPool(
            id: "codex", title: "Codex", leadIcon: "codex", accent: .teal,
            serviceKey: "codex", hasData: error == nil && u != nil, loadingOrError: error,
            sessionUsed: session == nil ? nil : u?.usedPercent.map { $0 / 100 },
            sessionReset: session, sessionResetText: ResetText.label(session),
            sessionDetail: session.map { "Reset: " + PoolFormatting.shortDate($0) },
            weeklyUsed: week == nil ? nil : u?.weeklyUsedPercent.map { $0 / 100 },
            weeklyReset: week, weeklyResetText: ResetText.label(week),
            weeklyDetail: week.map { "Reset: " + PoolFormatting.shortDate($0) }, dailyEnabled: aw?.enabled ?? false,
            // An idle account reports a reset that keeps moving, so an unused window has no start.
            openerText: session.flatMap { s in (u?.usedPercent ?? 0) > 0
                ? (u?.currentMatch == true ? "▲ " : "● ") + PoolFormatting.hhmm(s.addingTimeInterval(-5 * 3600)) : nil },
            autowake: aw)
    }

    var body: some View {
        PoolCard(pool: pool, isExpanded: expanded, onToggleExpand: toggle) {
            if let u = service.codex {
                VStack(alignment: .leading, spacing: 4) {
                    if service.canSchedule && !u.loaded { Text("Schedule not loaded").foregroundStyle(.orange) }
                    Text((service.canSchedule ? evidence(u) + " · " : "") + "Updated " + PoolFormatting.hhmm(u.readAt))
                    if u.before != nil || u.after != nil {
                        Text("Reset " + clock(u.before) + " → " + clock(u.after)).monospacedDigit()
                    }
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}
