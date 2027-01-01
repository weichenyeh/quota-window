import SwiftUI

/// Order and visibility for every card, shown in place of the cards.
struct CardSettings: View {
    @ObservedObject var layout = CardLayout.shared
    @State private var dragging: String?
    @State private var startIndex = 0
    @State private var offset: CGFloat = 0
    private let rowHeight: CGFloat = 40

    static func name(_ id: String) -> (icon: String, title: String) {
        switch id {
        case "claude": return ("claude", "Claude")
        case "codex": return ("codex", "Codex")
        case "ag-gemini": return ("antigravity", "Antigravity › Gemini")
        default: return ("antigravity", "Antigravity › Claude")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(layout.order, id: \.self) { id in
                row(id)
                    .offset(y: dragging == id ? offset : 0)
                    .zIndex(dragging == id ? 1 : 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func row(_ id: String) -> some View {
        let n = Self.name(id)
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 22, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(drag(id))
                .help("Drag to reorder")
            if let img = ProviderIcon.brand(n.icon) {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: 14, height: 14)
            }
            Text(n.title).font(.system(size: 12.5, weight: .medium))
            Spacer()
            if layout.missing.contains(id) { Text("Not installed").font(.system(size: 11)).foregroundStyle(.tertiary) }
            Toggle("", isOn: Binding(get: { layout.isVisible(id) }, set: { layout.setVisible(id, $0) }))
                .disabled(layout.missing.contains(id))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .help("Hiding a card does not change its daily prewarm")
        }
        .frame(height: rowHeight)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(dragging == id ? 0.08 : 0)))
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Move up") { shift(id, -1) }
        .accessibilityAction(named: "Move down") { shift(id, 1) }
    }

    private func shift(_ id: String, _ by: Int) {
        if let i = layout.order.firstIndex(of: id) { layout.move(id, to: i + by) }
    }

    private func drag(_ id: String) -> some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { g in
                if dragging != id { dragging = id; startIndex = layout.order.firstIndex(of: id) ?? 0 }
                let target = min(max(startIndex + Int((g.translation.height / rowHeight).rounded()), 0), layout.order.count - 1)
                layout.move(id, to: target)
                // The row now sits at `target`, so draw only the distance left to the pointer.
                offset = g.translation.height - CGFloat(target - startIndex) * rowHeight
            }
            .onEnded { _ in dragging = nil; offset = 0 }
    }
}
