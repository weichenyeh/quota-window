import Foundation
import Combine
import WebKit

/// Reads Claude quota by running `claude -p "/usage"`, the official Claude Code command.
///
/// Verified 2027-01-01 (Claude Code 2.1.354): it reports 0 turns, 0 tokens and no API time, so reading
/// quota never starts a five-hour window. `--safe-mode` skips the user's hooks, plugins and MCP servers.
/// Claude Code owns the sign-in; QuotaWindow never sees or stores a credential.
/// Do NOT replace this with anything that sends a prompt.
final class ClaudeService: ObservableObject {
    static let shared = ClaudeService()

    @Published var usageData: UsageData?
    @Published var isLoading = false
    @Published var errorMessage: String?

    static let signInHint = "Run “claude” in Terminal and sign in, then refresh"
    private let queue = DispatchQueue(label: "ClaudeService")

    func refresh() {
        guard !Demo.on, !isLoading else { return }
        isLoading = true
        queue.async { [weak self] in
            var parsed: UsageData?
            var problem = "Claude Code not found"
            if let claude = Tools.find("claude") {
                let out = Tools.run(claude, ["-p", "/usage", "--safe-mode", "--no-session-persistence"],
                                    in: Tools.workDir, timeout: 30)
                parsed = ClaudeUsageText.parse(out.text)
                problem = out.status == -2 ? "Claude Code did not answer" : Self.signInHint
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                // Keep the last good numbers; the card marks them as old after ten minutes.
                if let parsed { self.usageData = parsed }
                self.errorMessage = parsed == nil ? problem : nil
            }
        }
    }

    /// Earlier versions signed in to claude.ai inside the app and kept the session key in plain preferences.
    /// Delete the key and that window's cookies once.
    static func removeStoredLogin(defaults: UserDefaults = .standard) {
        let keys = ["claudeSessionKey", "claudeOrgId", "migratedFromClaudeUsageMonitor"]
        guard keys.contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        keys.forEach(defaults.removeObject)
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {}
    }
}
