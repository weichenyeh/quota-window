import Foundation
import Combine

/// Order and visibility of the cards, shared by the panel and the menu bar item.
/// Hiding a card never changes its prewarm schedule.
final class CardLayout: ObservableObject {
    static let shared = CardLayout(defaults: demoDefaults ?? .standard)
    /// The demo starts from the default layout and leaves the real one alone.
    private static var demoDefaults: UserDefaults? {
        let name = "io.github.weichenyeh.QuotaWindow.demo"
        guard CommandLine.arguments.contains(where: { $0.hasPrefix("--demo") }), let d = UserDefaults(suiteName: name) else { return nil }
        d.removePersistentDomain(forName: name)
        return d
    }
    static let all = ["claude", "codex", "ag-gemini", "ag-claude"]

    @Published private(set) var order: [String]
    @Published private(set) var hidden: Set<String>
    /// Cards whose tool isn't installed; found at launch, never saved.
    @Published var missing: Set<String> = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.stringArray(forKey: "cardOrder") {
            order = saved.filter(Self.all.contains) + Self.all.filter { !saved.contains($0) }
            hidden = Set(defaults.stringArray(forKey: "cardHidden") ?? [])
        } else {
            // Carried over from the Codex-only setting this replaces.
            let old = defaults.string(forKey: "codexPosition")
            let rest = Self.all.filter { $0 != "codex" }
            order = old == "first" ? ["codex"] + rest : old == "last" ? rest + ["codex"] : Self.all
            hidden = old == "hidden" ? ["codex"] : []
        }
    }

    var visible: [String] { order.filter(isVisible) }
    func isVisible(_ id: String) -> Bool { !hidden.contains(id) && !missing.contains(id) }

    func setVisible(_ id: String, _ on: Bool) {
        if on { hidden.remove(id) } else { hidden.insert(id) }
        save()
    }

    func move(_ id: String, to index: Int) {
        guard let from = order.firstIndex(of: id), order.indices.contains(index), from != index else { return }
        order.remove(at: from)
        order.insert(id, at: index)
        save()
    }

    private func save() {
        defaults.set(order, forKey: "cardOrder")
        defaults.set(Array(hidden), forKey: "cardHidden")
    }
}

/// "16:10", "1610", "9:05", "905" and "9" all name a time; anything else is nil.
enum TimeEntry {
    static func parse(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "：", with: ":")
        guard t.allSatisfy({ $0 == ":" || ("0"..."9").contains($0) }) else { return nil }
        let h: Int?, m: Int?
        if t.contains(":") {
            let p = t.split(separator: ":", omittingEmptySubsequences: false)
            guard p.count == 2, (1...2).contains(p[0].count), p[1].count == 2 else { return nil }
            (h, m) = (Int(p[0]), Int(p[1]))
        } else if (1...2).contains(t.count) {
            (h, m) = (Int(t), 0)
        } else if (3...4).contains(t.count) {
            (h, m) = (Int(t.dropLast(2)), Int(t.suffix(2)))
        } else { return nil }
        guard let h, let m, (0...23).contains(h), (0...59).contains(m) else { return nil }
        return String(format: "%02d:%02d", h, m)
    }
}
