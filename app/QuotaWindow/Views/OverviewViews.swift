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
        if let a = summary.autowake, let problem = a.authProblem {
            Label(a.authState == "no_session" ? "Mac mini not logged in" : "Sign-in needed", systemImage: "person.crop.circle.badge.exclamationmark")
                .foregroundStyle(.red)
                .help(problem)
        } else if let a = summary.autowake {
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

/// Prewarm block inside a service's card: switch, weekday/weekend times, apply,
/// use the suggested times, prewarm now. Every action runs `prewarm` on the Mac mini.
struct PrewarmControl: View {
    @EnvironmentObject var autowake: AutowakeService
    let service: String
    let suggestion: [String: String]?
    @State private var draftWeekday: String?
    @State private var draftWeekend: String?

    private var status: AutowakeStatus? { autowake.services[service] }
    private var busy: Bool { autowake.busy.contains(service) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Prewarm").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().scaleEffect(0.5).frame(width: 14, height: 14) }
                if let s = status {
                    PillSwitch(on: s.enabled) { autowake.perform(service, [s.enabled ? "off" : "on"]) }
                        .disabled(busy)
                }
            }
            if let s = status {
                timeRow("Weekdays", value: draftWeekday ?? s.weekday) { draftWeekday = shift(draftWeekday ?? s.weekday, by: $0) }
                timeRow("Weekends", value: draftWeekend ?? s.weekend) { draftWeekend = shift(draftWeekend ?? s.weekend, by: $0) }

                let wd = draftWeekday ?? s.weekday, we = draftWeekend ?? s.weekend
                if (draftWeekday != nil && draftWeekday != s.weekday) || (draftWeekend != nil && draftWeekend != s.weekend) {
                    HStack(spacing: 8) {
                        Spacer()
                        smallButton("Cancel") { draftWeekday = nil; draftWeekend = nil }
                        smallButton("Apply", prominent: true) {
                            autowake.perform(service, ["set", wd ?? "06:00", we ?? "06:00"])
                            draftWeekday = nil; draftWeekend = nil
                        }
                    }
                } else if let sw = suggestion?["weekday"], let se = suggestion?["weekend"],
                          sw != s.weekday || se != s.weekend {
                    HStack {
                        Spacer()
                        smallButton("Use suggested \(sw) / \(se)") { draftWeekday = sw; draftWeekend = se }
                            .help("From Patterns · 7 days: four hours before your usual first use")
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.enabled ? s.nextLabel : "Off — runs on schedule but sends nothing")
                            .font(.system(size: 11))
                        if let last = s.lastLabel {
                            Text(last).font(.system(size: 11)).foregroundStyle(s.lastOK || s.lastOutcome == "disabled" ? Color.secondary : Color.orange)
                        }
                    }
                    Spacer()
                    smallButton("Prewarm now") { autowake.perform(service, ["now"]) }
                        .disabled(busy)
                        .help("Send one request now, even when switched off")
                }
                if let problem = s.authProblem {
                    Label(problem, systemImage: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 11)).foregroundStyle(.red)
                }
                if let err = autowake.lastError, err.contains(service) {
                    Text(err).font(.system(size: 10)).foregroundStyle(.orange)
                }
            } else {
                Text("No status from Mac mini yet").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timeRow(_ label: String, value: String?, step: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 66, alignment: .leading)
            stepButton("minus") { step(-30) }
            Text(value ?? "--:--").font(.system(size: 12, weight: .medium, design: .monospaced)).frame(width: 44)
            stepButton("plus") { step(30) }
            Spacer()
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain).disabled(busy)
    }

    private func smallButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(prominent ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.08)))
                .foregroundStyle(prominent ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    /// Moves "HH:mm" by `minutes`, wrapping around midnight.
    private func shift(_ value: String?, by minutes: Int) -> String {
        let p = (value ?? "06:00").split(separator: ":").compactMap { Int($0) }
        let total = ((p.first ?? 6) * 60 + (p.last ?? 0) + minutes + 1440) % 1440
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// A switch drawn in SwiftUI (renders in snapshots, unlike NSSwitch).
struct PillSwitch: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? Color.green : Color.primary.opacity(0.18)).frame(width: 30, height: 17)
                Circle().fill(.white).frame(width: 13, height: 13).padding(2)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
            }
        }
        .buttonStyle(.plain)
        .help(on ? "Prewarm on — click to switch off" : "Prewarm off — click to switch on")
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
