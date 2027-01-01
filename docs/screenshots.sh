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
func box(_ x0: CGFloat, _ x1: CGFloat, _ top: CGFloat, _ color: NSColor, _ label: String) {
    let r = NSRect(x: x0 + 2, y: 640 - top - 34, width: x1 - x0 - 4, height: 34), p = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
    color.withAlphaComponent(0.30).setFill(); p.fill(); color.setStroke(); p.lineWidth = 1.5; p.stroke()
    text(label, x0 + 12, top + 7, 16, .semibold, 1)
}
func rule(_ x: CGFloat, _ top: CGFloat, _ bottom: CGFloat, _ color: NSColor, _ dash: [CGFloat] = []) {
    let l = NSBezierPath(); l.move(to: NSPoint(x: x, y: 640 - top)); l.line(to: NSPoint(x: x, y: 640 - bottom)); l.lineWidth = 2
    if !dash.isEmpty { l.setLineDash(dash, count: dash.count, phase: 0) }
    color.setStroke(); l.stroke()
}
NSImage(contentsOfFile: "app/QuotaWindow/Assets/AppIcon_128.png")!.draw(in: NSRect(x: 72, y: 640 - 48 - 60, width: 60, height: 60))
text("QuotaWindow", 148, 52, 42, .bold, 1)
text("Every quota in your menu bar.", 72, 136, 42, .bold, 1)
text("A reset while you work.", 72, 188, 42, .bold, 1)
text("For Claude Code, Codex and Antigravity", 72, 252, 23, .medium, 0.72)
let bar = NSImage(contentsOfFile: d + "/panel.menubar-dark.png")!, br = bar.representations[0]
let bw: CGFloat = 400, bh = bw * CGFloat(br.pixelsHigh) / CGFloat(br.pixelsWide), barRect = NSRect(x: 72, y: 640 - 300 - bh, width: bw, height: bh)
NSGraphicsContext.current?.saveGraphicsState()
NSBezierPath(roundedRect: barRect, xRadius: 8, yRadius: 8).addClip(); bar.draw(in: barRect)
NSGraphicsContext.current?.restoreGraphicsState()
// The same worked example as prewarm.en.svg: a window lasts 2.5 hours of work, which starts at 16:00.
func x(_ hour: CGFloat) -> CGFloat { 216 + (hour - 12) * 60 }
let green = NSColor(red: 0.20, green: 0.80, blue: 0.40, alpha: 1), red = NSColor(red: 0.95, green: 0.35, blue: 0.33, alpha: 1), blue = NSColor(red: 0.40, green: 0.66, blue: 1, alpha: 1)
text("Work starts 16:00", x(16) - 66, 374, 16, .semibold, 0.9); rule(x(16), 398, 560, NSColor(white: 1, alpha: 0.55))
text("Without", 72, 406, 20, .semibold, 0.72); text("2.5 h of work", 72, 432, 16, .medium, 0.72)
box(x(16), x(18.5), 410, green, "In use"); box(x(18.5), x(21), 410, red, "Used up")
text("Prewarm", 72, 482, 20, .bold, 1); text("3.5 h of work", 72, 508, 16, .semibold, 1)
let wait = NSBezierPath(); wait.move(to: NSPoint(x: x(12) + 8, y: 640 - 503)); wait.line(to: NSPoint(x: x(16) - 4, y: 640 - 503)); wait.lineWidth = 2.5
wait.setLineDash([3, 6], count: 2, phase: 0); blue.setStroke(); wait.stroke()
blue.setFill(); NSBezierPath(ovalIn: NSRect(x: x(12) - 4, y: 640 - 509, width: 12, height: 12)).fill()
text("One message at 12:00", x(12) - 4, 528, 16, .semibold, 0.9)
text("Example: one window lasts 2.5 h of work", 72, 580, 14, .regular, 0.6)
box(x(16), x(17), 486, green, ""); box(x(17), x(19.5), 486, green, "In use again"); box(x(19.5), x(21), 486, red, "Used up")
rule(x(17), 480, 528, blue); text("Reset 17:00", x(17) - 2, 532, 16, .semibold, 0.9)
rule(x(21), 404, 450, blue); text("Reset 21:00", x(21) - 90, 450, 16, .semibold, 0.9)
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
