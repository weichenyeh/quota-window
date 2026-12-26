import SwiftUI

enum CodexPosition: String, CaseIterable {
    case first, afterClaude, last, hidden
    var label: String {
        switch self {
        case .first: return "First"
        case .afterClaude: return "After Claude"
        case .last: return "Last"
        case .hidden: return "Hide Codex"
        }
    }
}

struct CodexCard: View {
    @EnvironmentObject var service: AutowakeService
    let expanded: Bool
    let toggle: () -> Void

    private func clock(_ epoch: Double?) -> String {
        guard let epoch else { return "—" }
        return Date(timeIntervalSince1970: epoch).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
    }

    @ViewBuilder private func row(_ title: String, _ used: Double?, _ epoch: Double?, _ note: String?) -> some View {
        if let used, let epoch, Date(timeIntervalSince1970: epoch) > Date() {
            let reset = Date(timeIntervalSince1970: epoch)
            PoolBarRow(title: title, resetText: "Resets " + PoolFormatting.timeOrWeekday(reset),
                       progress: used / 100, detail: reset.formatted(), rightNote: note)
        } else {
            Text(title + " · No current limit data").font(.system(size: 11)).foregroundStyle(.secondary)
        }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal.fill").foregroundStyle(.teal)
                        Text("Codex").font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain).help("Show prewarm and reset comparison")
                Spacer()
                if let u = service.codex {
                    Label(!u.loaded ? "Not loaded" : (u.enabled ? u.dailyTime ?? "Daily" : "Off"), systemImage: "clock")
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Color.teal)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.teal.opacity(0.12), in: Capsule())
                        .help("Daily prewarm on Mac mini")
                }
            }
            if let u = service.codex {
                if u.stale {
                    Text("Out of date · Refresh to check quota").foregroundStyle(.orange)
                } else {
                    let mark = u.currentMatch ? "▲ " + clock((u.after ?? 0) - 18000) : nil
                    row("Session", u.usedPercent, u.resetsAt, mark)
                    row("Week", u.weeklyUsedPercent, u.weeklyResetsAt, nil)
                }
                if expanded {
                    Divider()
                    Text("Mac mini · Updated " + PoolFormatting.hhmm(u.readAt))
                    if let time = u.lastTime {
                        Text(time.formatted(date: .abbreviated, time: .shortened) + " · " + evidence(u))
                        if u.before != nil || u.after != nil {
                            Text("Reset " + clock(u.before) + " → " + clock(u.after)).monospacedDigit()
                        }
                    } else { Text("No daily prewarm recorded") }
                    if u.enabled { Text("Hiding this card keeps daily prewarm on.").foregroundStyle(.secondary) }
                }
            } else {
                Text(service.codexUnavailable ? "Mac mini unavailable · Refresh to retry" : "Loading…")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11))
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.teal.opacity(expanded ? 0.28 : 0.10)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
