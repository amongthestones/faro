import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains(PhonePage.argument) {
            PhonePage.run()
        }
        if CommandLine.arguments.contains(PhonePage.turnOnArgument) {
            do {
                try PhonePageSwitch.turnOn()
                print("Phone page on: https://\(Tailnet.status()?.name ?? "this Mac"):\(PhonePageSwitch.publicPort)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        FaroApp.main()
    }
}

struct FaroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Faro", id: WindowOpener.sitesID) {
            SitesView()
                .environmentObject(AppModel.shared.store)
                .environmentObject(AppModel.shared.ignoreStore)
                .environmentObject(AppModel.shared.phonePage)
        }
        .defaultSize(width: 860, height: 600)
        .commands {
            ServersCommands(store: AppModel.shared.store)
            HelpCommands()
        }

        Settings {
            SettingsView()
                .environmentObject(AppModel.shared.loginItem)
                .environmentObject(AppModel.shared.phonePage)
                .environmentObject(AppModel.shared.store)
        }
    }
}

/// Actions on every server at once. Actions on one server are in the
/// window's toolbar and the sidebar's context menu.
private struct ServersCommands: Commands {
    @ObservedObject var store: PortsStore

    var body: some Commands {
        CommandMenu("Servers") {
            Button("Stop All") { store.stopAll() }
                .disabled(store.listeners.isEmpty)
            Button("Stop Claude Leftovers") { store.stopLeftovers() }
                .disabled(store.leftovers.isEmpty)
        }
    }
}

private struct HelpCommands: Commands {
    @AppStorage(WelcomeView.seenKey) private var hasSeenWelcome = false

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("How Faro Works") { hasSeenWelcome = false }
        }
    }
}

/// The stores, shared by the window, the menus and Settings.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let ignoreStore: IgnoreStore
    let store: PortsStore
    let loginItem = LoginItem()
    let phonePage = PhonePageSwitch()

    private init() {
        ignoreStore = IgnoreStore()
        store = PortsStore(ignoreStore: ignoreStore)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched from a Claude Code session, the app inherits its variables
        // and would pass them to everything it opens, so a server restarted
        // or an editor opened from Faro would look like Claude's.
        unsetenv("CLAUDECODE")
        unsetenv("CLAUDE_PID")

        Notifier.shared.register()
    }

    /// Closing the window quits; the servers keep running without Faro.
    /// While a start or build is in progress it stays, to post the result.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppModel.shared.store.isStartingOrBuilding
    }
}
