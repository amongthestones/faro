import SwiftUI

struct SitesView: View {
    /// Beside the page, as on iPad. Asked for because a sidebar always reports
    /// a compact width, even on a wide screen.
    var isSidebar = false

    @Environment(Store.self) private var store
    @State private var search = ""
    @State private var asking: PhoneSite?
    @State private var stopping: Set<String> = []
    @State private var message: String?
    @State private var isForgetting = false
    @State private var isShowingWelcome = false
    @State private var isAdding = false

    var body: some View {
        @Bindable var store = store
        let sites = store.sites.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }

        List(selection: isSidebar ? $store.selection : nil) {
            if let problem = store.problem {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(severalMacs ? "\(macName) isn't answering" : "Your Mac isn't answering").font(.headline)
                            Text(problem.localizedDescription + waitingText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "moon.zzz").foregroundStyle(.orange)
                    }
                    Button("Try Again") { Task { await store.refresh() } }
                    ForEach(store.macs.filter { $0 != store.mac }, id: \.self) { mac in
                        Button("Switch to \(store.name(of: mac))") { store.show(mac) }
                    }
                }
                .selectionDisabled()
            }
            // Without the Mac, running or not is only a memory.
            if store.problem != nil {
                section("Sites", sites)
            } else {
                section("Running", sites.filter(\.isRunning))
                section("Not Running", sites.filter { !$0.isRunning })
            }
        }
        .overlay {
            if store.sites.isEmpty, store.problem == nil {
                if store.hasLoaded {
                    ContentUnavailableView("No Sites", systemImage: "folder", description: Text("Faro on your Mac didn't find any in its sites folder."))
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle(severalMacs ? macName : "Faro")
        .searchable(text: $search, prompt: "Sites")
        .refreshable { await store.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    if severalMacs {
                        Picker("Mac", selection: Binding(get: { store.mac }, set: { if let mac = $0 { store.show(mac) } })) {
                            ForEach(store.macs, id: \.self) { Text(store.name(of: $0)).tag(Mac?.some($0)) }
                        }
                        .pickerStyle(.inline)
                    } else {
                        Text(macName)
                    }
                    Button("Add a Mac…", systemImage: "plus") { isAdding = true }
                    Button("How Faro Works", systemImage: "questionmark.circle") { isShowingWelcome = true }
                    Button("Disconnect…", systemImage: "minus.circle") { isForgetting = true }
                }
            }
        }
        .confirmationDialog("Stop \(asking?.name ?? "")?", isPresented: $asking.isPresent(), titleVisibility: .visible, presenting: asking) { site in
            Button("Stop", role: .destructive) { stop(site) }
        } message: { _ in
            Text("Faro didn't start it, so Claude may be using it.")
        }
        .sheet(isPresented: $isAdding) {
            NavigationStack { AddressView(isSheet: true) }
        }
        .sheet(isPresented: $isShowingWelcome) { WelcomeView(isConnected: true) }
        .confirmationDialog("Disconnect from \(macName)?", isPresented: $isForgetting, titleVisibility: .visible) {
            Button("Disconnect") { store.forgetMac() }
        } message: {
            Text("Notes still waiting stay on this device.")
        }
        .alert("Didn't Stop", isPresented: $message.isPresent(), presenting: message) { _ in } message: { Text($0) }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ sites: [PhoneSite]) -> some View {
        if !sites.isEmpty {
            Section(title) {
                ForEach(sites) { site in
                    row(site)
                        .tag(site.name)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ site: PhoneSite) -> some View {
        let label = SiteRow(site: site, notes: store.noteCount(for: site), showsState: store.problem == nil)
        HStack {
            if !isSidebar {
                Button { store.selection = site.name } label: { label.contentShape(.rect) }
                    .buttonStyle(.plain)
            } else {
                label
            }
            if site.isRunning, store.problem == nil {
                if stopping.contains(site.name) {
                    ProgressView()
                } else {
                    Button("Stop") {
                        if site.isStartedElsewhere { asking = site } else { stop(site) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    // Red can't be read on the selected row's blue.
                    .tint(isSidebar && store.selection == site.name ? .white : .red)
                    .fixedSize()
                    .accessibilityLabel("Stop \(site.name)")
                }
            }
        }
    }

    private var severalMacs: Bool { store.macs.count > 1 }

    private var macName: String { store.mac.map(store.name) ?? "" }

    private var waitingText: String {
        switch store.waitingHere.count {
        case 0: return ""
        case 1: return " Your note will be sent when it's back."
        case let count: return " Your \(count) notes will be sent when it's back."
        }
    }

    private func stop(_ site: PhoneSite) {
        stopping.insert(site.name)
        Task {
            message = await store.stop(site)
            stopping.remove(site.name)
        }
    }
}

private struct SiteRow: View {
    let site: PhoneSite
    let notes: Int
    let showsState: Bool

    var body: some View {
        HStack {
            if showsState {
                Image(systemName: site.isRunning ? "circle.fill" : "circle")
                    .font(.system(size: 9))
                    .foregroundStyle(site.isRunning ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .accessibilityLabel(site.isRunning ? "Running" : "Not running")
            }
            Text(site.name)
            Spacer()
            if notes > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "note.text")
                    Text(notes, format: .number)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityElement()
                .accessibilityLabel(notes == 1 ? "1 note" : "\(notes) notes")
            }
        }
    }
}

extension Binding {
    /// For alerts and dialogs that show while there's something to show.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
