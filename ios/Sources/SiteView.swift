import SwiftUI

/// One site: the real page, and a button to write a note about it.
struct SiteView: View {
    let name: String

    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var phase = Phase.opening
    @State private var browser = Browser()
    @State private var draft: Draft?
    @State private var isShowingNotes = false
    @State private var attempt = 0
    @State private var restart = false
    @State private var saving: Task<Void, Never>?
    @AppStorage("widths") private var widths = Widths.both

    enum Phase: Equatable {
        /// Not running, or the Mac is away, and nobody asked to open it yet.
        case stopped
        case opening
        case open
        case askRestart
        case failed(String)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: $draft) { draft in
                NoteView(draft: draft, site: name)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $isShowingNotes) {
                NavigationStack { NotesView(site: name) }
            }
            .task(id: attempt) { await open() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .stopped:
            StoppedView(name: name) { attempt += 1 }
        case .opening:
            ProgressView("Opening \(name)…")
        case .open:
            if sizeClass == .compact {
                PageView(page: browser.phone)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                WidthsView(browser: browser, widths: widths)
            }
        case .askRestart:
            ContentUnavailableView {
                Label("Restart \(name)?", systemImage: "arrow.clockwise")
            } description: {
                Text("It was started in a way this device can't open. Claude may be using it.")
            } actions: {
                Button("Restart") {
                    restart = true
                    attempt += 1
                }
                .buttonStyle(.borderedProminent)
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Can't Open \(name)", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { attempt += 1 }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        let isOpen = phase == .open
        let isStopped = phase == .stopped
        let count = store.sites.first { $0.name == name }.map(store.noteCount) ?? 0
        if sizeClass == .compact {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { store.selection = nil }
            }
            if !isStopped {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Back", systemImage: "chevron.backward") { browser.goBack() }
                        .disabled(!isOpen || !browser.canGoBack)
                    Button("Reload", systemImage: "arrow.clockwise") { browser.reload() }
                        .disabled(!isOpen)
                }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if !isStopped {
                ToolbarItem(placement: .bottomBar) { notesButton.badge(count) }
                ToolbarSpacer(.fixed, placement: .bottomBar)
            }
            ToolbarItem(placement: .bottomBar) { newNoteButton }
        } else {
            if !isStopped {
                ToolbarItem(placement: .principal) {
                    Picker("Width", selection: $widths) {
                        ForEach(Widths.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Back", systemImage: "chevron.backward") { browser.goBack() }
                        .disabled(!isOpen || !browser.canGoBack)
                    Button("Reload", systemImage: "arrow.clockwise") { browser.reload() }
                        .disabled(!isOpen)
                    notesButton.badge(count)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) { newNoteButton }
        }
    }

    private var notesButton: some View {
        Button("Notes", systemImage: "list.bullet") { isShowingNotes = true }
    }

    private var newNoteButton: some View {
        Button("New Note", systemImage: "square.and.pencil") {
            Task {
                // Without a page there's still something to say, just no picture.
                let pages = phase != .open ? [] : sizeClass == .compact ? [browser.phone] : browser.pages(for: widths)
                draft = await Draft(pages: pages)
            }
        }
        .buttonStyle(.glassProminent)
        .disabled(phase == .opening)
    }

    private func open() async {
        guard let mac = store.mac else { return }
        if attempt == 0, store.problem != nil || store.sites.first(where: { $0.name == name })?.isRunning == false {
            phase = .stopped
            return
        }
        phase = .opening
        let isRestart = restart
        restart = false
        do {
            let result = try await mac.open(name, restart: isRestart)
            if let url = result.url.flatMap(URL.init(string:)) {
                keepSnapshots()
                browser.load(url)
                phase = .open
            } else if result.needsRestart {
                phase = .askRestart
            } else {
                phase = .failed(result.error ?? "The Mac didn't say why.")
            }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await store.refresh()
    }
}

private extension SiteView {
    /// Each page that loads replaces the picture shown while the site is off.
    func keepSnapshots() {
        guard let file = store.snapshotFile(for: name) else { return }
        browser.onLoad {
            saving?.cancel()
            saving = Task {
                // Fonts and pictures come in after the page itself.
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let picture = await browser.pages(for: sizeClass == .compact ? .phone : widths).first?.snapshot(),
                      let data = picture.jpegData(compressionQuality: 0.8)
                else { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
    }
}

/// A site that isn't running, or whose Mac is away: how it looked last time
/// and its notes.
private struct StoppedView: View {
    let name: String
    let start: () -> Void

    @Environment(Store.self) private var store
    @State private var picture: UIImage?
    @State private var date: Date?

    var body: some View {
        NotesList(site: name, hasHeader: true) {
            Section {
                let title = store.problem == nil ? "Start" : "Try to Open"
                Button(title, systemImage: "play.fill", action: start)
                    .accessibilityLabel("\(title) \(name)")
            } header: {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 320)
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.quaternary) }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                        .accessibilityLabel("Last screenshot")
                }
            } footer: {
                let state = store.problem == nil ? "Not running." : "The Mac isn't answering."
                if let date {
                    Text("\(state) This is how it looked \(date.formatted(.relative(presentation: .named))).")
                } else {
                    Text("\(state) Once you've opened it here, its last screenshot shows up too.")
                }
            }
        }
        .task {
            guard let file = store.snapshotFile(for: name), let data = try? Data(contentsOf: file) else { return }
            picture = UIImage(data: data)
            date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
    }
}

/// Which page widths the iPad shows.
enum Widths: String, CaseIterable {
    case phone, tablet, both

    var title: LocalizedStringKey {
        switch self {
        case .phone: return "Phone"
        case .tablet: return "Tablet"
        case .both: return "Both"
        }
    }
}

/// Pages at real phone and tablet widths, scaled down to fit side by side.
private struct WidthsView: View {
    let browser: Browser
    let widths: Widths

    private static let spacing: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            let pages = browser.pages(for: widths)
            let gaps = Self.spacing * CGFloat(pages.count + 1)
            let total = pages.reduce(0) { $0 + $1.width }
            let scale = min(1, max(0.1, (geometry.size.width - gaps) / total))
            let height = max(100, geometry.size.height - Self.spacing * 2 - 24)

            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(pages) { page in
                    VStack(spacing: 8) {
                        PageView(page: page)
                            .frame(width: page.width, height: height / scale)
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: page.width * scale, height: height, alignment: .topLeading)
                            .clipShape(.rect(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).stroke(.quaternary) }
                        Text("\(Int(page.width)) wide")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Self.spacing)
        }
        .background(Color(.systemGroupedBackground))
    }
}
