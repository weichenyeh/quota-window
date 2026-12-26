import AppKit

/// Provider logos bundled from CodexBar (MIT).
enum ProviderIcon {
    /// Monochrome logo for the menu bar ("claude", "antigravity").
    static func mono(_ id: String) -> NSImage? {
        if id == "codex" { return NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "Codex") }
        guard let url = Bundle.main.url(forResource: "ProviderIcon-\(id)", withExtension: "svg") else { return nil }
        return NSImage(contentsOf: url)
    }

    /// Brand-coloured logo for card headers.
    static func brand(_ id: String) -> NSImage? {
        for ext in ["svg", "png"] {
            if let url = Bundle.main.url(forResource: "Brand-ProviderIcon-\(id)", withExtension: ext),
               let img = NSImage(contentsOf: url) { return img }
        }
        return nil
    }
}

/// Draws "<logo> 48% | 8%  <logo> 48%" as one template image, so the system tints it
/// for light and dark menu bars and each number sits next to the logo it belongs to.
enum MenuBarLabel {
    struct Item {
        var icon: String     // provider id
        var text: String
    }

    static func image(for items: [Item]) -> NSImage? {
        guard !items.isEmpty else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small) + 1, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let iconSize: CGFloat = 14, iconGap: CGFloat = 3, itemGap: CGFloat = 9, height: CGFloat = 18

        let texts = items.map { NSAttributedString(string: $0.text, attributes: attrs) }
        let width = zip(items, texts).reduce(CGFloat(0)) { sum, pair in
            sum + iconSize + iconGap + ceil(pair.1.size().width)
        } + itemGap * CGFloat(items.count - 1)

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (item, text) in zip(items, texts) {
                if let icon = ProviderIcon.mono(item.icon) {
                    icon.draw(in: NSRect(x: x, y: (height - iconSize) / 2, width: iconSize, height: iconSize))
                }
                x += iconSize + iconGap
                let size = text.size()
                text.draw(at: NSPoint(x: x, y: (height - size.height) / 2))
                x += ceil(size.width) + itemGap
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
