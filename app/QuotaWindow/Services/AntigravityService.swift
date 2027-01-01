import Foundation
import Combine

/// Reads Antigravity quota by running `agy -p /usage`.
///
/// Verified 2026-12-01 (agy 1.5.21): this calls only `loadCodeAssist` and
/// `fetchAvailableModels`, never `generateContent`, creates no conversation and
/// fires no hooks — so reading quota never starts a five-hour window.
/// Do NOT replace this with anything that sends a prompt.
final class AntigravityService: ObservableObject {

    static let shared = AntigravityService()

    @Published var usage: AntigravityUsage?
    @Published var isLoading = false
    @Published var errorMessage: String?

    /// Five-hour usage samples per group within the current window, for the pace estimate.
    private var samples: [String: [(Date, Double)]] = [:]

    /// When the group's five-hour window runs out at the recent pace (last ~45 min),
    /// or nil if usage isn't rising or it won't run out before the reset.
    func runOut(for group: AntigravityGroup) -> Date? {
        guard let w = group.fiveHour, let reset = w.resetDate,
              let pts = samples[group.name], let first = pts.first, let last = pts.last,
              last.0.timeIntervalSince(first.0) > 10 * 60, last.1 > first.1 else { return nil }
        let rate = (last.1 - first.1) / last.0.timeIntervalSince(first.0)   // used per second
        let eta = last.0.addingTimeInterval((1 - last.1) / rate)
        return eta < reset ? eta : nil
    }

    private func record(_ usage: AntigravityUsage) {
        for g in usage.groups {
            guard let w = g.fiveHour else { continue }
            var pts = samples[g.name] ?? []
            if let lastUsed = pts.last?.1, w.used < lastUsed - 0.01 { pts.removeAll() }   // window reset
            pts.append((usage.lastUpdated, w.used))
            pts.removeAll { usage.lastUpdated.timeIntervalSince($0.0) > 45 * 60 }
            samples[g.name] = pts
        }
    }

    private let queue = DispatchQueue(label: "AntigravityService")

    func refresh() {
        guard !Demo.on, !isLoading else { return }
        isLoading = true
        queue.async { [weak self] in
            var text = ""
            var failure: String? = "Antigravity CLI not found"
            if let agy = Tools.find("agy") {
                // agy normally finishes in ~2.5 s; give up after 30 s.
                let out = Tools.run(agy, ["-p", "/usage"], in: Tools.workDir, timeout: 30)
                text = out.text
                failure = out.status == -2 ? "Antigravity CLI did not answer" : nil
            }

            let parsed = AntigravityUsage.parse(text)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if let parsed {
                    self.record(parsed)
                    self.usage = parsed
                    self.errorMessage = nil
                } else {
                    self.errorMessage = failure ?? "Run `agy` in Terminal and sign in, then refresh"
                }
            }
        }
    }
}
