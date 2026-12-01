import SwiftUI

/// Panel layouts to compare; switch from the right-click menu.
enum PanelLayout: String, CaseIterable {
    case tabs     = "tabs"      // A: Overview + one tab per service (Prewarm-style)
    case expand   = "expand"    // B: overview rows that expand in place
    case cards    = "cards"     // the original full cards

    var title: String {
        switch self {
        case .tabs:   return "A · Overview + tabs"
        case .expand: return "B · Expandable rows"
        case .cards:  return "C · Full cards"
        }
    }

    static var current: PanelLayout {
        PanelLayout(rawValue: UserDefaults.standard.string(forKey: "panelLayout") ?? "") ?? .tabs
    }
}

/// What a compact row needs, the same shape for every service.
struct ProviderSummary: Identifiable {
    var id: String            // "claude", "antigravity"
    var name: String
    var session: Double?      // 0–1 used, five-hour window
    var weekly: Double?       // 0–1 used
    var resetText: String?    // session reset wording
    var note: String?         // e.g. which Antigravity group the numbers come from
    var autowake: AutowakeStatus?
}

struct CompactRow: View {
    let summary: ProviderSummary
    var expanded: Bool? = nil     // nil = not expandable

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                if let img = ProviderIcon.brand(summary.id) {
                    Image(nsImage: img).resizable().interpolation(.high).frame(width: 15, height: 15)
                }
                Text(summary.name).font(.system(size: 13, weight: .semibold))
                if let note = summary.note {
                    Text(note).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Spacer()
                if let expanded {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
            }
            miniBar(label: "Session", value: summary.session)
            miniBar(label: "Weekly", value: summary.weekly)
            HStack(spacing: 4) {
                Text(summary.resetText ?? " ")
                Spacer()
                autowakeBadge
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    private func miniBar(label: String, value: Double?) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    if let v = value {
                        Capsule().fill(barColor(v)).frame(width: max(4, geo.size.width * v))
                    }
                }
            }
            .frame(height: 5)
            Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }

    @ViewBuilder private var autowakeBadge: some View {
        if let a = summary.autowake {
            HStack(spacing: 3) {
                Image(systemName: a.enabled ? "alarm" : "alarm.waves.left.and.right")
                    .symbolRenderingMode(.hierarchical)
                Text(a.enabled ? a.nextLabel : "Prewarm off")
                if a.enabled, a.lastTime != nil {
                    Image(systemName: a.lastOK ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(a.lastOK ? .green : .orange)
                }
            }
            .help([a.nextLabel, a.lastLabel].compactMap { $0 }.joined(separator: "\n"))
        }
    }

    private func barColor(_ p: Double) -> Color {
        p >= 0.8 ? .red : (p >= 0.5 ? .orange : .green)
    }
}

/// Autowake block shown inside a service's full card.
struct AutowakeDetail: View {
    let status: AutowakeStatus?
    var caveat: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Prewarm").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if let s = status {
                Text(s.enabled ? "\(s.nextLabel) · daily \(s.times.joined(separator: ", "))" : "Off · schedule \(s.times.joined(separator: ", ")) kept")
                    .font(.system(size: 12))
                if let last = s.lastLabel {
                    Text(last).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let caveat {
                    Text(caveat).font(.system(size: 11)).foregroundStyle(.orange)
                }
            } else {
                Text("No status from Mac mini yet").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Patterns · 7 days" inside one provider's card: what the last week says and what to do about it.
struct PatternsBlock: View {
    let habits: ProviderHabits?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Patterns · 7 days").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if let h = habits {
                row("First use", "weekdays \(h.firstUse["weekday"] ?? "–") · weekends \(h.firstUse["weekend"] ?? "–")")
                row("Prewarm at", "weekdays \(h.suggest["weekday"] ?? "–") · weekends \(h.suggest["weekend"] ?? "–")",
                    help: "Four hours before your usual first use, so the first window resets about an hour into your session and you get a fresh one for the rest.")
                row("Context", "median \(h.contextMedian / 1000)k · \(Int((h.over300k * 100).rounded()))% of turns over 300k",
                    warn: h.over300k > 0.3,
                    help: "Prompt size per turn. Every turn re-sends the whole context, so this is what drains the quota; /compact or a new session shrinks it.")
                row("Cache", "\(Int((h.cacheHit * 100).rounded()))% read from cache · \(h.cold == 0 ? "no cold restarts" : "\(h.cold) cold restart\(h.cold == 1 ? "" : "s")")",
                    help: "A cold restart is a turn after idling past the cache lifetime: the whole context is sent again at full price.")
                ForEach(h.coldEvents, id: \.self) { e in
                    Text("\(e.at) · \(e.session) · idle \(e.idleMinutes) min · re-read \(e.tokens / 1000)k tokens")
                        .font(.system(size: 10.5)).foregroundStyle(.orange).padding(.leading, 72)
                }
            } else {
                Text("Not enough history yet").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String, warn: Bool = false, help: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 66, alignment: .leading)
            Text(value).font(.system(size: 11)).foregroundStyle(warn ? Color.orange : Color.secondary)
        }
        .help(help ?? "")
    }
}
