import AppKit
import SwiftUI

/// Reports whether a window is on screen, so the store can scan quickly
/// while the Sites window is open and slowly while it is not.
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

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
