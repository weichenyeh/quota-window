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
                let resent = h.coldEvents.reduce(0) { $0 + $1.tokens }
                line("arrow.triangle.2.circlepath",
                     "\(Int((h.cacheHit * 100).rounded()))% from cache · "
                        + (h.cold == 0 ? "no cold restarts"
                           : "\(h.cold) cold restart\(h.cold == 1 ? "" : "s"), \(resent / 1000)k re-sent"),
                     warn: h.cold > 0,
                     help: "A cold restart is coming back to a conversation after the cache has expired (about 5 minutes): the whole conversation is sent again at full price.")
                if !h.coldEvents.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(h.coldEvents, id: \.self) { e in
                            HStack(spacing: 6) {
                                Text(e.at).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                                    .frame(width: 70, alignment: .leading)
                                Text(e.session).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 4)
                                Text("away \(e.idleMinutes) min · \(e.tokens / 1000)k").foregroundStyle(.tertiary)
                            }
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        }
                        let nearMiss = h.coldEvents.filter { $0.idleMinutes <= 10 }.count
                        if nearMiss > 0 {
                            Text("\(nearMiss == h.coldEvents.count ? "All" : "\(nearMiss) of \(h.coldEvents.count)") came back within 10 min; the cache lasts 5.")
                                .font(.system(size: 10)).foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.leading, 20)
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
