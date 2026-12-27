import SwiftUI

@main
struct FaroApp: App {
    @State private var store = Store()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .onOpenURL { url in
                    let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    if url.host() == "connect", let mac = parts?.queryItems?.first(where: { $0.name == "mac" })?.value {
                        store.connect(to: mac)
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var store = store
        Group {
            if store.mac == nil {
                ConnectView()
            } else if sizeClass == .compact {
                NavigationStack { SitesView() }
                    .fullScreenCover(item: $store.selection.asSite) { site in
                        NavigationStack { SiteView(name: site.name).id(site.name) }
                    }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    SitesView(isSidebar: true)
                } detail: {
                    if let name = store.selection {
                        NavigationStack { SiteView(name: name).id(name) }
                    } else {
                        ContentUnavailableView("Choose a Site", systemImage: "light.beacon.max")
                    }
                }
                // The list slides over the pages instead of squeezing them,
                // and leaves once a site is chosen.
                .navigationSplitViewStyle(.prominentDetail)
                .onChange(of: store.selection) { withAnimation { columns = store.selection == nil ? .all : .detailOnly } }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // While it's in front, keep up with servers and send what's waiting.
            while !Task.isCancelled {
                await store.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

struct SelectedSite: Identifiable {
    let name: String
    var id: String { name }
}

extension Binding where Value == String? {
    var asSite: Binding<SelectedSite?> {
        Binding<SelectedSite?>(get: { wrappedValue.map(SelectedSite.init) }, set: { wrappedValue = $0?.name })
    }
}

struct ConnectView: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var isWrong = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("your-mac.example.ts.net", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit(connect)
                    Button("Connect", action: connect)
                        .disabled(text.isEmpty)
                } header: {
                    Text("Your Mac's address")
                } footer: {
                    if isWrong {
                        Text("That isn't a Tailscale address. It ends in .ts.net.")
                            .foregroundStyle(.red)
                    } else {
                        Text("In Faro on your Mac, open Settings, turn on Phone page, and scan the code with this device's camera. The page has a link that fills this in. Tailscale needs to be on here and on the Mac.")
                    }
                }
            }
            .navigationTitle("Faro")
        }
    }

    private func connect() { isWrong = !store.connect(to: text) }
}
