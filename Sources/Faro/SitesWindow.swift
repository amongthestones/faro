import AppKit
import SwiftUI

/// What the sidebar can select. Sites are keyed by folder, not PID, so the
/// selection survives a start, stop or restart.
enum SidebarItem: Hashable {
    case site(String)
    case server(String)
    case ignored
}

/// The app's window: a sidebar of sites and servers, and a grouped form for
/// the selected one, like System Settings.
struct SitesView: View {
    @EnvironmentObject private var store: PortsStore
    @EnvironmentObject private var ignoreStore: IgnoreStore
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var phonePage: PhonePageSwitch
    @AppStorage(WelcomeView.seenKey) private var hasSeenWelcome = false
    @State private var selection: SidebarItem?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            detail
        }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: Binding(get: { !hasSeenWelcome }, set: { hasSeenWelcome = !$0 })) {
            WelcomeView(isPhonePageOn: phonePage.isOn) { hasSeenWelcome = true }
        }
        .background(WindowVisibilityReporter { store.setWindowVisible($0) })
        .onAppear {
            WindowOpener.openWindow = openWindow
            selectFirstIfNeeded()
        }
        .onChange(of: store.scanState) { selectFirstIfNeeded() }
        .onChange(of: store.sites) { selectFirstIfNeeded() }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Running") {
                if case .failed(let message, _) = store.scanState {
                    Label("Scan failed", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help(message)
                        .selectionDisabled()
                } else if store.listeners.isEmpty {
                    Text("Nothing running")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(store.listeners) { row in
                    Label {
                        HStack(spacing: 4) {
                            Text(row.displayTitle)
                            if row.origin.isClaude {
                                Image(systemName: "sparkle")
                                    .font(.caption)
                                    .foregroundStyle(row.origin == .claudeClosed ? .orange : .secondary)
                                    .help(row.origin.label)
                            }
                        }
                    } icon: {
                        StatusDot(color: row.origin == .claudeClosed ? .orange : .green)
                    }
                    .badge(Text(verbatim: ":\(row.port)").monospacedDigit())
                    .tag(item(for: row))
                }
                if !store.leftovers.isEmpty {
                    Button("Stop Claude Leftovers (\(store.leftovers.count))") { store.stopLeftovers() }
                        .controlSize(.small)
                        .help("Stop the servers that closed Claude sessions left running")
                        .selectionDisabled()
                }
            }

            Section("Not Running") {
                ForEach(store.idleSites) { site in
                    Label {
                        Text(site.name)
                    } icon: {
                        if case .starting = store.activity(for: site) {
                            ProgressView().controlSize(.mini)
                        } else {
                            StatusDot(color: nil)
                        }
                    }
                    .tag(SidebarItem.site(site.path))
                }
            }

            if !ignoreStore.ignoredNames.isEmpty {
                Section {
                    Label("Ignored Processes", systemImage: "eye.slash")
                        .badge(ignoreStore.ignoredNames.count)
                        .tag(SidebarItem.ignored)
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: SidebarItem.self) { items in
            if let item = items.first {
                contextItems(for: item)
            }
        } primaryAction: { items in
            guard let item = items.first else { return }
            if let row = runningRow(for: item) {
                store.openURL(for: row)
            } else if case .site(let path) = item, let site = store.sites.first(where: { $0.path == path }) {
                store.start(site)
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    store.refresh(manual: true)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .help("Scan again (⌘R)")
            }
        }
    }

    @ViewBuilder
    private func contextItems(for item: SidebarItem) -> some View {
        if let row = runningRow(for: item) {
            Button("Open in Browser") { store.openURL(for: row) }
            if row.workingDirectory != nil {
                Button("Open in \(Preferences.editorApp)") { store.openEditor(for: row) }
                Button("Open in \(Preferences.terminalApp)") { store.openTerminal(for: row) }
            }
            Divider()
            Button("Restart") { confirmThen("Restart", row, store.restart) }
                .disabled(row.site == nil && !row.canRelaunch)
            Button("Stop") { confirmThen("Stop", row, store.stop) }
            if row.site == nil {
                Divider()
                Button("Ignore “\(row.processName)”") { store.ignore(row) }
            }
        } else if case .site(let path) = item, let site = store.sites.first(where: { $0.path == path }) {
            Button("Start") { store.start(site) }
            Button("Build") { store.build(site) }
            Divider()
            Button("Show in Finder") { store.openInFinder(site) }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .some(.ignored):
            IgnoredDetail()
        case .some(let item):
            if let row = runningRow(for: item) {
                ServerDetail(row: row)
            } else if case .site(let path) = item, let site = store.sites.first(where: { $0.path == path }) {
                IdleSiteDetail(site: site)
            } else {
                placeholder
            }
        case .none:
            placeholder
        }
    }

    private var placeholder: some View {
        ContentUnavailableView("No Selection", systemImage: "server.rack", description: Text("Choose a site in the sidebar."))
    }

    // MARK: - Selection

    private func item(for row: ListenerRow) -> SidebarItem {
        row.site.map { .site($0.path) } ?? .server(row.id)
    }

    private func runningRow(for item: SidebarItem) -> ListenerRow? {
        switch item {
        case .site(let path): return store.listeners.first { $0.site?.path == path }
        case .server(let id): return store.listeners.first { $0.id == id }
        case .ignored: return nil
        }
    }

    private func selectFirstIfNeeded() {
        // Sites are known before servers are; wait, so a running one wins.
        guard selection == nil, store.scanState != .scanning else { return }
        if let row = store.listeners.first {
            selection = item(for: row)
        } else if let site = store.sites.first {
            selection = .site(site.path)
        }
    }
}

