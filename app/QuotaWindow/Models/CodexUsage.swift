import Foundation

/// Current usage and, where prewarm is installed, what the last daily request did to the reset time.
struct CodexUsage: Decodable {
    let dailyTime: String?
    let enabled: Bool
    let loaded: Bool
    let readAt: Date
    let usedPercent: Double?
    let weeklyUsedPercent: Double?
    let resetsAt: Double?
    let weeklyResetsAt: Double?
    let lastTime: Date?
    let outcome: String?
    let comparison: String?
    let before: Double?
    let after: Double?
    let confirm: Double?
    let error: String?

    static func decode(_ output: String) -> CodexUsage? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Self.self, from: Data(output.utf8))
    }

    var stale: Bool { Date().timeIntervalSince(readAt) > 15 * 60 }
    var currentMatch: Bool {
        guard comparison == "aligned", let after, let resetsAt else { return false }
        return abs(after - resetsAt) <= 1 && Date(timeIntervalSince1970: resetsAt) > Date()
    }
}
