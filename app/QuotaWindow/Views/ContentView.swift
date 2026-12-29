import SwiftUI

struct ContentView: View {
    /// Set by the `--snapshot` harness: ImageRenderer cannot draw ScrollView content.
    static var renderWithoutScroll = false
    /// `--expand claude,ag-gemini` with `--snapshot`: cards to render expanded.
    static var initiallyExpanded: Set<String> = []

    @EnvironmentObject var service: ClaudeAPIService
    @EnvironmentObject var updater: UpdateService
    @EnvironmentObject var agy: AntigravityService
    @EnvironmentObject var autowake: AutowakeService
    @EnvironmentObject var agySessions: AgySessionService
    @EnvironmentObject var habits: HabitsService

    @State private var expanded: Set<String> = ContentView.initiallyExpanded
    @State private var contentHeight: CGFloat = 0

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
                if updater.updateState != .none {
                    updateBanner
                }
                Divider().opacity(0.4)
                scrollableContent
                Divider().opacity(0.4)
                if showCodexOptions && codexPosition != .hidden { codexOptions }
                footer
            }
        }
        .frame(width: 376)
        // Each time the panel opens it starts with every card closed.
        .onReceive(NotificationCenter.default.publisher(for: .quotaWindowWillShow)) { _ in
            if !expanded.isEmpty { expanded = [] }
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

            Text("QuotaWindow")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if let plan = service.usageData?.planType,
               !plan.isEmpty, plan.lowercased() != "unknown" {
                Text(plan.uppercased())
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
            }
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
            if service.isLoading && service.usageData == nil && agy.usage == nil {
                loadingView
            } else if let msg = service.errorMessage, service.usageData == nil && agy.usage == nil {
                errorView(msg)
            } else {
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

    @AppStorage("codexPosition") private var codexPosition = CodexPosition.afterClaude

    private var codexCard: some View {
        CodexCard(expanded: expanded.contains("codex")) { toggleExpanded("codex") }
    }

    private var poolsBody: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(spacing: 10) {
                if let data = service.usageData, data.isStale {
                    staleBanner
                }

                if codexPosition == .first { codexCard }
                PoolCard(
                    pool: claudePool,
                    isExpanded: expanded.contains("claude"),
                    onToggleExpand: { toggleExpanded("claude") },
                    onRetryLogin: { service.refresh() }
                ) {
                    claudeExpandedDetails
                }
                if codexPosition == .afterClaude { codexCard }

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
                    onToggleExpand: { toggleExpanded("ag-gemini") },
                    onRetryLogin: { agy.refresh() }
                ) {
                    agExpandedDetails(
                        groupKey: "Gemini",
                        showShared: expanded.contains("ag-gemini")
                    )
                }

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
                    onToggleExpand: { toggleExpanded("ag-claude") },
                    onRetryLogin: { agy.refresh() }
                ) {
                    agExpandedDetails(
                        groupKey: "Claude",
                        showShared: expanded.contains("ag-claude") && !expanded.contains("ag-gemini")
                    )
                }
                if codexPosition == .last { codexCard }
            }
            .padding(14)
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
        if id != "claude", let d = service.usageData, d.weeklyPercentage < 1 {
            rooms.append(PoolRoom(icon: "claude", name: "",
                                  left: Int(((1 - max(d.sessionPercentage, d.weeklyPercentage)) * 100).rounded())))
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
        return byPrewarm ? ("▲ " + t, "Window opened by the Mac mini at \(t)")
                         : ("● " + t, "Window opened by your own use at \(t)")
    }

    // MARK: - Pool builders

    private var claudePool: QuotaPool {
        let data = service.usageData
        let aw = autowake.services["claude"]
        var opener: (mark: String, help: String)?
        if let data, data.sessionPercentage > 0, let reset = data.resetDate {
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
            needsLoginPrompt: service.errorMessage != nil,
            sessionUsed: data?.sessionPercentage,
            sessionReset: data?.resetDate,
            sessionResetText: data?.sessionResetLabel,
            sessionDetail: [data.flatMap { resetDetail($0.resetDate) }, opener?.help].compactMap { $0 }.joined(separator: "\n"),
            weeklyUsed: data?.weeklyPercentage,
            weeklyReset: data?.weeklyResetDate,
            weeklyResetText: data?.weeklyResetLabel,
            weeklyDetail: data.flatMap { resetDetail($0.weeklyResetDate) },
            dailyEnabled: aw?.enabled ?? false,
            weeklyEnabled: nil,
            pendingAt: nil,
            pendingKind: nil,
            lastDetectionAt: nil,
            openerText: opener?.mark,
            runOutETA: nil,
            weekUsedUp: (data?.weeklyPercentage ?? 0) >= 1,
            stillAvailable: stillAvailable(excluding: "claude"),
            autowake: aw,
            suggestion: habits.providers["claude"]?.suggest,
            firstUse: habits.providers["claude"]?.firstUse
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
            needsLoginPrompt: false,
            sessionUsed: g?.fiveHour?.used,
            sessionReset: g?.fiveHour?.resetDate,
            sessionResetText: g?.fiveHour?.sessionResetLabel,
            sessionDetail: [g.flatMap { resetDetail($0.fiveHour?.resetDate) }, opener?.help].compactMap { $0 }.joined(separator: "\n"),
            weeklyUsed: g?.weekly?.used,
            weeklyReset: g?.weekly?.resetDate,
            weeklyResetText: g?.weekly?.weeklyResetLabel,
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
            autowake: aw,
            suggestion: habits.providers["antigravity"]?.suggest,
            firstUse: habits.providers["antigravity"]?.firstUse
        )
    }

    // MARK: - Expanded pool details

    @ViewBuilder
    private var claudeExpandedDetails: some View {
        if let data = service.usageData {
            if data.hasSonnetData || data.hasClaudeDesignData {
                Divider().opacity(0.3).padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 7) {
                    if data.hasSonnetData {
                        PoolBarRow(
                            title: "Sonnet",
                            resetText: data.sonnetResetLabel ?? "Weekly",
                            progress: data.sonnetPercentage,
                            detail: resetDetail(data.sonnetResetDate),
                            rightNote: nil
                        )
                    }
                    if data.hasClaudeDesignData {
                        PoolBarRow(
                            title: "Design",
                            resetText: data.claudeDesignResetLabel ?? "Weekly",
                            progress: data.claudeDesignPercentage,
                            detail: resetDetail(data.claudeDesignResetDate),
                            rightNote: nil
                        )
                    }
                }
            }
            if data.hasExtraUsage {
                Divider().opacity(0.3).padding(.vertical, 2)
                PoolBarRow(
                    title: "Extra",
                    resetText: "\(Int(data.extraUsageSpent)) of \(Int(data.extraUsageLimit)) credits",
                    progress: data.extraUsagePercentage,
                    detail: nil,
                    rightNote: nil
                )
            }
            if data.hasRoutineData {
                Divider().opacity(0.3).padding(.vertical, 2)
                PoolBarRow(
                    title: "Routines",
                    resetText: "\(data.routineRunsRemaining) of \(data.routineRunsLimit) remaining",
                    progress: data.routineRunsPercentage,
                    detail: nil,
                    rightNote: "\(data.routineRunsUsed)/\(data.routineRunsLimit)"
                )
            }
            if data.rateLimitStatus == "Limited" {
                Divider().opacity(0.3).padding(.vertical, 2)
                Label("Rate limited", systemImage: "bolt.slash.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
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

    private var updateBanner: some View {
        Group {
            switch updater.updateState {
            case .none:
                EmptyView()
            case .available(let version, let downloadURL):
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.system(size: 13))
                    Text("v\(version) available")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button("Update Now") { updater.downloadUpdate(from: downloadURL) }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.blue)
                        .buttonStyle(.plain)
                    Button { updater.updateState = .none } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue.opacity(0.08))
            case .downloading(let progress):
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(.blue)
                        .font(.system(size: 13))
                    Text("Downloading… \(Int(progress * 100))%")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue.opacity(0.08))
            case .ready(let localURL):
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 13))
                    Text("Update ready")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button("Open & Install") {
                        NSWorkspace.shared.open(localURL)
                        updater.updateState = .none
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.08))
            }
        }
    }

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

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView().scaleEffect(1.3)
            Text("Loading usage data…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                service.refresh()
                agy.refresh()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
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
        let stale = lastOK.map { Date().timeIntervalSince($0) > 3600 } ?? (aw.watchLastError != nil)
        guard stale else { return nil }
        return "Mac mini quota check failing" + (lastOK.map { " since \(PoolFormatting.shortOrTime($0))" } ?? "")
    }

    @AppStorage("codexVisiblePosition") private var visiblePosition = CodexPosition.afterClaude
    @State private var showCodexOptions = CommandLine.arguments.contains("--show-codex-options")

    private var codexOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(CodexPosition.allCases.filter { $0 != .hidden }, id: \.self) { position in
                    Button {
                        visiblePosition = position
                        codexPosition = position
                        autowake.positionChanged(position)
                    } label: {
                        Text(position.label)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(position == codexPosition ? Color.teal.opacity(0.22) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }

        }.padding(.top, 10)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if let data = service.usageData {
                    Text("Updated \(data.lastUpdatedFormatted)")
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
                        .help("The Mac mini checks Antigravity quotas every 15 minutes to catch resets. Details: prewarm agy")
                }
            }

            Spacer()

            Button {
                if codexPosition != .hidden {
                    visiblePosition = codexPosition
                    codexPosition = .hidden
                    showCodexOptions = false
                } else {
                    codexPosition = visiblePosition == .hidden ? .afterClaude : visiblePosition
                }
                autowake.positionChanged(codexPosition)
            } label: {
                Label(codexPosition == .hidden ? "Show Codex" : "Hide Codex",
                      systemImage: codexPosition == .hidden ? "eye" : "eye.slash")
                    .font(.system(size: 11, weight: .medium)).fixedSize()
            }
            .buttonStyle(.plain)
            .help("The clock on the card controls daily prewarm.")
            if codexPosition != .hidden {
                Button { showCodexOptions.toggle() } label: {
                    Label("Order", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 11)).fixedSize()
                }.buttonStyle(.plain).help("Move the Codex card")
            }

            Button {
                service.refresh()
                agy.refresh()
                autowake.refresh(maxAge: 0)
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

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Quit QuotaWindow")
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
    static let quotaWindowWillShow = Notification.Name("quotaWindowWillShow")
}
