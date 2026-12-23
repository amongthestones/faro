import AppKit
import SwiftUI

/// Reports whether a window is on screen, so the store only scans while
/// someone can see the result.
///
/// SwiftUI's `onAppear`/`onDisappear` are unreliable here: a window's view
/// tree is kept alive between openings. The window's occlusion state is not.
struct WindowVisibilityReporter: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> WindowVisibilityNSView {
        let view = WindowVisibilityNSView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: WindowVisibilityNSView, context: Context) {
        nsView.onChange = onChange
    }
}

final class WindowVisibilityNSView: NSView {
    var onChange: ((Bool) -> Void)?
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        guard let window else {
            onChange?(false)
            return
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.report()
        }
        report()
    }

    private func report() {
        guard let window else { return }
        onChange?(window.isVisible && window.occlusionState.contains(.visible))
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

/// Opens the window from outside SwiftUI (a click on a notification).
/// `openWindow` only exists inside a view, so the window leaves a copy here.
@MainActor
enum WindowOpener {
    static let sitesID = "sites"
    static var openWindow: OpenWindowAction?

    static func openSites() {
        NSApp.activate()
        openWindow?(id: sitesID)
    }
}

/// Recognized dev servers stop and restart on click; anything else asks.
@MainActor
func confirmThen(_ verb: String, _ row: ListenerRow, _ action: (ListenerRow) -> Void) {
    if row.needsStopConfirmation {
        let alert = NSAlert()
        alert.messageText = "\(verb) \(row.displayTitle)?"
        alert.informativeText = "PID \(row.pid) doesn't look like a dev server:\n\(FrameworkDetector.shortCommand(row.fullCommand))"
        alert.addButton(withTitle: verb)
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    action(row)
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
