import AppKit
import SwiftUI

@main
struct FaroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The menu bar item is AppKit (a native NSMenu, owned by the
        // delegate); the Sites and Settings windows are SwiftUI so they get
        // the system sidebar, toolbar and form styles.
        Window("Sites", id: "sites") {
            SitesView()
                .environmentObject(AppModel.shared.store)
                .environmentObject(AppModel.shared.ignoreStore)
        }
        .defaultSize(width: 860, height: 600)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView()
                .environmentObject(AppModel.shared.loginItem)
                .environmentObject(AppModel.shared.store)
        }
    }
}

/// The stores, shared by the menu and the Sites window.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let ignoreStore: IgnoreStore
    let store: PortsStore
    let loginItem = LoginItem()

    private init() {
        ignoreStore = IgnoreStore()
        store = PortsStore(ignoreStore: ignoreStore)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusMenu: StatusMenuController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched from a Claude Code session, the app inherits its variables
        // and would pass them to everything it opens, so a server restarted
        // or an editor opened from the menu would look like Claude's.
        unsetenv("CLAUDECODE")
        unsetenv("CLAUDE_PID")

        Notifier.shared.register()

        let model = AppModel.shared
        statusMenu = StatusMenuController(store: model.store, ignoreStore: model.ignoreStore, loginItem: model.loginItem)
    }

    /// A menu bar app: closing the Sites window must not quit it. SwiftUI
    /// quits single-window apps by default when their last window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening the app again (Spotlight, Finder) shows the Sites window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowOpener.openSites() }
        return false
    }
}
