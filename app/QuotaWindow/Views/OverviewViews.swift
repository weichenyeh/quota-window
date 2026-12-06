import SwiftUI

/// "Patterns · 7 days" inside a pool's expanded card: what the last week says and what to do about it.
struct PatternsBlock: View {
    let habits: ProviderHabits?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Patterns · 7 days").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            if let h = habits {
                row("First use", "weekdays \(h.firstUse["weekday"] ?? "–") · weekends \(h.firstUse["weekend"] ?? "–")")
                row("Prewarm at", "weekdays \(h.suggest["weekday"] ?? "–") · weekends \(h.suggest["weekend"] ?? "–")",
                    help: "Four hours before your usual first use, so the first window resets about an hour into your session and you get a fresh one for the rest.")
                row("Context", "median \(h.contextMedian / 1000)k · \(Int((h.over300k * 100).rounded()))% of turns over 300k",
                    warn: h.over300k > 0.3,
                    help: "Prompt size per turn. Every turn re-sends the whole context, so this is what drains the quota; /compact or a new session shrinks it.")
                row("Cache", "\(Int((h.cacheHit * 100).rounded()))% read from cache · \(h.cold == 0 ? "no cold restarts" : "\(h.cold) cold restart\(h.cold == 1 ? "" : "s")")",
                    help: "A cold restart is a turn after idling past the cache lifetime: the whole context is sent again at full price.")
                ForEach(h.coldEvents, id: \.self) { e in
                    Text("\(e.at) · \(e.session) · idle \(e.idleMinutes) min · re-read \(e.tokens / 1000)k tokens")
                        .font(.system(size: 10.5)).foregroundStyle(.orange).padding(.leading, 72)
                }
            } else {
                Text("Not enough history yet").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String, warn: Bool = false, help: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 66, alignment: .leading)
            Text(value).font(.system(size: 11)).foregroundStyle(warn ? Color.orange : Color.secondary)
        }
        .help(help ?? "")
    }
}
