import Foundation

/// Finds the official command line tools. Apps started from Finder don't inherit the shell PATH, so the order is:
/// 1. a path the user set (`defaults write io.github.weichenyeh.QuotaWindow claudePath /path/to/claude`),
/// 2. the one the login shell would run, so the app and Terminal always use the same copy,
/// 3. the usual install folders, 4. the copy inside a desktop app.
/// The order follows CodexBar's BinaryLocator (MIT).
enum Tools {
    private static let names = ["claude", "codex", "agy"]
    private static var found: [String: String] = [:]
    private static var fromShell: [String: String]?
    private static let lock = NSLock()

    /// May ask the login shell, which can take a second: call it off the main thread.
    static func find(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let path = found[name], usable(path) { return path }
        if let set = UserDefaults.standard.string(forKey: name + "Path") { return usable(set) ? set : nil }
        if fromShell == nil { fromShell = askShell() }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local"].map { "\($0)/\(name)" }
        let inApps = ["codex": ["/Applications/ChatGPT.app/Contents/Resources/codex", "/Applications/Codex.app/Contents/Resources/codex"],
                      "agy": ["/Applications/Gemini.app/Contents/Helpers/agy"]][name] ?? []
        found[name] = ([fromShell?[name]].compactMap { $0 } + usual + inApps).first(where: usable)
        return found[name]
    }

    /// Look again on the next `find`: a tool may have been installed or moved since.
    static func forget() {
        lock.lock(); defer { lock.unlock() }
        found = [:]; fromShell = nil
    }

    private static func usable(_ path: String) -> Bool { FileManager.default.isExecutableFile(atPath: path) }

    private static func askShell() -> [String: String] {
        let own = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let shell = ["/zsh", "/bash"].contains(where: own.hasSuffix) && usable(own) ? own : "/bin/zsh"
        let script = names.map { "printf '\\n__QW__\($0)=%s\\n' \"$(command -v \($0))\"" }.joined(separator: "; ")
        var paths: [String: String] = [:]
        for line in run(shell, ["-lic", script], timeout: 8).text.split(separator: "\n") where line.hasPrefix("__QW__") {
            let pair = line.dropFirst(6).split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2, pair[1].hasPrefix("/") else { continue }   // an alias or function is not a file
            // fnm hands each shell a temporary folder; keep the real one behind it.
            let dir = URL(fileURLWithPath: pair[1]).deletingLastPathComponent().resolvingSymlinksInPath()
            paths[pair[0]] = dir.appendingPathComponent(pair[0]).path
        }
        return paths
    }

    /// Runs a tool and returns what it printed, with its error messages when `errors` is set.
    /// `status` is -1 when it could not start and -2 on timeout.
    static func run(_ tool: String, _ args: [String], in dir: URL? = nil, env: [String: String] = [:],
                    timeout: TimeInterval, errors: Bool = false) -> (text: String, status: Int32) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tool)
        proc.arguments = args
        if let dir { proc.currentDirectoryURL = dir }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = URL(fileURLWithPath: tool).deletingLastPathComponent().path
            + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        proc.environment = environment.merging(env) { $1 }
        let out = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = out
        proc.standardError = errors ? out : FileHandle.nullDevice
        do { try proc.run() } catch { return ("", -1) }
        let stop = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let timedOut = proc.terminationReason == .uncaughtSignal
        stop.cancel()
        return (timedOut ? "" : String(data: data, encoding: .utf8) ?? "", timedOut ? -2 : proc.terminationStatus)
    }

    /// An empty folder, so a tool never picks up a project's hooks or instructions.
    static var workDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QuotaWindow/work", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
