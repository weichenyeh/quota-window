import SwiftUI

struct QuotaPool: Identifiable {
    var id: String                   // "claude", "ag-gemini", "ag-claude"
    var title: String
    var leadIcon: String             // "claude" or "antigravity"
    var accent: Color
    var serviceKey: String           // "claude" or "antigravity"
    var groupKey: String?            // nil, "Gemini", or "Claude"

    var hasData: Bool
    var loadingOrError: String?

    var sessionUsed: Double?
    var sessionReset: Date?
    var sessionResetText: String?
    var sessionDetail: String?

    var weeklyUsed: Double?
    var weeklyReset: Date?
    var weeklyResetText: String?
    var weeklyDetail: String?

    var dailyEnabled: Bool
    var weeklyEnabled: Bool?         // nil hides the On-reset switch (Claude subscription)
    var pendingAt: Date?
    var pendingKind: String?
    var lastDetectionAt: Date?
    var openerText: String?
    var runOutETA: Date?
    var weekUsedUp: Bool = false
    var stillAvailable: [PoolRoom] = []  // other pools with room left, shown when this week is used up
    var autowake: AutowakeStatus?

    /// When the next daily request that can open a window goes out; nil while Daily is off.
    /// With the week used up, runs before the reset send nothing, so the first one after it counts.
    var nextSend: Date? {
        let from = weekUsedUp ? max(weeklyReset ?? Date(), Date()) : Date()
        return autowake?.nextRun(enabled: dailyEnabled, after: from)
    }

    /// "Next 21:00 · resets 02:00", "Next Sat 07:00 · resets 12:00", or that nothing will go out.
    var nextSendText: String {
        guard autowake != nil else { return "No prewarm status yet" }
        guard let next = nextSend else { return "Daily off · nothing will be sent" }
        return "Next \(PoolFormatting.timeOrWeekday(next)) · resets \(PoolFormatting.hhmm(next.addingTimeInterval(5 * 3600)))"
    }
}

/// Another pool that still has quota, drawn with its own logo so "Claude" (subscription)
/// and "Antigravity › Claude" never read alike.
struct PoolRoom: Hashable {
    var icon: String      // "claude", "codex" or "antigravity"
    var name: String      // "" for the Claude subscription and Codex, "Gemini" / "Claude" inside Antigravity
    var left: Int         // percent left
}

struct PoolCard<ExpandedContent: View>: View {
    @EnvironmentObject var autowake: AutowakeService
    let pool: QuotaPool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    @ViewBuilder let expandedContent: () -> ExpandedContent
    @State private var headerHover = false

    private var busy: Bool { autowake.busy.contains(pool.serviceKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            if pool.hasData && pool.weekUsedUp {
                usedUpBlock
            } else if pool.hasData {
                barsBlock
                statusNotes
            } else if let msg = pool.loadingOrError {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Loading…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if isExpanded {
                if autowake.canSchedule {
                    Divider().opacity(0.3).padding(.vertical, 2)
                    PoolScheduleEditor(pool: pool)
                }
                expandedContent()
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(pool.accent.opacity(isExpanded ? 0.28 : 0.10), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    if let img = ProviderIcon.brand(pool.leadIcon) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 14, height: 14)
                    }
                    Text(pool.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(pool.weeklyEnabled == nil ? 1 : 0.85)   // the long names share the row with two chips
                        .layoutPriority(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(headerHover ? .primary : .secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.15), value: isExpanded)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(headerHover ? 0.07 : 0))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -5)
            .onHover { headerHover = $0 }
            .help(isExpanded ? "Collapse" : "Show details")

            Spacer(minLength: 4)

            if let help = signInSoonHelp {
                HStack(spacing: 2) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text(signInDaysLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.orange)
                .help(help)
            }

            if busy {
                ProgressView()
                    .scaleEffect(0.45)
                    .frame(width: 12, height: 12)
            }

            if autowake.canSchedule { scheduleChips }
        }
    }

    /// Only where prewarm is installed: a quota-only setup shows no switches that can't work.
    @ViewBuilder private var scheduleChips: some View {
            switchChip(
                // Off shows no time: a greyed-out time still reads as "set for 17:00".
                // No "Daily" in front: with the weekday it left no room for "Antigravity › Claude".
                label: pool.autowake == nil ? "–" : pool.dailyEnabled ? pool.nextSend.map { PoolFormatting.timeOrWeekday($0) } ?? "On" : "Off",
                symbol: "clock",
                on: pool.dailyEnabled,
                helpText: dailyHelp
            ) {
                if let g = pool.groupKey {
                    autowake.perform(pool.serviceKey, ["group", g, "daily", pool.dailyEnabled ? "off" : "on"])
                } else {
                    autowake.perform(pool.serviceKey, [pool.dailyEnabled ? "off" : "on"])
                }
            }

            if let weeklyOn = pool.weeklyEnabled, let g = pool.groupKey {
                switchChip(
                    label: "On reset",
                    symbol: "bolt",
                    on: weeklyOn,
                    helpText: "\(weeklyOn ? "On" : "Off"): when the weekly quota resets, send one request so the new week starts right away (waits for the prewarm time if it is less than 5 hours away)"
                ) {
                    autowake.perform(pool.serviceKey, ["group", g, "weekly", weeklyOn ? "off" : "on"])
                }
            }
    }

