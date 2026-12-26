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
    var needsLoginPrompt: Bool = false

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
    var suggestion: [String: String]?
    var firstUse: [String: String]?  // usual first use, the basis of `suggestion`

    /// When the next daily request that can open a window goes out; nil while Daily is off.
    /// With the week used up, runs before the reset send nothing, so the first one after it counts.
    var nextSend: Date? {
        let from = weekUsedUp ? max(weeklyReset ?? Date(), Date()) : Date()
        return autowake?.nextRun(enabled: dailyEnabled, after: from)
    }

    /// "Next 21:00 · resets 02:00", "Next Sat 07:00 · resets 12:00", or that nothing will go out.
    var nextSendText: String {
        guard autowake != nil else { return "No status from Mac mini yet" }
        guard let next = nextSend else { return "Daily off · nothing will be sent" }
        return "Next \(PoolFormatting.timeOrWeekday(next)) · resets \(PoolFormatting.hhmm(next.addingTimeInterval(5 * 3600)))"
    }
}

/// Another pool that still has quota, drawn with its own logo so "Claude" (subscription)
/// and "Antigravity › Claude" never read alike.
struct PoolRoom: Hashable {
    var icon: String      // "claude" or "antigravity"
    var name: String      // "" for the Claude subscription, "Gemini" / "Claude" inside Antigravity
    var left: Int         // percent left
}

struct PoolCard<ExpandedContent: View>: View {
    @EnvironmentObject var autowake: AutowakeService
    let pool: QuotaPool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onRetryLogin: (() -> Void)?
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
                DayTimeline(
                    accent: pool.accent,
                    sessionUsed: pool.sessionUsed,
                    sessionReset: pool.sessionReset,
                    dailyEnabled: pool.dailyEnabled,
                    todaySlot: pool.autowake?.todaySlot(),
                    skipZeroWindow: pool.id == "ag-gemini",
                    nextText: pool.nextSendText
                )
                statusNotes
            } else if let msg = pool.loadingOrError {
                HStack(spacing: 8) {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if pool.needsLoginPrompt, let onRetryLogin {
                        Button("Sign in", action: onRetryLogin)
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
            } else {
                Text("Loading…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if isExpanded {
                Divider().opacity(0.3).padding(.vertical, 2)
                PoolScheduleEditor(pool: pool)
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
                    if pool.id == "codex" {
                        Image(systemName: "terminal.fill").foregroundStyle(pool.accent).font(.system(size: 13))
                    } else if let img = ProviderIcon.brand(pool.leadIcon) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 14, height: 14)
                    }
                    Text(pool.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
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
            .help(isExpanded ? "Collapse" : "Show schedule and details")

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

            switchChip(
                // Off shows no time: a greyed-out time still reads as "set for 17:00".
                label: pool.autowake == nil ? "–" : pool.dailyEnabled ? (pool.nextSend.map(PoolFormatting.timeOrWeekday) ?? "Daily") : "Off",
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
        return "Mac mini sign-in ends \(span) — screen-share in and run claude auth login"
    }

    private var dailyHelp: String {
        let state = pool.dailyEnabled ? "On" : "Off"
        guard let s = pool.autowake else { return "\(state): prewarm the 5-hour window at a set time" }
        return "\(state): prewarm the 5-hour window at \(s.weekday ?? "–") on weekdays, \(s.weekend ?? "–") on weekends"
    }

    private var usedUpBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "hourglass")
                    .font(.system(size: 10.5))
                Text("Week used up" + (pool.weeklyReset.map { " · back \(Calendar.current.isDateInToday($0) ? PoolFormatting.hhmm($0) : PoolFormatting.weekdayTime($0))" } ?? ""))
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
                            Text((r.name.isEmpty ? "" : r.name + " ") + "\(r.left)%")
                        }
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
            Label(pool.nextSendText, systemImage: pool.dailyEnabled ? "arrow.right.circle" : "pause.circle")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(pool.dailyEnabled ? pool.accent : .secondary)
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

struct DayTimeline: View {
    let accent: Color
    let sessionUsed: Double?
    let sessionReset: Date?
    let dailyEnabled: Bool
    let todaySlot: Date?
    let skipZeroWindow: Bool
    let nextText: String

    var body: some View {
        let now = Date()
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: now)
        let dayEnd = dayStart.addingTimeInterval(24 * 3600)

        let hasActiveWindow: Bool = {
            guard let r = sessionReset else { return false }
            if skipZeroWindow && (sessionUsed ?? 0) <= 0 { return false }
            return r > dayStart && r.addingTimeInterval(-5 * 3600) < dayEnd
        }()

        let activeSpan: (Date, Date)? = hasActiveWindow ? sessionReset.map { ($0.addingTimeInterval(-5 * 3600), $0) } : nil
        let plannedSpan: (Date, Date)? = (!hasActiveWindow && dailyEnabled) ? todaySlot.map { ($0, $0.addingTimeInterval(5 * 3600)) } : nil
        let displaySpan = activeSpan ?? plannedSpan

        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Today")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(nextText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(dailyEnabled ? accent : Color.secondary)
            }

            GeometryReader { geo in
                let w = geo.size.width
                let frac: (Date) -> CGFloat = { d in
                    CGFloat(min(1, max(0, d.timeIntervalSince(dayStart) / (24 * 3600))))
                }

                ZStack(alignment: .leading) {
                    // Base 24h track
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 6)
                        .frame(maxHeight: .infinity, alignment: .center)

                    // Active or planned 5h window
                    if let (ws, we) = displaySpan {
                        let x1 = frac(max(ws, dayStart)) * w
                        let x2 = frac(min(we, dayEnd)) * w
                        if x2 > x1 {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(accent.opacity(activeSpan != nil ? 0.34 : 0.16))
                                .frame(width: max(3, x2 - x1), height: 8)
                                .offset(x: x1)
                        }
                        if we >= dayStart && we <= dayEnd {
                            Rectangle()
                                .fill(accent.opacity(0.85))
                                .frame(width: 1.5, height: 10)
                                .offset(x: max(0, min(w - 1.5, frac(we) * w - 0.75)))
                        }
                    }

                    // Prewarm slot triangle
                    if dailyEnabled, let slot = todaySlot, slot >= dayStart && slot <= dayEnd {
                        let sx = max(4, min(w - 4, frac(slot) * w))
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(accent)
                            .offset(x: sx - 3, y: 6)
                    }

                    // Current time marker
                    let nx = max(0, min(w - 1.5, frac(now) * w))
                    Rectangle()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 1.5, height: 12)
                        .offset(x: nx)
                }
            }
            .frame(height: 16)
            .help("▲ prewarm time · shaded band = current 5-hour window, ending at its reset · dark line = now")

            HStack {
                ForEach([0, 6, 12, 18, 24], id: \.self) { h in
                    Text(String(format: "%02d", h))
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.quaternary)
                    if h != 24 { Spacer() }
                }
            }
        }
        .padding(.top, 2)
    }
}

