import SwiftUI

struct ContentView: View {
    /// Set by the `--snapshot` harness: ImageRenderer cannot draw ScrollView content.
    static var renderWithoutScroll = false
    /// `--expand claude,ag-gemini` with `--snapshot`: cards to render expanded.
    static var initiallyExpanded: Set<String> = []

    @EnvironmentObject var service: ClaudeService
    @EnvironmentObject var agy: AntigravityService
    @EnvironmentObject var autowake: AutowakeService
    @EnvironmentObject var agySessions: AgySessionService
    @EnvironmentObject var habits: HabitsService

    @State private var expanded: Set<String> = ContentView.initiallyExpanded
    @State private var contentHeight: CGFloat = 0
    @State private var showCards = CommandLine.arguments.contains("--show-cards")
    @ObservedObject private var layout = CardLayout.shared

    /// Tallest the scroll area may grow before it scrolls: the screen minus menu bar, header and footer.
    private var maxScrollHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return max(320, screen - 150)
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Divider().opacity(0.4)
                if showCards { CardSettings() } else { scrollableContent }
                Divider().opacity(0.4)
                footer
            }
        }
        .frame(width: 376)
        // Each time the panel opens it starts with every card closed.
        .onReceive(NotificationCenter.default.publisher(for: .quotaWindowWillShow)) { _ in
            if !expanded.isEmpty { expanded = [] }
            showCards = false
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            if let path = Bundle.main.path(forResource: "MenuBarIcon", ofType: "png"),
               let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .frame(width: 20, height: 20)
            }

            Text(showCards ? "Cards" : "QuotaWindow")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            LinearGradient(
                colors: [Color.accentColor.opacity(0.10), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Main content

    private var scrollableContent: some View {
        Group {
            Group {
                if Self.renderWithoutScroll {
                    poolsBody
                } else {
                ScrollView {
                    poolsBody
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                        })
                }
                .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
                .frame(height: min(max(contentHeight, 120), maxScrollHeight))
                }
            }
        }
    }

    private var codexCard: some View {
        CodexCard(expanded: expanded.contains("codex")) { toggleExpanded("codex") }
    }

    private var poolsBody: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(spacing: 10) {
                if let data = service.usageData, data.isStale {
                    staleBanner
                }

                ForEach(layout.visible, id: \.self) { card($0) }
                if layout.visible.isEmpty {
                    Text(layout.order.allSatisfy(layout.missing.contains)
                         ? "Install Claude Code, Codex or Antigravity CLI, sign in, then refresh." : "All cards are hidden").font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 20)
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder private func card(_ id: String) -> some View {
        switch id {
        case "claude":
            PoolCard(
                pool: claudePool,
                isExpanded: expanded.contains("claude"),
                onToggleExpand: { toggleExpanded("claude") }
            ) {
                claudeExpandedDetails
            }
        case "codex":
            codexCard
        case "ag-gemini":
            PoolCard(
                pool: antigravityPool(
                    id: "ag-gemini",
                    title: "Antigravity › Gemini",
                    rawGroupName: "Gemini Models",
                    groupKey: "Gemini",
                    accent: Color(red: 0x42 / 255.0, green: 0x85 / 255.0, blue: 0xF4 / 255.0),
                    showWeeklySwitch: true
                ),
                isExpanded: expanded.contains("ag-gemini"),
                onToggleExpand: { toggleExpanded("ag-gemini") }
            ) {
                agExpandedDetails(
                    groupKey: "Gemini",
                    showShared: expanded.contains("ag-gemini")
                )
            }
        default:
            PoolCard(
                pool: antigravityPool(
                    id: "ag-claude",
                    title: "Antigravity › Claude",
                    rawGroupName: "Claude and GPT models",
                    groupKey: "Claude",
                    accent: Color(red: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0),
                    showWeeklySwitch: true
                ),
                isExpanded: expanded.contains("ag-claude"),
                onToggleExpand: { toggleExpanded("ag-claude") }
            ) {
                agExpandedDetails(
                    groupKey: "Claude",
                    showShared: expanded.contains("ag-claude") && !expanded.contains("ag-gemini")
                )
            }
        }
    }

    // No withAnimation: the popover resizes to fit, and animating that frame by frame stutters.
    // The chevron animates on its own, which is enough to show what changed.
    // One card open at a time: opening another closes the first, so nothing has to be closed by hand.
    private func toggleExpanded(_ id: String) {
        expanded = expanded.contains(id) ? [] : [id]
    }

    /// The pools that still have room, for a card whose week is used up.
    private func stillAvailable(excluding id: String) -> [PoolRoom] {
        var rooms: [PoolRoom] = []
        if id != "claude", let d = service.usageData, (d.week ?? 0) < 1 {
            rooms.append(PoolRoom(icon: "claude", name: "",
                                  left: Int(((1 - max(d.session ?? 0, d.week ?? 0)) * 100).rounded())))
        }
        if id != "codex", let u = autowake.codex, u.error == nil, !u.stale, let week = u.weeklyUsedPercent, week < 100 {
            rooms.append(PoolRoom(icon: "codex", name: "", left: Int((100 - max(u.usedPercent ?? 0, week)).rounded())))
        }
        for (pid, raw, name) in [("ag-gemini", "Gemini Models", "Gemini"), ("ag-claude", "Claude and GPT models", "Claude")] where pid != id {
            if let g = agy.usage?.group(named: raw), !g.weekUsedUp {
                let used = max(g.fiveHour?.used ?? 0, g.weekly?.used ?? 0)
                rooms.append(PoolRoom(icon: "antigravity", name: name, left: Int(((1 - used) * 100).rounded())))
            }
        }
        return rooms
    }

    /// "▲ 12:00" when the window was opened by prewarm, "● 12:00" when opened by hand.
    private func openerMark(byPrewarm: Bool, start: Date) -> (mark: String, help: String) {
        let t = PoolFormatting.hhmm(start)
        return byPrewarm ? ("▲ " + t, "Window opened by prewarm at \(t)")
                         : ("● " + t, "Window started at \(t)")
    }

    // MARK: - Pool builders

    private var claudePool: QuotaPool {
        let data = service.usageData
        let aw = autowake.services["claude"]
        var opener: (mark: String, help: String)?
        if let data, (data.session ?? 0) > 0, let reset = data.sessionReset {
            let start = reset.addingTimeInterval(-5 * 3600)
            opener = openerMark(byPrewarm: aw?.opened(windowStart: start) ?? false, start: start)
        }
        return QuotaPool(
            id: "claude",
            title: "Claude",
            leadIcon: "claude",
            accent: Color(red: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0),
            serviceKey: "claude",
            groupKey: nil,
            hasData: data != nil,
            loadingOrError: service.errorMessage,
            sessionUsed: data?.session,
            sessionReset: data?.sessionReset,
            sessionResetText: data?.sessionResetLabel,
            sessionDetail: [data.flatMap { resetDetail($0.sessionReset) }, opener?.help].compactMap { $0 }.joined(separator: "\n"),
            weeklyUsed: data?.week,
            weeklyReset: data?.weekReset,
            weeklyResetText: data?.weekResetLabel,
            weeklyDetail: data.flatMap { resetDetail($0.weekReset) },
            dailyEnabled: aw?.enabled ?? false,
            weeklyEnabled: nil,
            pendingAt: nil,
            pendingKind: nil,
            lastDetectionAt: nil,
            openerText: opener?.mark,
            runOutETA: nil,
            weekUsedUp: (data?.week ?? 0) >= 1,
            stillAvailable: stillAvailable(excluding: "claude"),
            autowake: aw
        )
    }

    private func antigravityPool(
        id: String,
        title: String,
        rawGroupName: String,
        groupKey: String,
        accent: Color,
        showWeeklySwitch: Bool
    ) -> QuotaPool {
        let g = agy.usage?.group(named: rawGroupName)
        let aw = autowake.services["antigravity"]
        let flags = aw?.groups[groupKey]
        var opener: (mark: String, help: String)?
        if let g, let five = g.fiveHour, five.used > 0, let reset = five.resetDate {
            let start = reset.addingTimeInterval(-5 * 3600)
            opener = openerMark(byPrewarm: aw?.opened(windowStart: start, group: groupKey) ?? false, start: start)
        }
        return QuotaPool(
            id: id,
            title: title,
            leadIcon: "antigravity",
            accent: accent,
            serviceKey: "antigravity",
            groupKey: groupKey,
            hasData: g != nil,
            loadingOrError: agy.errorMessage,
            sessionUsed: g?.fiveHour?.used,
            sessionReset: g?.fiveHour?.resetDate,
            sessionResetText: g?.fiveHour?.resetLabel,
            sessionDetail: [g.flatMap { resetDetail($0.fiveHour?.resetDate) }, opener?.help].compactMap { $0 }.joined(separator: "\n"),
            weeklyUsed: g?.weekly?.used,
            weeklyReset: g?.weekly?.resetDate,
            weeklyResetText: g?.weekly?.resetLabel,
            weeklyDetail: g.flatMap { resetDetail($0.weekly?.resetDate) },
            dailyEnabled: flags?.daily ?? false,
            weeklyEnabled: showWeeklySwitch ? (flags?.weekly ?? false) : nil,
            pendingAt: flags?.pendingAt,
            pendingKind: flags?.pendingKind,
            lastDetectionAt: flags?.lastDetectionAt,
            openerText: opener?.mark,
            runOutETA: g.flatMap { agy.runOut(for: $0) },
            weekUsedUp: g?.weekUsedUp ?? false,
            stillAvailable: stillAvailable(excluding: id),
            autowake: aw
        )
    }

    // MARK: - Expanded pool details

    @ViewBuilder
    private var claudeExpandedDetails: some View {
        if let data = service.usageData {
            if let sonnet = data.sonnet, sonnet > 0 {
                Divider().opacity(0.3).padding(.vertical, 2)
                PoolBarRow(title: "Sonnet", resetText: data.sonnetResetLabel ?? "Weekly", progress: sonnet,
                           detail: resetDetail(data.sonnetReset), rightNote: nil)
            }
        }
        Divider().opacity(0.3).padding(.vertical, 2)
        PatternsBlock(habits: habits.providers["claude"])
    }

    @ViewBuilder
    private func agExpandedDetails(groupKey: String, showShared: Bool) -> some View {
        if showShared {
            if !agySessions.sessions.isEmpty {
                Divider().opacity(0.3).padding(.vertical, 2)
                agySessionsBlock
            }
            Divider().opacity(0.3).padding(.vertical, 2)
            PatternsBlock(habits: habits.providers["antigravity"])
        }
    }

    // MARK: - Banners & shared blocks

    private var staleBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.badge.exclamationmark.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text("Data may be outdated")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Spacer()
            Button("Refresh") { service.refresh() }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var agySessionsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Open sessions").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(agySessions.sessions) { s in
                        HStack(spacing: 8) {
                            Text(s.project).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            Spacer()
                            if let ctxLabel = s.contextLabel {
                                Text(ctxLabel)
                                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(s.isLarge ? .orange : .secondary)
                                    .help(s.isLarge ? "Over 300k tokens per turn: consider /compact or a new session"
                                                    : "Prompt size of the latest turn")
                            }
                            if let hit = s.cacheHit {
                                Text("\(Int((hit * 100).rounded()))% cached")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            cacheBadge(s, now: ctx.date)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func cacheBadge(_ s: AgySession, now: Date) -> some View {
        switch s.state {
        case .running:
            Label("Running", systemImage: "circle.fill").labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.green)
        case .waiting, .cold:
            let left = (s.coldAt ?? now).timeIntervalSince(now)
            if left > 0 {
                Text(String(format: "warm %d:%02d", Int(left) / 60, Int(left) % 60))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(left < 60 ? .orange : .green)
            } else {
                Text("cold").font(.system(size: 10, weight: .medium)).foregroundStyle(.blue)
            }
        }
    }

    private func resetDetail(_ date: Date?) -> String? {
        date.map { "Reset: \(PoolFormatting.shortDate($0))" }
    }

    // MARK: - Footer

    /// Set when the Mac mini's 15-minute Antigravity poll has not succeeded for over an hour.
    private var pollingProblem: String? {
        guard let aw = autowake.services["antigravity"], aw.watchLoaded || aw.watchLastPoll != nil else { return nil }
        let lastOK = aw.watchLastOkPoll
        if autowake.isLocal && aw.watchLastError == nil { return nil }   // a Mac that was asleep has not failed
        let stale = lastOK.map { Date().timeIntervalSince($0) > 3600 } ?? (aw.watchLastError != nil)
        guard stale else { return nil }
        return "Quota check failing" + (autowake.isLocal ? "" : " on \(autowake.host)") + (lastOK.map { " since \(PoolFormatting.shortOrTime($0))" } ?? "")
    }

    @ViewBuilder private var footer: some View {
        if showCards { cardsFooter } else { mainFooter }
    }

    private var cardsFooter: some View {
        HStack {
            Button("Quit QuotaWindow") { NSApplication.shared.terminate(nil) }.foregroundStyle(.secondary)
            Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "").font(.system(size: 10)).foregroundStyle(.tertiary)
            Spacer()
            Button("Done") { showCards = false }.keyboardShortcut(.defaultAction)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var mainFooter: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let data = service.usageData {
                    Text("Updated \(PoolFormatting.hhmm(data.lastUpdated))")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else if let agyDate = agy.usage?.lastUpdated {
                    Text("Updated \(PoolFormatting.hhmm(agyDate))")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else {
                    Text("Not yet updated")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if let note = pollingProblem {
                    Label(note, systemImage: "exclamationmark.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help("Prewarm checks Antigravity quotas every 15 minutes to catch resets. Details: prewarm agy")
                }
            }

            Spacer()

            Button {
                NotificationCenter.default.post(name: .quotaWindowRefresh, object: nil)
            } label: {
                // A repeating animation keeps running after the value changes back, so show the system spinner instead.
                if service.isLoading || agy.isLoading {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise").frame(width: 14, height: 14)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Refresh")
            .disabled(service.isLoading || agy.isLoading)

            Button { showCards = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Order, hide or show cards")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension Notification.Name {
    static let quotaWindowRefresh = Notification.Name("quotaWindowRefresh")
    static let quotaWindowWillShow = Notification.Name("quotaWindowWillShow")
}