    /// Days left before the earlier end date, the last safe day to sign in again: "3d", or "now".
    private var signInDaysLabel: String {
        guard let early = pool.autowake?.signInEarly else { return "now" }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: early)).day ?? 0
        return days > 0 ? "\(days)d" : "now"
    }

    /// Shown only while the Mac mini's login is about to end; nothing at all otherwise.
    private var signInSoonHelp: String? {
        guard let s = pool.autowake, s.authState == "ok", s.signInWarning != nil else { return nil }
        let f = DateFormatter(); f.dateFormat = "MMM d"; f.locale = Locale(identifier: "en_US")
        let span: String
        switch (s.signInEarly, s.signInLate) {
        case let (a?, b?) where a != b: span = "between \(f.string(from: a)) and \(f.string(from: b))"
        case let (a?, _): span = "on \(f.string(from: a))"
        default: span = "any day now"
        }
        return autowake.isLocal ? "Claude Code's sign-in ends \(span) — run claude auth login in Terminal"
            : "The always-on Mac's sign-in ends \(span) — screen-share in and run claude auth login"
    }

    private var dailyHelp: String {
        let state = pool.dailyEnabled ? "On" : "Off"
        guard let s = pool.autowake else { return "\(state): prewarm the 5-hour window at a set time" }
        return "\(state): prewarm the 5-hour window at \(s.weekday ?? "–") on weekdays, \(s.weekend ?? "–") on weekends\n\(pool.nextSendText)"
    }

    private var usedUpBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "hourglass")
                    .font(.system(size: 10.5))
                Text("Week used up" + (pool.weeklyReset.map { " · resets " + ResetText.when($0) } ?? ""))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            if !pool.stillAvailable.isEmpty {
                HStack(spacing: 8) {
                    Text("Still available")
                    ForEach(pool.stillAvailable, id: \.self) { r in
                        HStack(spacing: 3) {
                            if let img = ProviderIcon.brand(r.icon) {
                                Image(nsImage: img).resizable().interpolation(.high).frame(width: 11, height: 11)
                            }
                            Text((r.name.isEmpty ? "" : r.name + " ") + "\(r.left)% left")
                        }
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
            if pool.dailyEnabled {
                Label(pool.nextSendText, systemImage: "arrow.right.circle")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(pool.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func switchChip(
        label: String,
        symbol: String,
        on: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(on ? pool.accent.opacity(0.18) : Color.primary.opacity(0.05))
            )
            .overlay(
                Capsule()
                    .strokeBorder(on ? pool.accent.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 0.75)
            )
            .foregroundStyle(on ? pool.accent : .secondary)
        }
        .buttonStyle(.plain)
        .disabled(busy || pool.autowake == nil)
        .help(helpText)
    }

    private var barsBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if pool.sessionUsed == nil && pool.id == "codex" {
                Text("Session · No current limit data").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
            PoolBarRow(
                title: "Session",
                resetText: pool.sessionResetText ?? "Not started",
                progress: pool.sessionUsed ?? 0,
                detail: pool.sessionDetail,
                rightNote: pool.openerText
            )
            }
            if let eta = pool.runOutETA {
                Label("Runs out at \(PoolFormatting.hhmm(eta)) at current pace", systemImage: "gauge.with.needle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
            if pool.weeklyUsed == nil && pool.id == "codex" {
                Text("Week · No current limit data").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
            PoolBarRow(
                title: "Week",
                resetText: pool.weeklyResetText ?? "Not started",
                progress: pool.weeklyUsed ?? 0,
                detail: pool.weeklyDetail,
                rightNote: nil
            )
            }
        }
    }

    @ViewBuilder
    private var statusNotes: some View {
        if !isExpanded, let pendingAt = pool.pendingAt {
            HStack(spacing: 4) {
                Image(systemName: "bolt")
                    .font(.system(size: 10))
                Text("New week sends at \(PoolFormatting.shortOrTime(pendingAt))")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(pool.accent)
        }
        if let problem = pool.autowake?.authProblem {
            Label(problem, systemImage: "key.slash")
                .font(.system(size: 10.5))
                .foregroundStyle(.red)
        }
    }
}

struct PoolBarRow: View {
    let title: String
    let resetText: String
    let progress: Double
    let detail: String?
    let rightNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .leading)
                Text(resetText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let rightNote {
                    Text(rightNote)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                (Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                 + Text(" used").font(.system(size: 9.5)))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    if progress > 0 {
                        Capsule()
                            .fill(barColor(progress))
                            .frame(width: max(4, geo.size.width * CGFloat(min(1, progress))))
                            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: progress)
                    }
                }
            }
            .frame(height: 6)
        }
        .help(detail ?? "")
    }

    private func barColor(_ p: Double) -> Color {
        if p >= 0.8 { return .red }
        if p >= 0.5 { return .orange }
        return .green
    }
}

