import AppKit
import SwiftUI
import Combine
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var loginWindowController: LoginWindowController?
    private var refreshTimer: Timer?
    private var updateCheckTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    private let service       = ClaudeAPIService.shared
    private let notifications = NotificationService.shared
    private let updater       = UpdateService.shared
    private let agy           = AntigravityService.shared
    private let autowake      = AutowakeService.shared
    private let agySessions   = AgySessionService.shared
    private let habits        = HabitsService.shared
    private var sessionTimer: Timer?
    private var latestClaude: UsageData?

    private var usageHistory: [(date: Date, pct: Double)] = []

    // MARK: - Refresh interval (persisted in UserDefaults)

    private var refreshInterval: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: "refreshInterval")
            return stored > 0 ? stored : 120
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "refreshInterval")
            restartTimer()
        }
    }

    // MARK: - Application lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        migrateFromClaudeUsageMonitor()

        notifications.requestPermission()
        setupStatusItem()
        setupPopover()
        observeService()
        startApp()
        runSnapshotIfRequested()
        // Upstream update check disabled: this is a personal fork, and installing
        // the upstream DMG would overwrite it.
    }

    // MARK: - Settings carried over from the old bundle ID

    /// The app was renamed from ClaudeUsageMonitor (com.yourname.ClaudeUsageMonitor);
    /// copy the claude.ai login and preferences once so nobody has to sign in again.
    private func migrateFromClaudeUsageMonitor() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedFromClaudeUsageMonitor"),
              let old = UserDefaults(suiteName: "com.yourname.ClaudeUsageMonitor") else { return }
        for key in ["claudeSessionKey", "claudeOrgId", "refreshInterval"]
        where defaults.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: "migratedFromClaudeUsageMonitor")
    }

    // MARK: - Status bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.action = #selector(handleClick(_:))
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon(data: nil)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func updateIcon(data: UsageData?) {
        latestClaude = data
        guard let button = statusItem.button else { return }

        let isStale = data?.isStale ?? false

        // Each number sits next to its provider's logo, in the order of the cards; hidden cards stay out.
        var items: [MenuBarLabel.Item] = []
        let layout = CardLayout.shared
        for id in layout.visible {
            switch id {
            case "claude":
                if let label = data?.menuBarLabel, !label.isEmpty {
                    items.append(.init(icon: "claude", text: isStale ? "⚠ \(label)" : label))
                }
            case "codex":
                items.append(codexItem)
            default:
                // Both Antigravity pools share one logo, placed where the first of them sits.
                guard let u = agy.usage, id == layout.visible.first(where: { $0.hasPrefix("ag-") }) else { continue }
                let parts: [String] = layout.visible.compactMap { pool in
                    guard pool.hasPrefix("ag-"),
                          let grp = u.group(named: pool == "ag-gemini" ? "Gemini Models" : "Claude and GPT models") else { return nil }
                    let letter = pool == "ag-gemini" ? "G" : "C"
                    // A pool whose week is used up shows "–", so it reads as "no quota" rather than vanishing.
                    if grp.weekUsedUp { return "\(letter) –" }
                    return grp.fiveHour.map { "\(letter) \(Int(($0.used * 100).rounded()))%" }
                }
                if !parts.isEmpty { items.append(.init(icon: "antigravity", text: parts.joined(separator: " · "))) }
            }
        }
        if let img = MenuBarLabel.image(for: items) {
            button.image = img
        } else if let path = Bundle.main.path(forResource: "MenuBarIcon", ofType: "png"),
                  let img = NSImage(contentsOfFile: path) {
            img.size = NSSize(width: 16, height: 16)
            button.image = img
        }
        button.title = ""
        button.toolTip = menuBarTooltip(claude: data)
        UsageExport.write(claude: data, codex: autowake.codex)
    }

    private var codexItem: MenuBarLabel.Item {
        guard let u = autowake.codex, !u.stale, let used = u.usedPercent,
              (u.resetsAt ?? 0) > Date().timeIntervalSince1970 else { return .init(icon: "codex", text: "–") }
        return .init(icon: "codex", text: String(Int(used.rounded())) + "%")
    }

    /// Hover text: what each number in the menu bar means, in full.
    private func menuBarTooltip(claude data: UsageData?) -> String {
        func line(_ name: String, _ session: Double, _ reset: String?, _ weekly: Double) -> String {
            "\(name) — session \(Int((session * 100).rounded()))%" + (reset.map { " (\($0.lowercased()))" } ?? "")
                + " · weekly \(Int((weekly * 100).rounded()))%"
        }
        var lines: [String] = CardLayout.shared.visible.compactMap { id in
            switch id {
            case "claude":
                return data.map { line("Claude", $0.sessionPercentage, $0.sessionResetLabel, $0.weeklyPercentage) }
            case "codex":
                return "Codex — session " + codexItem.text + " · Mac mini"
            default:
                return agy.usage?.group(named: id == "ag-gemini" ? "Gemini Models" : "Claude and GPT models").map {
                    line("Antigravity \($0.name)", $0.fiveHour?.used ?? 0, $0.fiveHour?.sessionResetLabel, $0.weekly?.used ?? 0)
                }
            }
        }
        if let d = data { lines.append("Updated \(d.lastUpdatedFormatted)\(d.isStale ? " · stale" : "")") }
        return lines.isEmpty ? "AI Usage" : lines.joined(separator: "\n")
    }

    // MARK: - Right-click context menu

    private func showContextMenu() {
        guard let button = statusItem.button else { return }

        let menu = NSMenu()

        // Current usage info
        if let data = service.usageData {
            let pctStr = "\(Int(data.usagePercentage * 100))%"
            let usageItem = NSMenuItem(
                title: "\(data.primaryUsed)/\(data.primaryLimit)  (\(pctStr))",
                action: nil,
                keyEquivalent: ""
            )
            usageItem.isEnabled = false
            menu.addItem(usageItem)

            if data.resetDate != nil {
                let resetItem = NSMenuItem(
                    title: "Resets in \(data.timeUntilReset)",
                    action: nil,
                    keyEquivalent: ""
                )
                resetItem.isEnabled = false
                menu.addItem(resetItem)
            }

            if data.isStale {
                let staleItem = NSMenuItem(title: "⚠  Data may be stale", action: nil, keyEquivalent: "")
                staleItem.isEnabled = false
                menu.addItem(staleItem)
            }
        } else {
            let noDataItem = NSMenuItem(title: "No data yet", action: nil, keyEquivalent: "")
            noDataItem.isEnabled = false
            menu.addItem(noDataItem)
        }

        menu.addItem(.separator())

        // Refresh interval submenu
        let intervalItem = NSMenuItem(title: "Refresh Interval", action: nil, keyEquivalent: "")
        let intervalMenu  = NSMenu()
        let options: [(String, TimeInterval)] = [
            ("30 seconds", 30),
            ("1 minute",   60),
            ("2 minutes",  120),
            ("5 minutes",  300),
            ("10 minutes", 600),
        ]
        for (label, interval) in options {
            let item = NSMenuItem(title: label, action: #selector(setRefreshInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = interval
            item.state = abs(refreshInterval - interval) < 1 ? .on : .off
            intervalMenu.addItem(item)
        }
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(
            title: "Quit",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))

        // Pop up below the status bar button
        let origin = NSPoint(x: 0, y: button.bounds.height + 4)
        menu.popUp(positioning: nil, at: origin, in: button)
    }

    @objc private func setRefreshInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        refreshInterval = interval
    }

    @objc private func refreshNow() {
        autowake.refresh(maxAge: 0)
        service.refresh()
        agy.refresh()
    }

    // MARK: - Popover

    private func setupPopover() {
        let rootView = ContentView()
            .environmentObject(service)
            .environmentObject(updater)
            .environmentObject(agy)
            .environmentObject(autowake)
            .environmentObject(agySessions)
            .environmentObject(habits)
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.view.wantsLayer = true
        hostingController.sizingOptions = [.preferredContentSize]   // grow with the Antigravity card

        popover = NSPopover()
        popover.behavior              = .transient
        popover.animates              = true
        popover.contentViewController = hostingController
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            let age = service.usageData.map { Date().timeIntervalSince($0.lastUpdated) } ?? 999
            if age > 30 { service.refresh() }
            let agyAge = agy.usage.map { Date().timeIntervalSince($0.lastUpdated) } ?? 999
            if agyAge > 30 { agy.refresh() }
            autowake.refresh()
            agySessions.refresh()
            NotificationCenter.default.post(name: .quotaWindowWillShow, object: nil)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Combine observers

    private func observeService() {
        // objectWillChange fires before the new layout is in place, hence the hop to the next run loop.
        CardLayout.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateIcon(data: self.latestClaude)
                self.autowake.refreshCodex()
            }
            .store(in: &cancellables)
        service.$usageData
            .receive(on: DispatchQueue.main)
            .sink { [weak self] data in
                guard let self else { return }
                guard let data = data else {
                    self.updateIcon(data: nil)
                    return
                }
                // Detect session reset (pct dropped) → clear history
                if data.sessionPercentage < (self.usageHistory.last?.pct ?? 0) - 0.01 {
                    self.usageHistory.removeAll()
                }
                // Append current point, keep last 10
                self.usageHistory.append((date: Date(), pct: data.sessionPercentage))
                if self.usageHistory.count > 10 { self.usageHistory.removeFirst() }

                // Enrich a local copy — never write back to service.usageData
                var enriched = data
                enriched.usageHistory = self.usageHistory
                self.updateIcon(data: enriched)
                self.notifications.checkAndNotify(data: enriched)
            }
            .store(in: &cancellables)

        autowake.$codex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateIcon(data: self.latestClaude)
            }.store(in: &cancellables)

        agy.$usage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async { self.updateIcon(data: self.latestClaude) }
            }
            .store(in: &cancellables)

        service.$needsLogin
            .receive(on: DispatchQueue.main)
            .filter { $0 }
            .sink { [weak self] _ in self?.presentLoginWindow() }
            .store(in: &cancellables)
    }

    // MARK: - Startup + refresh timer

    private func startApp() {
        service.initialLoad()
        agy.refresh()
        autowake.refresh()
        agySessions.refresh()
        habits.refresh()
        // Session state is a local file read; keep it fresh enough for the cache countdown.
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.agySessions.refresh()
        }
        restartTimer()
    }

    private func restartTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            self?.service.refresh()
            self?.agy.refresh()
            self?.autowake.refresh()
            self?.habits.refresh()
        }
    }

    // MARK: - Update check

    private func scheduleUpdateChecks() {
        updater.checkForUpdates()
        updateCheckTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.updater.checkForUpdates()
        }
    }

    // MARK: - Snapshot harness (verification only)

    /// `ClaudeUsageMonitor --snapshot <png>`: waits for data, renders the popover
    /// content and the menu bar title to files, then quits. Lets changes be checked
    /// without clicking the menu bar.
    private func runSnapshotIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let out = URL(fileURLWithPath: args[i + 1])
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self else { return }
            ContentView.renderWithoutScroll = true
            if let j = args.firstIndex(of: "--expand"), j + 1 < args.count {
                ContentView.initiallyExpanded = Set(args[j + 1].split(separator: ",").map(String.init))
            }
            let view = ContentView()
                .environmentObject(self.service)
                .environmentObject(self.updater)
                .environmentObject(self.agy)
                .environmentObject(self.autowake)
                .environmentObject(self.agySessions)
                .environmentObject(self.habits)
                .background(Color(nsColor: .windowBackgroundColor))
            // A real window kept off screen: ImageRenderer cannot draw text fields and switches.
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            if args.contains("--dark") { window.appearance = NSAppearance(named: .darkAqua) }
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            window.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out)
            }
            try? (self.statusItem.button?.toolTip ?? "").write(
                to: out.deletingPathExtension().appendingPathExtension("tooltip.txt"),
                atomically: true, encoding: .utf8)
            // Menu bar item as it looks on a light and a dark bar.
            if let icon = self.statusItem.button?.image {
                for (suffix, bg, fg) in [("menubar-light", NSColor.white, NSColor.black),
                                         ("menubar-dark", NSColor(white: 0.15, alpha: 1), NSColor.white)] {
                    let scale: CGFloat = 3
                    let size = NSSize(width: icon.size.width * scale + 24, height: icon.size.height * scale + 12)
                    let img = NSImage(size: size, flipped: false) { rect in
                        bg.setFill(); rect.fill()
                        let tinted = NSImage(size: icon.size, flipped: false) { r in
                            icon.draw(in: r); fg.set(); r.fill(using: .sourceAtop); return true
                        }
                        tinted.draw(in: NSRect(x: 12, y: 6, width: icon.size.width * scale, height: icon.size.height * scale))
                        return true
                    }
                    if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                       let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: out.deletingPathExtension().appendingPathExtension("\(suffix).png"))
                    }
                }
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: - Login window

    private func presentLoginWindow() {
        if loginWindowController == nil {
            let controller = LoginWindowController()
            controller.onLoginSuccess = { [weak self] in
                DispatchQueue.main.async {
                    self?.loginWindowController?.close()
                    self?.loginWindowController = nil
                    self?.service.needsLogin = false
                    self?.service.refresh()
                }
            }
            loginWindowController = controller
        }
        loginWindowController?.showWindow(nil)
        loginWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
