import SwiftUI

/// Type a time and press Return to save it. Esc or leaving the field puts the saved time back,
/// so nothing changes on the Mac mini without Return.
struct TimeField: View {
    let label: String
    let saved: String?
    var busy = false                 // a command for this service is in flight
    let save: (String) -> Void
    @State private var text = ""
    @State private var sent: String?  // shown until the Mac mini answers, then the real time takes over
    @FocusState private var focused: Bool

    private var valid: Bool { TimeEntry.parse(text) != nil }
    private var changed: Bool { focused && valid && TimeEntry.parse(text) != saved }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 62, alignment: .leading)
            TextField("", text: $text, prompt: Text("--:--"))
                .textFieldStyle(.plain)
                .labelsHidden()
                .accessibilityLabel(label)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .frame(width: 58, height: 23)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(!focused ? Color.primary.opacity(0.16) : valid ? Color.accentColor : Color.orange,
                                  lineWidth: focused ? 1.5 : 1))
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand { focused = false }
            if changed {
                Text("Return to save").font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else if focused && !valid {
                Text("HH:MM").font(.system(size: 10.5)).foregroundStyle(.orange)
            }
        }
        .onAppear { text = saved ?? "" }
        .onChange(of: saved) { new in sent = nil; if !focused { text = new ?? "" } }
        .onChange(of: busy) { now in if !now { sent = nil; if !focused { text = saved ?? "" } } }
        .onChange(of: focused) { now in if !now { text = sent ?? saved ?? "" } }
    }

    private func submit() {
        guard let t = TimeEntry.parse(text) else { return }
        if t != saved { sent = t; save(t) }
        text = t
        focused = false
    }
}