struct PoolScheduleEditor: View {
    @EnvironmentObject var autowake: AutowakeService
    let pool: QuotaPool

    private var busy: Bool { autowake.busy.contains(pool.serviceKey) }

    var body: some View {
        if let s = pool.autowake {
            VStack(alignment: .leading, spacing: 12) {
                dailySection(s).disabled(busy)
                if let on = pool.weeklyEnabled {
                    onResetSection(on: on)
                }
                if let err = autowake.lastError, err.contains(pool.serviceKey) {
                    Text(err).font(.system(size: 10)).foregroundStyle(.orange)
                }
            }
        } else {
            Text("No prewarm status yet")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    /// Same icon and name as the chip in the card header, so this reads as that chip's details.
    private func sectionHeader(_ symbol: String, _ title: String, note: String? = nil) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
            Text(title).font(.system(size: 11.5, weight: .semibold))
            if let note {
                Text(note).font(.system(size: 10)).foregroundStyle(.tertiary).padding(.leading, 4)
            }
        }
        .foregroundStyle(.secondary)
    }

    private func dailySection(_ s: AutowakeStatus) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    TimeField(label: "Weekdays", saved: s.weekday, busy: busy) { save($0, s.weekend) }
                    TimeField(label: "Weekends", saved: s.weekend, busy: busy) { save(s.weekday, $0) }
                }
                Spacer()
                smallButton("Prewarm now", symbol: "paperplane") {
                    if let g = pool.groupKey {
                        autowake.perform(pool.serviceKey, ["now", g])
                    } else {
                        autowake.perform(pool.serviceKey, ["now"])
                    }
                }
                .disabled(busy)
                .help("Send one request to this pool now, whatever the schedule")
            }
            if let g = pool.groupKey {
                Text("Same times as Antigravity › \(g == "Gemini" ? "Claude" : "Gemini")")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }

            if autowake.isLocal && !Demo.on {
                Text("If this Mac is asleep then, it sends on waking")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }

            if let line = dailyStatus(s) {
                Text(line.text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(line.warn ? Color.orange : Color.secondary)
            }
        }
    }

    /// The server turns Daily on together with the new times, so saving a time is enough.
    private func save(_ weekday: String?, _ weekend: String?) {
        autowake.perform(pool.serviceKey, ["set", weekday ?? "06:00", weekend ?? "06:00"] + (pool.groupKey.map { [$0] } ?? []))
    }

    /// "Last today 15:00 OK". The next run is on the card's Daily chip; a run skipped while off is not worth a line.
    private func dailyStatus(_ s: AutowakeStatus) -> (text: String, warn: Bool)? {
        guard s.lastOutcome != "disabled", let last = s.lastLabel else { return nil }
        return (last, !s.lastOK && s.lastOutcome != "used_up")
    }

    private func onResetSection(on: Bool) -> some View {
        let flags = pool.groupKey.flatMap { pool.autowake?.groups[$0] }
        return VStack(alignment: .leading, spacing: 5) {
            sectionHeader("bolt", "On reset")
            Group {
                if !on {
                    Text("Off: a new week starts when you first use this pool")
                } else if let at = pool.pendingAt {
                    Text("Week reset seen · sends at \(PoolFormatting.shortOrTime(at))")
                        .foregroundStyle(pool.accent)
                } else {
                    Text("Waiting for the next weekly reset")
                        .help("Right after a weekly reset, one request is sent so the new week starts at once. If the daily time is under 5 hours away, it waits for that instead.")
                }
                if let t = flags?.lastFireTime {
                    let ok = flags?.lastFireOK ?? false
                    Text("Last sent \(PoolFormatting.shortOrTime(t)) · " + (ok ? "OK" : (flags?.lastFireDetail ?? "failed")))
                        .foregroundStyle(ok ? Color.secondary : Color.orange)
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
    }

    private func smallButton(_ title: String, symbol: String? = nil, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10)) }
                Text(title)
            }
            .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(prominent ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.08)))
                .foregroundStyle(prominent ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

}

enum PoolFormatting {
    static func hhmm(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f.string(from: d)
    }

    static func weekdayTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE HH:mm"
        return f.string(from: d)
    }

    /// "21:00" today, "Sat 07:00" otherwise.
    static func timeOrWeekday(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? hhmm(d) : weekdayTime(d)
    }

    static func shortOrTime(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? hhmm(d) : shortDate(d)
    }
}
