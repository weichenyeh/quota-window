#!/bin/bash
# Types into the real time field in an off-screen window: Return saves once, Esc and bad input save nothing.
set -euo pipefail
cd "$(dirname "$0")/.."; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cat > "$D/main.swift" <<'S'
import AppKit
import SwiftUI
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
var saves: [String] = []
final class Server: ObservableObject { @Published var saved = "16:00"; @Published var busy = false }
struct Harness: View { @ObservedObject var s: Server; var body: some View { TimeField(label: "Weekdays", saved: s.saved, busy: s.busy) { saves.append($0); s.busy = true }.frame(width: 300, height: 60) } }
let server = Server(), host = NSHostingView(rootView: Harness(s: server))
let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 60), styleMask: .titled, backing: .buffered, defer: false)
win.contentView = host; win.orderBack(nil)
func spin(_ t: Double = 0.25) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
func find(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
func fail(_ s: String) -> Never { print("FAIL " + s, saves); exit(1) }
spin(0.5)
guard let f = find(host) else { fail("no field") }
func type(_ s: String, then sel: Selector) -> String {
    win.makeFirstResponder(f); spin()
    guard let e = f.currentEditor() as? NSTextView else { fail("no editor") }
    e.selectAll(nil); e.insertText(s, replacementRange: e.selectedRange()); spin()
    e.doCommand(by: sel); spin()
    return f.stringValue
}
if f.stringValue != "16:00" { fail("starts with the saved time") }
if type("1610", then: #selector(NSResponder.insertNewline(_:))) != "16:10" || saves != ["16:10"] { fail("Return saves " + f.stringValue) }
server.busy = false; spin(); if f.stringValue != "16:00" { fail("a refused change goes back: " + f.stringValue) }
_ = type("2599", then: #selector(NSResponder.insertNewline(_:))); if saves.count != 1 { fail("bad time is not saved") }
if type("0800", then: #selector(NSResponder.cancelOperation(_:))) != "16:00" || saves.count != 1 { fail("Esc puts the saved time back: " + f.stringValue) }
print("OK")
S
swiftc -o "$D/t" app/QuotaWindow/Models/CardLayout.swift app/QuotaWindow/Views/TimeField.swift "$D/main.swift" && "$D/t"
