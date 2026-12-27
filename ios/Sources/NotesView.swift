import SwiftUI

/// A site's notes, over its page.
struct NotesView: View {
    let site: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NotesList(site: site) {}
            .navigationTitle("\(site) Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
    }
}

/// Notes still on this device, then those on the Mac. Reading them doesn't
/// need the site to be running.
struct NotesList<Header: View>: View {
    let site: String
    /// With something above the notes, "No Notes" is a row and not the screen.
    var hasHeader = false
    @ViewBuilder let header: Header

    @Environment(Store.self) private var store
    @State private var notes: [SiteNote]?
    @State private var error: String?

    var body: some View {
        let waiting = store.waiting(for: site)

        List {
            header
            if !waiting.isEmpty {
                Section("Waiting for Your Mac") {
                    ForEach(waiting) { item in
                        NavigationLink {
                            NoteDetail(note: item.upload.note) { item.upload.picture }
                        } label: {
                            NoteRow(note: item.upload.note)
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { store.remove(item) }
                        }
                    }
                }
            }
            if let notes, !notes.isEmpty {
                Section {
                    ForEach(notes) { note in
                        NavigationLink {
                            NoteDetail(note: note) { try? await store.mac?.picture(of: note.id, site: site) }
                        } label: {
                            NoteRow(note: note)
                        }
                        .swipeActions {
                            Button("Done", systemImage: "checkmark") { markDone(note) }
                                .tint(.green)
                        }
                    }
                } header: {
                    Text("On Your Mac")
                } footer: {
                    Text("Claude can read these in the project. They leave this list once they're done.")
                }
            }
            if hasHeader, waiting.isEmpty, notes?.isEmpty == true {
                Section { Text("No notes").foregroundStyle(.secondary) }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await load() } }
                }
            }
        }
        .overlay {
            if !hasHeader, waiting.isEmpty, error == nil {
                if notes == nil {
                    ProgressView()
                } else if notes?.isEmpty == true {
                    ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Tap New Note on a page to write one."))
                }
            }
        }
        .refreshable { await load() }
        // Again when a waiting note reaches the Mac.
        .task(id: waiting.count) { await load() }
    }

    private func load() async {
        guard let mac = store.mac else { return }
        do {
            notes = try await mac.notes(site)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func markDone(_ note: SiteNote) {
        Task {
            do {
                try await store.mac?.markDone(note.id, site: site)
                notes?.removeAll { $0.id == note.id }
                await store.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private extension SiteNote {
    /// The note as read: marks of a note that's still here are separate, and
    /// ones on the Mac are already in its text.
    var fullText: String {
        let lines = marks.enumerated().map { "\($0.offset + 1). \($0.element.text)" }
        return ([text] + lines).filter { !$0.isEmpty }.joined(separator: "\n")
            // Where each mark is, which the picture already shows.
            .replacing(/\ \(\d+% across, \d+% down\)/, with: "")
            .replacing("\n\n1. ", with: "\n1. ")
    }

    var place: String {
        switch page {
        case "": return "No page"
        case "/": return "Home page"
        default: return page
        }
    }

    var details: String {
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return width.isEmpty ? "\(place), \(time)" : "\(place), \(width) wide, \(time)"
    }
}

private struct NoteRow: View {
    let note: SiteNote

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.fullText).lineLimit(3)
            Text("\(note.place), \(note.date.formatted(.relative(presentation: .named)))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct NoteDetail: View {
    let note: SiteNote
    let picture: () async -> Data?
    @State private var image: UIImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(note.fullText).textSelection(.enabled)
                Text(note.details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.quaternary) }
                        .accessibilityLabel("Screenshot")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .task { image = await picture().flatMap(UIImage.init(data:)) }
    }
}
