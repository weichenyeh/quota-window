#!/bin/bash
# Parses real `claude -p "/usage"` output, and the shapes it takes when a window hasn't started or nobody is signed in.
set -euo pipefail
cd "$(dirname "$0")/.."; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cat > "$D/main.swift" <<'S'
import Foundation
func expect(_ ok: Bool, _ what: String) { if !ok { print("FAIL " + what); exit(1) } }
func file(_ n: String) -> String { try! String(contentsOfFile: "tests/fixtures/" + n, encoding: .utf8) }
func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
let now = at("2027-01-01T10:40:00+08:00")
let u = ClaudeUsageText.parse(file("claude-usage.txt"), now: now)!
expect(u.session == 0.10 && u.week == 0.34, "shares")
expect(u.sessionReset == at("2027-01-01T12:00:00+08:00"), "session reset")
expect(u.weekReset == at("2027-01-05T00:00:00+08:00"), "week reset")
expect(u.menuBarLabel == "10% | 34%", "menu bar")
expect(ClaudeUsageText.parse(file("claude-usage-signed-out.txt"), now: now) == nil, "signed out is not 0%")
expect(ClaudeUsageText.parse("", now: now) == nil, "empty")
let idle = ClaudeUsageText.parse("Current session: 0% used\nCurrent week (all models): 100% used · resets 3:30pm (America/New_York)\nCurrent week (Sonnet only): 7% used · resets Jan 2 at 9am (UTC)", now: now)!
expect(idle.session == 0 && idle.sessionReset == nil, "window not started")
expect(idle.week == 1 && idle.weekReset == at("2027-01-01T15:30:00-05:00"), "time without a date, other zone")
expect(idle.sonnet == 0.07 && idle.sonnetReset == at("2027-01-02T09:00:00Z"), "Sonnet")
let eve = ClaudeUsageText.parse("Current week (all models): 5% used · resets Jan 3 at 12am (UTC)", now: at("2026-12-31T20:00:00Z"))!
expect(eve.session == nil && eve.weekReset == at("2027-01-03T00:00:00Z"), "reset in the next year")
// One wording for every card. Noon Friday in the Mac's own time zone; a reset on the same weekday is a week ahead.
var day = DateComponents(); day.year = 2027; day.month = 1; day.day = 1; day.hour = 12
let noon = Calendar.current.date(from: day)!
func after(_ h: Double) -> String { ResetText.label(noon.addingTimeInterval(h * 3600), now: noon)! }
expect(after(1.7) == "Resets 13:42 · 1h 42m", "today: " + after(1.7))
expect(after(0.25) == "Resets 12:15 · 15m" && after(0.005) == "Resets 12:00 · now", "under an hour")
expect(after(13) == "Resets Sat 01:00 · 13h 0m", "after midnight: " + after(13))
expect(after(165) == "Resets Fri 09:00 · 6d 21h", "same weekday, next week: " + after(165))
expect(ResetText.label(nil) == nil, "not started")
print("OK")
S
swiftc -o "$D/t" app/QuotaWindow/Models/UsageData.swift app/QuotaWindow/Models/ClaudeUsageText.swift "$D/main.swift" && "$D/t"
