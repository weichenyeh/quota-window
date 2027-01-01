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
"$APP" --demo-schedule --dark --snapshot "$D/hero.png" &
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
draw(d + "/panel.png", out + "panel.png", [(1, 212, 109), (2, 240, 109), (3, 222, 140), (4, 118, 82), (5, 329, 541), (6, 355, 541)])
draw(d + "/schedule.png", out + "schedule.png", [(1, 258, 81), (2, 168, 193), (3, 230, 193), (4, 318, 462)])
draw(d + "/cards.png", out + "cards.png", [])
draw(d + "/signed-out.png", out + "signed-out.png", [])
draw(d + "/panel.menubar-dark.png", out + "menu-bar.png", [])

// The first picture of the README and of a shared link: 1280 x 640, GitHub's size for the latter.
let hero = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 640, bitsPerSample: 8, samplesPerPixel: 4,
                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: hero)
NSGraphicsContext.current?.imageInterpolation = .high
NSGradient(starting: NSColor(red: 0.09, green: 0.10, blue: 0.15, alpha: 1), ending: NSColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1))!
    .draw(in: NSRect(x: 0, y: 0, width: 1280, height: 640), angle: -60)
func text(_ s: String, _ x: CGFloat, _ top: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ white: CGFloat) {
    let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: white, alpha: 1)])
    t.draw(at: NSPoint(x: x, y: 640 - top - t.size().height))
}
NSImage(contentsOfFile: "app/QuotaWindow/Assets/AppIcon_128.png")!.draw(in: NSRect(x: 80, y: 640 - 120 - 84, width: 84, height: 84))
text("QuotaWindow", 80, 228, 64, .bold, 1)
text("Claude Code, Codex and Antigravity", 80, 322, 30, .medium, 0.88)
text("quota, side by side in the Mac menu bar", 80, 362, 30, .medium, 0.88)
let bar = NSImage(contentsOfFile: d + "/panel.menubar-dark.png")!, barSize = NSSize(width: bar.representations[0].pixelsWide, height: bar.representations[0].pixelsHigh)
let barWidth = min(560, barSize.width), barRect = NSRect(x: 80, y: 640 - 440 - barWidth * barSize.height / barSize.width, width: barWidth, height: barWidth * barSize.height / barSize.width)
NSGraphicsContext.current?.saveGraphicsState()
NSBezierPath(roundedRect: barRect, xRadius: 10, yRadius: 10).addClip(); bar.draw(in: barRect)
NSGraphicsContext.current?.restoreGraphicsState()
let panel = NSImage(contentsOfFile: d + "/hero.png")!, pr = panel.representations[0]
let h: CGFloat = 576, w = h * CGFloat(pr.pixelsWide) / CGFloat(pr.pixelsHigh), at = NSRect(x: 1280 - w - 90, y: 32, width: w, height: h)
NSGraphicsContext.current?.saveGraphicsState()
NSBezierPath(roundedRect: at, xRadius: 14, yRadius: 14).addClip(); panel.draw(in: at)
NSGraphicsContext.current?.restoreGraphicsState()
NSColor(white: 1, alpha: 0.16).setStroke(); NSBezierPath(roundedRect: at, xRadius: 14, yRadius: 14).stroke()
NSGraphicsContext.current?.flushGraphics()
try! hero.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "hero.png"))
S
swiftc -o "$D/t" "$D/main.swift" && "$D/t" "$D"
