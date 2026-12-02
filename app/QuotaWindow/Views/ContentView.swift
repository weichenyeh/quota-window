import SwiftUI

struct ContentView: View {
    @EnvironmentObject var service: ClaudeAPIService

    @EnvironmentObject var updater: UpdateService

    @EnvironmentObject var agy: AntigravityService

    @EnvironmentObject var autowake: AutowakeService

    @EnvironmentObject var agySessions: AgySessionService

    @EnvironmentObject var habits: HabitsService

    @AppStorage("panelLayout") private var layoutRaw = PanelLayout.tabs.rawValue
    @State private var tab = "overview"
    @State private var expanded: Set<String> = []

    private var layout: PanelLayout { PanelLayout(rawValue: layoutRaw) ?? .tabs }

    private var refreshIntervalLabel: String {
        let interval = UserDefaults.standard.double(forKey: "refreshInterval")
        let secs = interval > 0 ? interval : 120
        if secs < 60 { return "\(Int(secs))s" }
        let mins = Int(secs / 60)
        return "\(mins)m"
    }

    var body: some View {
        ZStack {
            // Frosted-glass base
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
                footer
            }
        }
        .frame(width: 320)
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

    private func planBadge(_ plan: String) -> some View {
        Text(plan.uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(planColor(plan))
            .clipShape(Capsule())
    }

    private func planColor(_ plan: String) -> Color {
        switch plan.lowercased() {
        case "pro":  return .green
        case "max":  return .purple
        case "team": return .blue
        default:     return .gray
        }
    }

    // MARK: - Main scrollable area

    private var scrollableContent: some View {
        VStack(spacing: 16) {
            if service.isLoading && service.usageData == nil {
                loadingView
            } else if let msg = service.errorMessage, service.usageData == nil {
                errorView(msg)
            } else {
                if let data = service.usageData, data.isStale {
                    staleBanner
                }
                switch layout {
                case .cards:
                    tipsSection
                    barsSection
                    antigravitySection
                case .tabs:
                    tabsLayout
                case .expand:
                    expandLayout
                }
            }
        }
        .padding(16)
    }

    // MARK: - Update banner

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
                        .foregroundStyle(.primary)
                    Spacer()
                    Button("Update Now") {
                        updater.downloadUpdate(from: downloadURL)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.blue)
                    .buttonStyle(.plain)

                    Button {
                        updater.updateState = .none
                    } label: {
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
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Downloading… \(Int(progress * 100))%")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color.primary.opacity(0.10))
                                    .frame(height: 3)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color.blue)
                                    .frame(width: geo.size.width * CGFloat(progress), height: 3)
                            }
                        }
                        .frame(height: 3)
                    }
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
                        .foregroundStyle(.primary)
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

    // MARK: - Stale data banner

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

    // MARK: - Loading / error states

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .scaleEffect(1.3)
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
            Button("Try Again") { service.refresh() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: - Tips section

    private var tipsSection: some View {
        Group {
            if let tips = service.usageData?.currentTips, !tips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                        TipRowView(tip: tip)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: - Bars section

    private var barsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardTitle("Claude", icon: "claude")

            if let data = service.usageData {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    VStack(spacing: 0) {
                        // Current session bar
                        usageBarRow(
                            title: "Current session",
                            resetLabel: data.sessionResetLabel,
                            used: data.sessionUsed,
                            limit: data.sessionLimit,
                            progress: data.sessionPercentage,
                            detail: resetDetail(data.resetDate)
                        )

                        Divider()
                            .opacity(0.3)
                            .padding(.vertical, 14)

                        // Weekly limits section
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Weekly limits")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)

                            usageBarRow(
                                title: "All models",
                                resetLabel: data.weeklyResetLabel,
                                used: data.messagesUsed,
                                limit: data.messagesLimit,
                                progress: data.weeklyPercentage,
                                detail: resetDetail(data.weeklyResetDate)
                            )

                            if data.hasSonnetData {
                                usageBarRow(
                                    title: "Sonnet",
                                    resetLabel: data.sonnetResetLabel,
                                    used: Int((data.sonnetPercentage * 100).rounded()),
                                    limit: 100,
                                    progress: data.sonnetPercentage
                                )
                            }

                            if data.hasClaudeDesignData {
                                usageBarRow(
                                    title: "Claude Design",
                                    resetLabel: data.claudeDesignResetLabel,
                                    used: Int((data.claudeDesignPercentage * 100).rounded()),
                                    limit: 100,
                                    progress: data.claudeDesignPercentage
                                )
                            }
                        }

                        if data.hasExtraUsage {
                            Divider()
                                .opacity(0.3)
                                .padding(.vertical, 14)

                            VStack(alignment: .leading, spacing: 10) {
                                Text("Extra usage")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)

                                extraUsageRow(data: data)
                            }
                        }

                        if data.hasRoutineData {
                            Divider()
                                .opacity(0.3)
                                .padding(.vertical, 14)

                            VStack(alignment: .leading, spacing: 10) {
                                Text("Daily routine runs")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)

                                routineRunsRow(data: data)
                            }
                        }
                    }
                }
            }
            Divider().opacity(0.3).padding(.vertical, 14)
            PrewarmControl(service: "claude", suggestion: habits.providers["claude"]?.suggest)
            Divider().opacity(0.3).padding(.vertical, 14)
            PatternsBlock(habits: habits.providers["claude"])
        }
        .padding(14)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            service.isLoading
                ? AnyView(
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                  )
                : AnyView(EmptyView())
        )
    }

    // MARK: - Antigravity section (same card and rows as Claude)

    private var antigravitySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardTitle("Antigravity", icon: "antigravity")

            // 1 · Quota windows, per model group
            if let usage = agy.usage {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(usage.groups.enumerated()), id: \.offset) { index, group in
                            if index > 0 {
                                Divider().opacity(0.3).padding(.vertical, 14)
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(group.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let opener = openerLabel(group) {
                                        Text(opener).font(.system(size: 10)).foregroundStyle(.tertiary)
                                    }
                                }
                                if let w = group.fiveHour {
                                    usageBarRow(title: "Current session", resetLabel: w.sessionResetLabel,
                                                used: Int((w.used * 100).rounded()), limit: 100, progress: w.used,
                                                detail: resetDetail(w.resetDate))
                                    if let eta = agy.runOut(for: group) {
                                        Label("At this pace it runs out at \(hhmm(eta))", systemImage: "gauge.with.needle")
                                            .font(.system(size: 11)).foregroundStyle(.orange)
                                    }
                                }
                                if let w = group.weekly {
                                    usageBarRow(title: "Weekly", resetLabel: w.weeklyResetLabel,
                                                used: Int((w.used * 100).rounded()), limit: 100, progress: w.used,
                                                detail: resetDetail(w.resetDate))
                                }
                            }
                        }
                    }
                }
            } else if let msg = agy.errorMessage {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Loading…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            // 2 · Sessions: context size and prompt cache (hidden when nothing is open)
            if !agySessions.sessions.isEmpty {
                Divider().opacity(0.3).padding(.vertical, 14)
                agySessionsBlock
            }

            // 3 · Prewarm
            Divider().opacity(0.3).padding(.vertical, 14)
            let prewarm = autowake.services["antigravity"]
            PrewarmControl(service: "antigravity", suggestion: habits.providers["antigravity"]?.suggest)
            if let models = prewarm?.models, !models.isEmpty {
                Text("Warms with " + models.sorted { $0.key > $1.key }.map { $0.value }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
            }

            // 4 · Model list (one line unless it changed in the last 7 days)
            if let p = prewarm, p.catalogCount != nil {
                Divider().opacity(0.3).padding(.vertical, 14)
                modelListBlock(p)
            }

            // 5 · Patterns over the last week
            Divider().opacity(0.3).padding(.vertical, 14)
            PatternsBlock(habits: habits.providers["antigravity"])
        }
        .padding(14)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            agy.isLoading
                ? AnyView(
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                  )
                : AnyView(EmptyView())
        )
    }

    /// Who opened the running window: the Mac mini prewarm, or someone by hand.
    private func openerLabel(_ group: AntigravityGroup) -> String? {
        guard let five = group.fiveHour, five.used > 0, let reset = five.resetDate else { return nil }
        let start = reset.addingTimeInterval(-5 * 3600)
        let byPrewarm = autowake.services["antigravity"]?.opened(windowStart: start) ?? false
        return (byPrewarm ? "Opened by prewarm " : "Opened by hand ") + hhmm(start)
    }

    private var agySessionsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sessions").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(agySessions.sessions) { s in
                        HStack(spacing: 8) {
                            Text(s.project).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer()
                            if let ctxLabel = s.contextLabel {
                                Text(ctxLabel)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(s.isLarge ? .orange : .secondary)
                                    .help(s.isLarge ? "Over 300k tokens per turn: consider /compact or a new session"
                                                    : "Prompt size of the latest turn")
                            }
                            if let hit = s.cacheHit {
                                Text("\(Int((hit * 100).rounded()))% cached")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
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

    private func modelListBlock(_ p: AutowakeStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Model list").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            let recent = p.catalogChangedAt.map { Date().timeIntervalSince($0) < 7 * 86400 } ?? false
            if recent, let when = p.catalogChangedAt {
                Text("Changed \(shortDate(when))").font(.system(size: 12))
                ForEach(p.catalogRemoved, id: \.self) { Text("− \($0)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.orange) }
                ForEach(p.catalogAdded, id: \.self) { Text("+ \($0)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.green) }
            } else {
                let since = p.catalogChangedAt ?? p.catalogCheckedAt
                Text("\(p.catalogCount ?? 0) models · " + (p.catalogChangedAt == nil
                     ? "watching since \(since.map(shortDate) ?? "now")"
                     : "unchanged since \(since.map(shortDate) ?? "")"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hhmm(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d) }
    private func shortDate(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "M/d HH:mm"; return f.string(from: d) }

    private func usageBarRow(
        title: String,
        resetLabel: String?,
        used: Int,
        limit: Int,
        progress: Double,
        detail: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    if let label = resetLabel {
                        Text(label)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else if limit == 0 {
                        Text("No data")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                if limit > 0 {
                    Text("\(Int(progress * 100))% used")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            if limit > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.10))
                            .frame(height: 8)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(barColor(for: progress))
                            .frame(width: max(8, geo.size.width * CGFloat(progress)), height: 8)
                            .animation(.spring(response: 0.7, dampingFraction: 0.8), value: progress)
                    }
                }
                .frame(height: 8)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 8)
            }
        }
        .modifier(HoverDetail(detail: detail))
    }

    private func extraUsageRow(data: UsageData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Monthly spend")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text("\(Int(data.extraUsageSpent)) of \(Int(data.extraUsageLimit)) credits")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(data.extraUsagePercentage * 100))% used")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 8)

                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor(for: data.extraUsagePercentage))
                        .frame(width: max(8, geo.size.width * CGFloat(data.extraUsagePercentage)), height: 8)
                        .animation(.spring(response: 0.7, dampingFraction: 0.8), value: data.extraUsagePercentage)
                }
            }
            .frame(height: 8)
        }
    }

    private func routineRunsRow(data: UsageData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Runs today")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    Text("\(data.routineRunsRemaining) of \(data.routineRunsLimit) remaining")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(data.routineRunsUsed)/\(data.routineRunsLimit)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 8)

                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor(for: data.routineRunsPercentage))
                        .frame(width: max(4, geo.size.width * CGFloat(data.routineRunsPercentage)), height: 8)
                        .animation(.spring(response: 0.7, dampingFraction: 0.8), value: data.routineRunsPercentage)
                }
            }
            .frame(height: 8)
        }
    }

    private func barColor(for progress: Double) -> Color {
        switch progress {
        case 0.8...: return .red
        case 0.5...: return .orange
        default:     return .green
        }
    }

    // MARK: - Rate limit card

    private func rateLimitCard(_ data: UsageData) -> some View {
        HStack(spacing: 8) {
            Image(systemName: data.rateLimitStatus == "Limited" ? "bolt.slash.fill" : "bolt.fill")
                .foregroundStyle(data.rateLimitStatus == "Limited" ? .orange : .green)
                .font(.system(size: 13))
            Text("Rate limit")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(data.rateLimitStatus)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(data.rateLimitStatus == "Limited" ? .orange : .primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if let data = service.usageData {
                    Text("Updated \(data.lastUpdatedFormatted)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else {
                    Text("Not yet updated")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Text("Refreshes every \(refreshIntervalLabel)  ·  Right-click icon to change")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.primary.opacity(0.25))
            }

            Spacer()

            Button {
                service.refresh()
                agy.refresh()
                autowake.refresh(maxAge: 0)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(service.isLoading ? .degrees(360) : .zero)
                    .animation(
                        service.isLoading
                            ? .linear(duration: 1).repeatForever(autoreverses: false)
                            : .default,
                        value: service.isLoading
                    )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Refresh")
            .disabled(service.isLoading)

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

    // MARK: - Layouts A and B

    private var summaries: [ProviderSummary] {
        var list: [ProviderSummary] = []
        let c = service.usageData
        list.append(ProviderSummary(
            id: "claude", name: "Claude",
            session: c.map { $0.sessionPercentage }, weekly: c.map { $0.weeklyPercentage },
            resetText: c?.sessionResetLabel, note: nil,
            autowake: autowake.services["claude"]))
        let g = agy.usage?.busiestGroup
        list.append(ProviderSummary(
            id: "antigravity", name: "Antigravity",
            session: g?.fiveHour?.used, weekly: g?.weekly?.used,
            resetText: g?.fiveHour?.sessionResetLabel,
            note: g.map { $0.name.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
                                 .replacingOccurrences(of: " Models", with: "") },
            autowake: autowake.services["antigravity"]))
        return list
    }

    private var tabsLayout: some View {
        VStack(spacing: 12) {
            // Drawn in SwiftUI (not NSSegmentedControl) so it matches the cards and renders in snapshots.
            HStack(spacing: 2) {
                ForEach([("overview", "Overview", nil), ("claude", "Claude", "claude"),
                         ("antigravity", "Antigravity", "antigravity")] as [(String, String, String?)],
                        id: \.0) { key, label, icon in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { tab = key }
                    } label: {
                        HStack(spacing: 4) {
                            if let icon, let img = ProviderIcon.brand(icon) {
                                Image(nsImage: img).resizable().frame(width: 11, height: 11)
                            }
                            Text(label).font(.system(size: 11, weight: tab == key ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(tab == key ? Color.primary.opacity(0.10) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))

            switch tab {
            case "claude":      barsSection
            case "antigravity": antigravitySection
            default:
                ForEach(summaries) { s in
                    CompactRow(summary: s)
                        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { tab = s.id } }
                }
            }
        }
    }

    private var expandLayout: some View {
        VStack(spacing: 10) {
            ForEach(summaries) { s in
                VStack(spacing: 8) {
                    CompactRow(summary: s, expanded: expanded.contains(s.id))
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if expanded.contains(s.id) { expanded.remove(s.id) } else { expanded.insert(s.id) }
                            }
                        }
                    if expanded.contains(s.id) {
                        if s.id == "claude" { barsSection } else { antigravitySection }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func cardTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            if let img = ProviderIcon.brand(icon) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .padding(.bottom, 14)
    }

    /// Exact reset moment, shown on hover.
    private func resetDetail(_ date: Date?) -> String? {
        guard let date else { return nil }
        let f = DateFormatter()
        f.dateFormat = "EEE M/d HH:mm"
        return "Resets at \(f.string(from: date))"
    }

}

/// Hover highlight plus a tooltip with the exact numbers behind a row.
private struct HoverDetail: ViewModifier {
    let detail: String?
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0))
            )
            .padding(.horizontal, -6)
            .onHover { hovering = $0 }
            .help(detail ?? "")
    }
}
