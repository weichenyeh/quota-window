import SwiftUI

@main
struct QuotaWindowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        if CommandLine.arguments.contains("--report") { Report.printAll(); exit(0) }   // before anything appears
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
