import SwiftUI

@main
struct StewardApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store = LaunchdStore()

    var body: some Scene {
        Window("Steward", id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 900, minHeight: 520)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Agent…") { store.isCreatingAgent = true }
                    .keyboardShortcut("n")
            }
            CommandGroup(after: .toolbar) {
                Button("Reload") { Task { await store.reload() } }
                    .keyboardShortcut("r")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Steward is a tool you open, use and close.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
