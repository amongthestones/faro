import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The few choices Faro keeps, in UserDefaults so the Settings window can
/// bind to them with `@AppStorage`.
enum Preferences {
    static let sitesRootKey = "sitesRoot"
    static let editorAppKey = "editorApp"
    static let terminalAppKey = "terminalApp"
    static let phoneRouteKey = "phoneRoute"

    static let defaultSitesRoot = "~/Projects"
    static let defaultEditorApp = "Zed"
    static let defaultTerminalApp = "iTerm"

    static var sitesRoot: String {
        UserDefaults.standard.string(forKey: sitesRootKey) ?? defaultSitesRoot
    }

    static var editorApp: String {
        UserDefaults.standard.string(forKey: editorAppKey) ?? defaultEditorApp
    }

    static var terminalApp: String {
        UserDefaults.standard.string(forKey: terminalAppKey) ?? defaultTerminalApp
    }
}

struct SettingsView: View {
    @EnvironmentObject private var loginItem: LoginItem
    @EnvironmentObject private var store: PortsStore

    @AppStorage(Preferences.sitesRootKey) private var sitesRoot = Preferences.defaultSitesRoot
    @AppStorage(Preferences.editorAppKey) private var editorApp = Preferences.defaultEditorApp
    @AppStorage(Preferences.terminalAppKey) private var terminalApp = Preferences.defaultTerminalApp
    @AppStorage(Preferences.phoneRouteKey) private var phoneRoute = PhoneRoute.Kind.wifi.rawValue

    var body: some View {
        Form {
            Section {
                LabeledContent("Sites folder") {
                    HStack {
                        Text((sitesRoot as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Button("Choose…", action: chooseSitesFolder)
                    }
                }
            } header: {
                Text("Sites")
            } footer: {
                Text("Every folder directly inside it whose package.json has a dev script shows up as a site.")
                    .foregroundStyle(.secondary)
            }

            Section("Open With") {
                AppChoice(title: "Editor", appName: $editorApp)
                AppChoice(title: "Terminal", appName: $terminalApp)
            }

            Section {
                Picker("Default network", selection: $phoneRoute) {
                    Text("Wi-Fi").tag(PhoneRoute.Kind.wifi.rawValue)
                    Text("Tailscale").tag(PhoneRoute.Kind.tailscale.rawValue)
                }
            } header: {
                Text("Phone")
            } footer: {
                Text("Wi-Fi works when the phone is on the same network. Tailscale works anywhere, with Tailscale running on the phone.")
                    .foregroundStyle(.secondary)
            }

            if loginItem.isAvailable {
                Section {
                    Toggle("Open at login", isOn: Binding(
                        get: { loginItem.isEnabled },
                        set: { if $0 != loginItem.isEnabled { loginItem.toggle() } }
                    ))
                    if let error = loginItem.lastError {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { loginItem.refresh() }
        .onChange(of: sitesRoot) { store.refresh(manual: true) }
    }

    private func chooseSitesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: (sitesRoot as NSString).expandingTildeInPath)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            sitesRoot = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }
}

/// An app picked from /Applications, shown with its icon. Stored by name,
/// which is what `open -a` takes.
private struct AppChoice: View {
    let title: String
    @Binding var appName: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if let url = NSWorkspace.shared.urlForApplication(withName: appName) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .foregroundStyle(.secondary)
                        .help("\(appName) isn't installed")
                }
                Text(appName)
                Button("Choose…", action: choose)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            appName = url.deletingPathExtension().lastPathComponent
        }
    }
}

extension NSWorkspace {
    func urlForApplication(withName name: String) -> URL? {
        for folder in ["/Applications", "/System/Applications", "/Applications/Utilities", ("~/Applications" as NSString).expandingTildeInPath] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".app")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
}
