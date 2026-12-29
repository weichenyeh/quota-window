#!/bin/bash
# Card order, visibility and time entry: compiled together with the model file and run once.
set -euo pipefail
cd "$(dirname "$0")/.."; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cat > "$D/main.swift" <<'S'
import Foundation
func expect(_ ok: Bool, _ what: String) { if !ok { print("FAIL " + what); exit(1) } }
for (a, b) in [("16:10", "16:10"), ("1610", "16:10"), ("905", "09:05"), ("9", "09:00"), ("9:05", "09:05"), ("16：10", "16:10"), (" 0000 ", "00:00")] { expect(TimeEntry.parse(a) == b, a) }
for a in ["", "24:00", "1660", "16:1", "abc", "1:2:3", "16:10:00", "-1", "12345", "+9"] { expect(TimeEntry.parse(a) == nil, "rejects " + a) }
let suite = "qw.test.\(UUID().uuidString)", d = UserDefaults(suiteName: suite)!
defer { d.removePersistentDomain(forName: suite) }
expect(CardLayout(defaults: d).order == CardLayout.all, "default order")
d.set("last", forKey: "codexPosition"); expect(CardLayout(defaults: d).order.last == "codex", "keeps the old Codex position")
d.set("hidden", forKey: "codexPosition"); expect(CardLayout(defaults: d).visible.count == 3, "keeps the old hidden Codex")
let l = CardLayout(defaults: d); l.setVisible("codex", true); l.move("ag-claude", to: 0); l.setVisible("claude", false); l.move("codex", to: 9)
let again = CardLayout(defaults: d); expect(again.order == ["ag-claude", "claude", "codex", "ag-gemini"] && again.visible == ["ag-claude", "codex", "ag-gemini"], "saved layout \(again.order)")
print("OK")
S
swiftc -o "$D/t" app/QuotaWindow/Models/CardLayout.swift "$D/main.swift" && "$D/t"
