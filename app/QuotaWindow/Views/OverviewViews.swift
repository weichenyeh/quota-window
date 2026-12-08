import SwiftUI

/// "Last 7 days" inside a pool's expanded card: why the quota drains as fast as it does.
struct PatternsBlock: View {
    let habits: ProviderHabits?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Last 7 days").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            if let h = habits {
                let over = Int((h.over300k * 100).rounded())
                line("text.bubble",
                     "About \(h.contextMedian / 1000)k tokens sent per turn · \(over)% over 300k",
                     warn: h.over300k > 0.3,
                     help: "Every turn re-sends the whole conversation, so this is what drains the quota. /compact or a new session shrinks it.")
                line("arrow.triangle.2.circlepath",
                     "\(Int((h.cacheHit * 100).rounded()))% read from cache · " + (h.cold == 0 ? "no cold restarts" : "\(h.cold) cold restart\(h.cold == 1 ? "" : "s")"),
                     warn: h.cold > 0,
                     help: "A cold restart is a turn after idling past the cache lifetime: the whole conversation is sent again at full price.")
                ForEach(h.coldEvents, id: \.self) { e in
                    Text("\(e.at) · \(e.session) · idle \(e.idleMinutes) min · re-read \(e.tokens / 1000)k tokens")
                        .font(.system(size: 10.5)).foregroundStyle(.orange).padding(.leading, 20)
                }
            } else {
                Text("Not enough history yet").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ symbol: String, _ text: String, warn: Bool, help: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 14)
            Text(text).font(.system(size: 11)).foregroundStyle(warn ? Color.orange : Color.secondary)
        }
        .help(help)
    }
}
