#!/usr/bin/swift
// Draws the QuotaWindow icon: a rounded "window" frame with a stretch of it lit,
// i.e. a time window rolling along. Writes AppIcon.iconset → AppIcon.icns and the
// 64px header icon. Run from the repo root: swift scripts/make_quota_icon.swift
import AppKit

func draw(size: Int, background: Bool) -> NSImage {
    let s = CGFloat(size)
    return NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        if background {
            let bg = CGPath(roundedRect: CGRect(x: 0, y: 0, width: s, height: s),
                            cornerWidth: s * 0.22, cornerHeight: s * 0.22, transform: nil)
            ctx.addPath(bg); ctx.clip()
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [CGColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1),
                                           CGColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1)] as CFArray,
                                  locations: [0, 1])!
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
        }
        // The window frame
        let inset = s * 0.22, line = s * 0.075
        let frame = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let path = CGPath(roundedRect: frame, cornerWidth: s * 0.12, cornerHeight: s * 0.12, transform: nil)
        ctx.setLineWidth(line); ctx.setLineCap(.round)
        ctx.addPath(path); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.28)); ctx.strokePath()
        // The lit stretch: about 40% of the perimeter, starting top-left going clockwise
        let perimeter = 2 * (frame.width + frame.height)
        ctx.addPath(path)
        ctx.setLineDash(phase: -perimeter * 0.70, lengths: [perimeter * 0.40, perimeter])
        ctx.setStrokeColor(CGColor(red: 0.98, green: 0.55, blue: 0.20, alpha: 1)); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // Two bars inside: session and weekly
        let barW = frame.width * 0.56, barH = s * 0.05, x = frame.midX - barW / 2
        for (i, fill) in [0.62, 0.25].enumerated() {
            let y = frame.midY + (i == 0 ? barH * 0.9 : -barH * 1.9)
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.18))
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: barW, height: barH),
                               cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil)); ctx.fillPath()
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.92))
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: barW * fill, height: barH),
                               cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil)); ctx.fillPath()
        }
        return true
    }
}

func png(_ img: NSImage) -> Data {
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    return rep.representation(using: .png, properties: [:])!
}

let assets = URL(fileURLWithPath: "ClaudeUsageMonitor/Assets")
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(draw(size: base, background: true)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! png(draw(size: base * 2, background: true)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", assets.appendingPathComponent("AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
try! png(draw(size: 64, background: true)).write(to: assets.appendingPathComponent("MenuBarIcon.png"))
try! png(draw(size: 128, background: true)).write(to: assets.appendingPathComponent("AppIcon_128.png"))
print("icon written")
