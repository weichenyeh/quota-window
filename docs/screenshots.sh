#!/bin/bash
# Redraws every picture in the README from sample data, so no real account ever shows up in one.
# Run it after a change to the panel: ./docs/screenshots.sh
set -euo pipefail
cd "$(dirname "$0")/.."; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
(cd app && ./scripts/build.sh --no-dmg >/dev/null)
APP=app/build/QuotaWindow.app/Contents/MacOS/QuotaWindow
"$APP" --demo --dark --snapshot "$D/panel.png" &
"$APP" --demo --dark --show-cards --snapshot "$D/cards.png" &
"$APP" --demo-schedule --dark --expand claude --snapshot "$D/schedule.png" &
"$APP" --demo-signed-out --dark --snapshot "$D/signed-out.png" &
wait
cat > "$D/main.swift" <<'S'
import AppKit
// Numbered badges, in points from the top left of the picture.
func draw(_ from: String, _ to: String, _ marks: [(Int, CGFloat, CGFloat)]) {
    let src = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: from)))!
    let w = src.pixelsWide, h = src.pixelsHigh
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    for (n, x, y) in marks {
        let r = NSRect(x: x * 2 - 16, y: CGFloat(h) - y * 2 - 16, width: 32, height: 32)
        NSColor.systemYellow.setFill(); NSBezierPath(ovalIn: r).fill()
        let t = NSAttributedString(string: "\(n)", attributes: [.font: NSFont.boldSystemFont(ofSize: 21), .foregroundColor: NSColor.black])
        t.draw(at: NSPoint(x: r.midX - t.size().width / 2, y: r.midY - t.size().height / 2))
    }
    NSGraphicsContext.current?.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: to))
}
let d = CommandLine.arguments[1], out = "docs/images/"
draw(d + "/panel.png", out + "panel.png", [(1, 196, 109), (2, 240, 109), (3, 184, 140), (4, 118, 82), (5, 329, 541), (6, 355, 541)])
draw(d + "/schedule.png", out + "schedule.png", [(1, 258, 81), (2, 168, 193), (3, 230, 193), (4, 318, 462)])
draw(d + "/cards.png", out + "cards.png", [])
draw(d + "/signed-out.png", out + "signed-out.png", [])
draw(d + "/panel.menubar-dark.png", out + "menu-bar.png", [])
S
swiftc -o "$D/t" "$D/main.swift" && "$D/t" "$D"
