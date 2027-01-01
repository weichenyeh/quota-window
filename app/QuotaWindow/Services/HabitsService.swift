import Foundation
import Combine

struct ProviderHabits {
    var firstUse: [String: String]     // "weekday" / "weekend" → "HH:mm"
    var suggest: [String: String]
    var contextMedian: Int
    var over300k: Double
    var cacheHit: Double
    var cold: Int
    var coldEvents: [ColdRestart]
}

/// A turn after idling where the prompt cache had expired and the whole context was re-sent.
struct ColdRestart: Hashable {
    var at: String
    var session: String
    var idleMinutes: Int
    var tokens: Int
}

/// Runs the bundled `habits.py` (local logs only) at most once an hour and reads
/// `~/.cache/quotawindow/habits.json`.
final class HabitsService: ObservableObject {

    static let shared = HabitsService()

    @Published var providers: [String: ProviderHabits] = [:]
    @Published var generatedAt: Date?

    private let output = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/quotawindow/habits.json").path
    private var running = false

    func refresh(maxAge: TimeInterval = 3600) {
        guard !Demo.on else { return }
        load()
        let age = generatedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > maxAge, !running,
              let script = Bundle.main.path(forResource: "habits", ofType: "py") else { return }
        running = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = ["-I", script]
            proc.standardOutput = Pipe(); proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            DispatchQueue.main.async {
                self?.running = false
                self?.load()
            }
        }
    }

    func load() {
        guard let data = FileManager.default.contents(atPath: output),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        generatedAt = (json["generated_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        var result: [String: ProviderHabits] = [:]
        for (name, raw) in (json["providers"] as? [String: Any]) ?? [:] {
            guard let p = raw as? [String: Any] else { continue }
            let ctx = (p["context"] as? [String: Any]) ?? [:]
            result[name] = ProviderHabits(
                firstUse: (p["first_use"] as? [String: String]) ?? [:],
                suggest: (p["suggest"] as? [String: String]) ?? [:],
                contextMedian: (ctx["median"] as? Int) ?? 0,
                over300k: (ctx["over_300k"] as? Double) ?? 0,
                cacheHit: (p["cache_hit"] as? Double) ?? 0,
                cold: (p["cold"] as? Int) ?? 0,
                coldEvents: ((p["cold_events"] as? [[String: Any]]) ?? []).map {
                    ColdRestart(at: ($0["at"] as? String) ?? "", session: ($0["session"] as? String) ?? "",
                                idleMinutes: ($0["idle_min"] as? Int) ?? 0, tokens: ($0["tokens"] as? Int) ?? 0)
                })
        }
        providers = result
    }
}