// MARK: - Running server

private struct ServerDetail: View {
    let row: ListenerRow
    @EnvironmentObject private var store: PortsStore

    var body: some View {
        Form {
            if let failure = store.failure(for: row) {
                Section {
                    Label("\(failure.action) failed: \(failure.message)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            Section("Server") {
                LabeledContent("Address") {
                    Link(row.browserURL.replacingOccurrences(of: "http://", with: ""), destination: URL(string: row.browserURL)!)
                }
                if let framework = row.site?.framework ?? row.framework.label {
                    LabeledContent("Framework", value: framework)
                }
                LabeledContent("Started by", value: row.origin.shortLabel)
                LabeledContent("Command") {
                    Text(FrameworkDetector.shortCommand(row.fullCommand))
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.fullCommand)
                }
                LabeledContent("Process", value: "PID \(row.pid)")
                if let cwd = row.workingDirectory {
                    LabeledContent("Folder") {
                        HStack {
                            Text(abbreviated(cwd))
                                .lineLimit(1)
                                .truncationMode(.head)
                            Button(Preferences.editorApp) { store.openEditor(for: row) }
                            Button(Preferences.terminalApp) { store.openTerminal(for: row) }
                        }
                    }
                }
            }

            if let site = row.site {
                NotesSection(site: site)
                PhoneSection(site: site, row: row)
                if site.hasBuildScript {
                    BuildSection(site: site)
                }
                if site.hasLog, row.origin == .faro {
                    LogSection(site: site)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(row.displayTitle)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    store.openURL(for: row)
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .help("Open \(row.browserURL)")
                Button {
                    confirmThen("Restart", row, store.restart)
                } label: {
                    Label("Restart", systemImage: "arrow.clockwise.circle")
                }
                .disabled(row.site == nil && !row.canRelaunch)
                .help(row.site != nil ? "Restart with Faro's own command" : "Restart with the same command")
                Button {
                    confirmThen("Stop", row, store.stop)
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop this server")
            }
        }
    }

    private var subtitle: String {
        switch store.activity(for: row) {
        case .restarting: return "Restarting…"
        case .stopping: return "Stopping…"
        default: return "Running on :\(row.port)"
        }
    }
}

private struct PhoneSection: View {
    let site: Site
    let row: ListenerRow
    @EnvironmentObject private var store: PortsStore
    @State private var copied = false
    @State private var result: Result<LinkCheck, PhoneLinkError>?
    @State private var checkCount = 0

    /// A new check runs whenever one of these changes.
    private struct CheckID: Equatable {
        let server: String
        let isTailscaleOn: Bool?
        let count: Int
    }

    var body: some View {
        Section {
            switch result {
            case nil:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking the link…").foregroundStyle(.secondary)
                }
            case .failure(let error):
                LabeledContent {
                    checkAgain
                } label: {
                    warning(error.localizedDescription)
                }
            case .success(let check):
                link(check)
            }
            if row.isOpenToWiFi {
                LabeledContent("Also open to anyone on this Wi-Fi") {
                    Button("Restart to Close") { store.restart(row) }
                }
            }
        } header: {
            Text("Phone")
        } footer: {
            if case .success(.works) = result {
                Text("Works on any network while this Mac is awake and Tailscale is on at the phone. \(site.name) always uses this address.")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: CheckID(server: row.id, isTailscaleOn: store.tailnet?.isRunning, count: checkCount)) {
            result = nil
            let (site, row) = (site, row)
            let result = await Task.detached(priority: .userInitiated) { PhoneLink.connect(site, to: row) }.value
            if !Task.isCancelled { self.result = result }
        }
    }

    @ViewBuilder
    private func link(_ check: LinkCheck) -> some View {
        switch check {
        case .works:
            LabeledContent("Link") {
                HStack {
                    Label("Opens from this Mac", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    checkAgain
                }
            }
        case .refused:
            LabeledContent {
                Button("Restart for Phone") { store.restart(row) }
            } label: {
                warning("This server refuses the phone's address.")
            }
        case .failing(_, let code):
            LabeledContent {
                checkAgain
            } label: {
                warning("The home page gives error \(code).")
            }
        case .noAnswer:
            LabeledContent {
                checkAgain
            } label: {
                warning("No answer at this address.")
            }
        }

        LabeledContent("Address") {
            HStack {
                Text(check.url.replacingOccurrences(of: "https://", with: ""))
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy") {
                    copyToPasteboard(check.url)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                }
            }
        }

        ForEach(store.tailnet?.devices ?? []) { device in
            LabeledContent(device.name) {
                Text(state(of: device))
                    .foregroundStyle(device.isOnline ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
        }

        if let image = QRCode.image(for: check.url) {
            HStack {
                Spacer()
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 150, height: 150)
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("QR code for \(check.url)")
                Spacer()
            }
        }
    }

    private var checkAgain: some View {
        Button("Check Again") {
            checkCount += 1
            store.refresh(manual: true)
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }

    private func state(of device: TailnetDevice) -> String {
        if device.isOnline { return "Tailscale is on" }
        guard let seen = device.lastSeen else { return "Tailscale is off" }
        return "Tailscale is off, last on \(seen.formatted(.relative(presentation: .named)))"
    }
}

/// Notes sent from the phone and not fixed yet.
private struct NotesSection: View {
    let site: Site
    @State private var count = 0
    @State private var copied = false

    var body: some View {
        // Always present, so the count keeps updating from zero.
        Section {
            if count > 0 {
                LabeledContent("From your phone") {
                    HStack {
                        Text(count == 1 ? "1 note" : "\(count) notes")
                        Button("Show in Finder") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: SiteNotes(site: site.path).folder))
                        }
                        Button(copied ? "Copied" : "Copy for Claude") {
                            copyToPasteboard(SiteNotes.prompt)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        }
                        .help("Copy a prompt to paste into Claude Code in this folder")
                    }
                }
            }
        } header: {
            if count > 0 { Text("Notes") }
        }
        .task(id: site.path) {
            while !Task.isCancelled {
                count = SiteNotes(site: site.path).count
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

// MARK: - Stopped site

private struct IdleSiteDetail: View {
    let site: Site
    @EnvironmentObject private var store: PortsStore

    var body: some View {
        let activity = store.activity(for: site)

        Form {
            Section("Site") {
                LabeledContent("Folder") {
                    HStack {
                        Text(abbreviated(site.path))
                            .lineLimit(1)
                            .truncationMode(.head)
                        Button("Show in Finder") { store.openInFinder(site) }
                    }
                }
                if let framework = site.framework {
                    LabeledContent("Framework", value: framework)
                }
                LabeledContent("Starts with") {
                    Text(site.startCommand)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                if case .startFailed(let message) = activity {
                    LabeledContent("Last start") {
                        HStack {
                            Text(message).foregroundStyle(.red)
                            if site.hasLog {
                                Button("Log") { store.openLog(for: site) }
                            }
                        }
                    }
                }
            }

            NotesSection(site: site)

            if site.hasBuildScript {
                BuildSection(site: site)
            }

            if site.hasLog {
                LogSection(site: site)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(site.name)
        .navigationSubtitle(subtitle(activity))
        .toolbar {
            ToolbarItem {
                Button {
                    store.start(site)
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .disabled(isStarting(activity))
                .help("Run \(site.startCommand)")
            }
        }
    }

    private func subtitle(_ activity: SiteActivity?) -> String {
        if case .starting(let port) = activity { return "Starting on :\(port)…" }
        return "Not running"
    }

    private func isStarting(_ activity: SiteActivity?) -> Bool {
        if case .starting = activity { return true }
        return false
    }
}

private struct BuildSection: View {
    let site: Site
    @EnvironmentObject private var store: PortsStore

    var body: some View {
        let activity = store.activity(for: site)

        Section("Build") {
            LabeledContent("Last build") {
                HStack {
                    switch activity {
                    case .building:
                        ProgressView().controlSize(.small)
                        Text("Building…").foregroundStyle(.secondary)
                    case .buildPassed:
                        Label("Passed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .buildFailed:
                        Label("Failed", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    default:
                        Text("Not built yet").foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent {
                Button("Build") { store.build(site) }
                    .disabled(activity == .building)
            } label: {
                Text(site.buildCommand)
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Log

/// The tail of the site's log (its last start or build), updated live.
private struct LogSection: View {
    let site: Site
    @EnvironmentObject private var store: PortsStore
    @State private var text = ""

    private static let maxBytes = 48_000

    var body: some View {
        Section {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text.isEmpty ? "Empty so far." : text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(text.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear
                        .frame(height: 1)
                        .id("end")
                }
                .frame(height: 220)
                .onChange(of: text) { proxy.scrollTo("end", anchor: .bottom) }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        } header: {
            HStack {
                Text("Log")
                Spacer()
                Button("Open in Console") { store.openLog(for: site) }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
        // Re-read once a second while the section is on screen; restarts
        // when the selection moves to another site.
        .task(id: site.path) {
            while !Task.isCancelled {
                text = Self.tail(of: site.logPath)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The last few kilobytes of the file, without terminal color codes.
    static func tail(of path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Ignored

private struct IgnoredDetail: View {
    @EnvironmentObject private var store: PortsStore
    @EnvironmentObject private var ignoreStore: IgnoreStore

    var body: some View {
        Form {
            Section {
                ForEach(ignoreStore.ignoredNames, id: \.self) { name in
                    LabeledContent(name) {
                        Button("Show") { store.unignore(name) }
                    }
                }
            } footer: {
                Text("Processes with these names are hidden. Servers running from a site folder always show.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Ignored Processes")
        .navigationSubtitle("\(ignoreStore.ignoredNames.count) hidden")
        .toolbar {
            ToolbarItem {
                Button("Show All") { ignoreStore.unignoreAll() }
            }
        }
    }
}

// MARK: - Pieces

private struct StatusDot: View {
    let color: Color?

    var body: some View {
        Image(systemName: color == nil ? "circle" : "circle.fill")
            .font(.system(size: 8))
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
            .accessibilityHidden(true)
    }
}

private func abbreviated(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

extension ServerOrigin {
    var shortLabel: String {
        switch self {
        case .faro: return "Faro"
        case .claude: return "Claude (session open)"
        case .claudeClosed: return "Claude (session closed)"
        case .terminal: return "Terminal"
        }
    }
}
