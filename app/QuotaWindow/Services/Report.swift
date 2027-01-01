import Foundation

/// `QuotaWindow --report`, used by `./install.sh --report`: asks each tool once, the way the cards do, and prints
/// what someone needs to find a problem from afar. No usage numbers; what a tool printed is shown only when it
/// couldn't be read, with the home folder and email addresses replaced.
enum Report {
    static func printAll() {
        let server = UserDefaults.standard.string(forKey: "serverHost") ?? "local"
        print("App: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")\(server == "local" ? "" : ", with an always-on Mac")")
        check("Claude Code", "claude", ["-p", "/usage", "--safe-mode", "--no-session-persistence"]) { ClaudeUsageText.parse($0) != nil }
        if server == "local" { codex() } else { print("Codex: read by the always-on Mac") }
        check("Antigravity", "agy", ["-p", "/usage"]) { AntigravityUsage.parse($0) != nil }
    }

    private static func check(_ name: String, _ tool: String, _ args: [String], reads: (String) -> Bool) {
        guard let path = Tools.find(tool) else { return print("\(name): not found") }
        show(name, path, Tools.run(path, args, in: Tools.workDir, timeout: 30, errors: true), reads: reads)
    }

    private static func codex() {
        guard let path = Tools.find("codex") else { return print("Codex: not found") }
        let (text, status) = AutowakeService.shared.readCodexCard()
        show("Codex", path, (text, status)) { CodexUsage.decode($0).map { $0.error == nil } ?? false }
    }

    private static func show(_ name: String, _ path: String, _ out: (text: String, status: Int32), reads: (String) -> Bool) {
        let version = Tools.run(path, ["--version"], in: Tools.workDir, timeout: 10).text.split(separator: "\n").first ?? "?"
        let result = out.status == -2 ? "no answer in time" : reads(out.text) ? "quota read" : "quota NOT read, exit \(out.status)"
        print("\(name): \(result) · \(version) · \(clean(path))")
        guard result.hasPrefix("quota NOT") else { return }
        for line in clean(out.text).split(separator: "\n").prefix(8) { print("    | \(line.prefix(200))") }
    }

    static func clean(_ text: String, home: String = NSHomeDirectory()) -> String {
        text.replacingOccurrences(of: home, with: "~")
            .replacingOccurrences(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+"#, with: "<email>", options: .regularExpression)
    }
}
