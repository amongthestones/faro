import AppKit
import Combine
import SwiftUI

/// The menu bar item: a native menu, like Herd's, rebuilt from the store
/// every time it opens and live while it stays open. The card view lives
/// in the Sites window it opens.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let store: PortsStore
    private let ignoreStore: IgnoreStore
    private let loginItem: LoginItem
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var isOpen = false
    private var cancellables: Set<AnyCancellable> = []

    private let phonePanel = PhonePanelController()

    init(store: PortsStore, ignoreStore: IgnoreStore, loginItem: LoginItem) {
        self.store = store
        self.ignoreStore = ignoreStore
        self.loginItem = loginItem
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateButton()

        // A zero-size SwiftUI view inside the status item, only there to
        // hand AppKit the openWindow action for the Sites window scene.
        if let button = statusItem.button {
            let capturer = NSHostingView(rootView: OpenWindowCapturer())
            capturer.frame = .zero
            button.addSubview(capturer)
        }

        // Scans land while the menu is open, so redraw it in place; the
        // button's count follows every scan either way.
        store.objectWillChange
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateButton()
                if self.isOpen { self.rebuild() }
            }
            .store(in: &cancellables)
    }

    func showSites() {
        WindowOpener.openSites()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let failed = store.scanState.isFailed
        let count = store.listeners.count
        let symbol = failed ? "exclamationmark.triangle" : "server.rack"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: failed ? "Faro, scan failed" : "Faro")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        button.title = count > 0 ? " \(count)" : ""
        button.toolTip = failed
            ? "Faro: scan failed"
            : "Faro: \(count) server\(count == 1 ? "" : "s") running"
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        store.setMenuVisible(true, source: "menu")
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        store.setMenuVisible(false, source: "menu")
    }

    // MARK: - Building

    private func rebuild() {
        menu.removeAllItems()

        menu.addItem(item("Sites…", key: "s") { [weak self] in self?.showSites() })
        menu.addItem(.separator())

        let running = store.listeners
        if running.isEmpty {
            menu.addItem(disabled("No servers running"))
        }
        for row in running {
            menu.addItem(serverItem(row))
        }

        let leftovers = store.leftovers
        if !running.isEmpty || !leftovers.isEmpty {
            menu.addItem(.separator())
        }
        if !leftovers.isEmpty {
            menu.addItem(item("Stop Claude Leftovers (\(leftovers.count))") { [weak self] in
                self?.store.stopLeftovers()
            })
        }
        if !running.isEmpty {
            menu.addItem(item(running.count == 1 ? "Stop" : "Stop All") { [weak self] in
                guard let self else { return }
                for row in self.store.listeners where !row.needsStopConfirmation {
                    self.store.stop(row)
                }
            })
        }

        if !store.sites.isEmpty {
            menu.addItem(.separator())
            menu.addItem(startMenu())
            menu.addItem(buildMenu())
        }

        menu.addItem(.separator())
        menu.addItem(item("Settings…", key: ",") { WindowOpener.openSettings() })
        menu.addItem(item("Quit Faro", key: "q") { NSApp.terminate(nil) })
    }

    private func serverItem(_ row: ListenerRow) -> NSMenuItem {
        let parent = NSMenuItem()
        let busy = store.activity(for: row)
        parent.attributedTitle = title(
            row.displayTitle,
            detail: ":\(row.port)" + (row.origin.isClaude ? "  ✳" : "")
                + (busy == .restarting ? "  restarting…" : busy == .stopping ? "  stopping…" : "")
        )
        parent.image = dot(row.origin == .claudeClosed ? .systemOrange : .systemGreen)
        parent.toolTip = row.origin.label

        let sub = NSMenu()
        sub.autoenablesItems = false

        sub.addItem(item("Open in Browser") { [weak self] in self?.store.openURL(for: row) })
        let routes = store.phoneRoutes(for: row)
        if !routes.isEmpty {
            sub.addItem(item("Show QR Code for Phone…") { [weak self] in
                self?.phonePanel.show(row: row, routes: routes, store: self?.store)
            })
            for route in routes {
                sub.addItem(item("Copy \(route.kind.rawValue) URL") { copyToPasteboard(route.url) })
            }
        } else if row.site != nil, !row.isReachableFromNetwork {
            sub.addItem(item("Restart with --host for Phone") { [weak self] in self?.store.restart(row) })
        }

        if row.workingDirectory != nil {
            sub.addItem(.separator())
            sub.addItem(item("Open in \(Preferences.editorApp)") { [weak self] in self?.store.openEditor(for: row) })
            sub.addItem(item("Open in \(Preferences.terminalApp)") { [weak self] in self?.store.openTerminal(for: row) })
        }

        if let site = row.site {
            sub.addItem(.separator())
            if site.hasBuildScript {
                sub.addItem(buildItem(site))
            }
            if site.hasLog {
                sub.addItem(item("Open Log") { [weak self] in self?.store.openLog(for: site) })
            }
        }

        sub.addItem(.separator())
        let restart = item("Restart") { [weak self] in self?.confirmThen(row, verb: "Restart") { $0.restart(row) } }
        restart.isEnabled = row.site != nil || row.canRelaunch
        sub.addItem(restart)
        sub.addItem(item("Stop") { [weak self] in self?.confirmThen(row, verb: "Stop") { $0.stop(row) } })

        if let failure = store.failure(for: row) {
            sub.addItem(.separator())
            sub.addItem(disabled("\(failure.action) failed: \(failure.message)"))
        }

        sub.addItem(.separator())
        sub.addItem(disabled(row.origin.label))
        sub.addItem(disabled("PID \(row.pid) · \(FrameworkDetector.shortCommand(row.fullCommand))"))
        if row.site == nil {
            sub.addItem(item("Ignore “\(row.processName)”") { [weak self] in self?.store.ignore(row) })
        }

        parent.submenu = sub
        return parent
    }

    private func startMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Start", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        let idle = store.idleSites
        if idle.isEmpty {
            sub.addItem(disabled("Every site is running"))
        }
        for site in idle {
            if case .starting(let port) = store.activity(for: site) {
                sub.addItem(disabled("\(site.name)  starting on :\(port)…"))
            } else {
                let start = item(site.name) { [weak self] in self?.store.start(site) }
                start.image = dot(.tertiaryLabelColor)
                if case .startFailed(let message) = store.activity(for: site) {
                    start.toolTip = "Last start failed: \(message)"
                }
                sub.addItem(start)
            }
        }
        parent.submenu = sub
        return parent
    }

    private func buildMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Build", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for site in store.sites where site.hasBuildScript {
            let build = buildItem(site, titled: site.name)
            switch store.activity(for: site) {
            case .buildPassed: build.image = dot(.systemGreen)
            case .buildFailed: build.image = dot(.systemRed)
            default: build.image = dot(.clear)
            }
            sub.addItem(build)
        }
        parent.submenu = sub
        return parent
    }

    private func buildItem(_ site: Site, titled title: String = "Build") -> NSMenuItem {
        if store.activity(for: site) == .building {
            return disabled("\(title == "Build" ? "Building" : title + "  building")…")
        }
        return item(title) { [weak self] in self?.store.build(site) }
    }

    // MARK: - Helpers

    /// Recognized dev servers stop and restart on click; anything else asks.
    private func confirmThen(_ row: ListenerRow, verb: String, _ action: @escaping (PortsStore) -> Void) {
        guard row.needsStopConfirmation else {
            action(store)
            return
        }
        let alert = NSAlert()
        alert.messageText = "\(verb) \(row.displayTitle)?"
        alert.informativeText = "PID \(row.pid) doesn't look like a dev server:\n\(FrameworkDetector.shortCommand(row.fullCommand))"
        alert.addButton(withTitle: verb)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            action(store)
        }
    }

    private func item(_ title: String, key: String = "", action: @escaping () -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title, key: key, action: action)
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func title(_ name: String, detail: String) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let result = NSMutableAttributedString(string: name, attributes: [.font: font])
        result.append(NSAttributedString(string: "  " + detail, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize - 1, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return result
    }

    /// Colored status dot. Palette colors make it a non-template image, so
    /// the menu draws it in color instead of tinting it black.
    private func dot(_ color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
            .applying(.init(paletteColors: [color]))
        let image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, key: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func fire() {
        handler()
    }
}

// MARK: - Windows

/// A small floating window with the QR code, opened from a server's submenu.
@MainActor
final class PhonePanelController {
    private var panel: NSPanel?

    func show(row: ListenerRow, routes: [PhoneRoute], store: PortsStore?) {
        guard let store else { return }
        panel?.close()

        let root = PhonePopover(row: row, routes: routes) { [weak self] in self?.panel?.close() }
            .environmentObject(store)
        let panel = NSPanel(contentViewController: NSHostingController(rootView: root))
        panel.title = "\(row.displayTitle) on your phone"
        panel.styleMask = [.titled, .closable, .utilityWindow]
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.center()
        self.panel = panel

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Opening SwiftUI windows from AppKit

/// The Sites window is a SwiftUI `Window` scene, so it gets the native
/// sidebar and toolbar. Opening one takes SwiftUI's `openWindow`, which only
/// exists inside a view; this keeps a copy for the menu to call.
@MainActor
enum WindowOpener {
    static var openWindow: OpenWindowAction?
    static var openSettingsAction: OpenSettingsAction?

    static func openSites() {
        NSApp.activate()
        openWindow?(id: "sites")
    }

    static func openSettings() {
        NSApp.activate()
        openSettingsAction?()
    }
}

struct OpenWindowCapturer: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                WindowOpener.openWindow = openWindow
                WindowOpener.openSettingsAction = openSettings
            }
    }
}
