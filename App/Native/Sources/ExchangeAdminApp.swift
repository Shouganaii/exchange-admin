// Exchange Admin: native macOS app. One window; quitting signs out of
// Exchange Online and stops the engine.
import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var state: AppState?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)   // menus, sheets and alerts follow the theme
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { state?.shutdown() }
    }
}

@main
struct ExchangeAdminApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        Window("Exchange Admin", id: "main") {
            ContentView()
                .environmentObject(state)
                .preferredColorScheme(Theme.isLight ? .light : .dark)
                .tint(Theme.primary)
                .accentColor(Theme.primary)
                .frame(minWidth: 960, minHeight: 640)
                .task {
                    delegate.state = state
                    await state.boot()
                    #if XA_TESTING
                    TestDriver.runIfRequested(state)
                    #endif
                }
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(after: .appInfo) {
                Button("Exchange Admin Pro…") { state.showUpgrade = true }
            }
            CommandMenu("Account") {
                Button("Sign Out") { Task { await state.signOut() } }
                    .disabled(!state.status.connected)
            }
            CommandGroup(after: .sidebar) {
                Button("Home") { state.selection = .home }.keyboardShortcut("1", modifiers: .command)
                Button("Activity") { state.selection = .activity }.keyboardShortcut("2", modifiers: .command)
            }
        }
    }
}