struct PoolScheduleEditor: View {
    @EnvironmentObject var autowake: AutowakeService
    let pool: QuotaPool
    @State private var draftWeekday: String?
    @State private var draftWeekend: String?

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
            Text("No status from Mac mini yet")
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
            HStack {
                sectionHeader("clock", "Daily", note: pool.groupKey.map { $0 == "Gemini" ? "same times as AG Claude" : "same times as AG Gemini" })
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

            timeRow("Weekdays", value: draftWeekday ?? s.weekday, current: s.weekday, key: "weekday",
                    step: { draftWeekday = shift(draftWeekday ?? s.weekday, by: $0) },
                    take: { draftWeekday = $0 })
            timeRow("Weekends", value: draftWeekend ?? s.weekend, current: s.weekend, key: "weekend",
                    step: { draftWeekend = shift(draftWeekend ?? s.weekend, by: $0) },
                    take: { draftWeekend = $0 })

            let wd = draftWeekday ?? s.weekday
            let we = draftWeekend ?? s.weekend
            if (draftWeekday != nil && draftWeekday != s.weekday) || (draftWeekend != nil && draftWeekend != s.weekend) {
                HStack(spacing: 8) {
                    Spacer()
                    smallButton("Cancel") { draftWeekday = nil; draftWeekend = nil }
                    // The server turns Daily on together with the new times, so the button says so.
                    smallButton(pool.dailyEnabled ? "Apply" : "Save and turn on", prominent: true) {
                        autowake.perform(pool.serviceKey, ["set", wd ?? "06:00", we ?? "06:00"] + (pool.groupKey.map { [$0] } ?? []))
                        draftWeekday = nil
                        draftWeekend = nil
                    }
                }
            }

            if let line = dailyStatus(s) {
                Text(line.text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(line.warn ? Color.orange : Color.secondary)
            }
        }
    }

    /// "Last today 15:00 OK". The next run is on the card's Today row; a run skipped while off is not worth a line.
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
                        .help("Right after a weekly reset, the Mac mini sends one request so the new week starts at once. If the daily time is under 5 hours away, it waits for that instead.")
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

    private func timeRow(_ label: String, value: String?, current: String?, key: String,
                         step: @escaping (Int) -> Void, take: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 66, alignment: .leading)
            stepButton("minus") { step(-30) }
            Text(value ?? "--:--").font(.system(size: 11.5, weight: .medium, design: .monospaced)).frame(width: 44)
            stepButton("plus") { step(30) }
            // The suggested time sits beside the value it would replace; one click fills it in, Apply sends it.
            if let sug = pool.suggestion?[key], sug != value {
                Button { take(sug) } label: {
                    Text("suggested \(sug)")
                        .font(.system(size: 10.5))
                        .underline(true, color: Color.secondary.opacity(0.4))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
                .help(pool.firstUse?[key].map { "You usually start around \($0); prewarming four hours earlier makes the first window reset about an hour into your work, so a fresh one covers the rest. Click to fill in, then Apply." }
                      ?? "Four hours before your usual first use. Click to fill in, then Apply.")
            }
            Spacer()
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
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

    private func shift(_ value: String?, by minutes: Int) -> String {
        let p = (value ?? "06:00").split(separator: ":").compactMap { Int($0) }
        let total = ((p.first ?? 6) * 60 + (p.last ?? 0) + minutes + 1440) % 1440
        return String(format: "%02d:%02d", total / 60, total % 60)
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
