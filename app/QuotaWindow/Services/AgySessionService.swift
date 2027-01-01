import Foundation
import Combine

/// An Antigravity CLI session the user is (or was just) working in.
struct AgySession: Identifiable {
    enum State { case running, waiting, cold }

    var id: String
    var project: String
    var state: State
    var coldAt: Date?          // when the prompt cache goes cold (waiting only)
    var finishedAt: Date?
    var context: Int?          // prompt tokens of the latest turn (input + cache read)
    var cacheHit: Double?      // share of that prompt read from cache

    var contextLabel: String? {
        guard let c = context else { return nil }
        return c >= 1000 ? "\(c / 1000)k" : "\(c)"
    }
    /// Above this the session is worth compacting or restarting (see 7-day habits: median ~230k).
    var isLarge: Bool { (context ?? 0) > 300_000 }
}

/// Reads the same state file the `agy-cache` hook writes for SwiftBar
/// (`/tmp/agy-cache-state.json`) and applies the same rules: cache cold 5 min after a
/// turn ends, hidden after 15 min idle, a "running" entry older than 20 min is stale.
/// Context size and cache hit come from the session's local transcript.
final class AgySessionService: ObservableObject {

    static let shared = AgySessionService()

    @Published var sessions: [AgySession] = []

    private let stateFile = "/tmp/agy-cache-state.json"
    private let brain = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity-cli/brain").path

    func refresh() {
        guard !Demo.on else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let list = self.load()
            DispatchQueue.main.async { self.sessions = list }
        }
    }

    private func load() -> [AgySession] {
        guard let data = FileManager.default.contents(atPath: stateFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["sessions"] as? [String: Any] else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [AgySession] = []
        for (cid, raw) in entries {
            guard let e = raw as? [String: Any] else { continue }
            let updated = (e["updated_at"] as? Double) ?? 0
            let finished = (e["finished_at"] as? Double) ?? updated
            let coldAt = (e["cold_at"] as? Double) ?? finished + 300
            let state: AgySession.State
            switch e["state"] as? String {
            case "running":
                guard now - updated <= 1200 else { continue }
                state = .running
            case "waiting":
                if coldAt > now { state = .waiting }
                else if now - finished <= 900 { state = .cold }
                else { continue }
            default: continue
            }
            let (ctx, hit) = latestTurn(cid)
            out.append(AgySession(id: cid, project: (e["project"] as? String) ?? "?", state: state,
                                  coldAt: Date(timeIntervalSince1970: coldAt),
                                  finishedAt: Date(timeIntervalSince1970: finished),
                                  context: ctx, cacheHit: hit))
        }
        return out.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    /// Prompt size and cache share of the last model turn, read from the transcript's tail.
    private func latestTurn(_ cid: String) -> (Int?, Double?) {
        let path = "\(brain)/\(cid)/.system_generated/logs/transcript.jsonl"
        guard let fh = FileHandle(forReadingAtPath: path) else { return (nil, nil) }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        guard let tail = try? fh.readToEnd(), let text = String(data: tail, encoding: .utf8) else { return (nil, nil) }
        for line in text.split(separator: "\n").reversed() {
            guard line.contains("\"PLANNER_RESPONSE\""), line.contains("input_tokens"),
                  let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            func int(_ k: String) -> Int {
                if let n = d[k] as? Int { return n }
                if let s = d[k] as? String { return Int(s) ?? 0 }
                return 0
            }
            let input = int("input_tokens"), read = int("cache_read_tokens")
            let total = input + read
            guard total > 0 else { continue }
            return (total, Double(read) / Double(total))
        }
        return (nil, nil)
    }
}
