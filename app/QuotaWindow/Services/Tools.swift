import Foundation

/// Finds the official command line tools. Apps started from Finder don't inherit the shell PATH,
/// so look in the usual folders first and ask the login shell only for what is left
/// (Claude Code installed with npm under nvm or fnm, for example).
enum Tools {
    private static var found: [String: String] = [:]
    private static let lock = NSLock()

    /// Slow the first time a tool is missing from the usual folders: call it off the main thread.
    static func find(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let path = found[name], FileManager.default.isExecutableFile(atPath: path) { return path }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local"].map { "\($0)/\(name)" }
        let path = usual.first { FileManager.default.isExecutableFile(atPath: $0) } ?? askShell(name)
        found[name] = path
        return path
    }

    private static func askShell(_ name: String) -> String? {
        let out = run("/bin/zsh", ["-lic", "printf '\\n__QW__%s\\n' \"$(command -v \(name))\""], timeout: 8).text
        guard let line = out.split(separator: "\n").last(where: { $0.hasPrefix("__QW__/") }) else { return nil }
        let url = URL(fileURLWithPath: String(line.dropFirst(6)))
        // fnm hands each shell a temporary folder; keep the real one behind it.
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(name).path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// Runs a tool and returns what it printed. `status` is -1 when it could not start and -2 on timeout.
    static func run(_ tool: String, _ args: [String], in dir: URL? = nil, env: [String: String] = [:],
                    timeout: TimeInterval) -> (text: String, status: Int32) {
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
        proc.standardError = FileHandle.nullDevice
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
