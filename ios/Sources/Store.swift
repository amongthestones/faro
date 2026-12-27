import SwiftUI

/// A note this device hasn't managed to send yet.
struct WaitingNote: Codable, Identifiable {
    let site: String
    let upload: NoteUpload
    var id: UUID { upload.note.id }
}

@MainActor
@Observable
final class Store {
    private(set) var mac: Mac?
    private(set) var sites: [PhoneSite] = []
    private(set) var waiting: [WaitingNote] = []
    private(set) var problem: Mac.Problem?
    private(set) var hasLoaded = false
    /// The site on screen, by name.
    var selection: String?

    private var isSending = false
    private static let macKey = "mac", sitesKey = "sites"
    private static let outbox = URL.applicationSupportDirectory.appending(path: "Waiting", directoryHint: .isDirectory)

    init() {
        mac = UserDefaults.standard.string(forKey: Self.macKey).flatMap(Mac.address(from:)).map(Mac.init)
        // The last list, so notes can be read and written while the Mac is away.
        if let data = UserDefaults.standard.data(forKey: Self.sitesKey) {
            sites = (try? PhoneCoding.decoder.decode([PhoneSite].self, from: data)) ?? []
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.outbox, includingPropertiesForKeys: nil)) ?? []
        waiting = files
            .compactMap { try? PhoneCoding.decoder.decode(WaitingNote.self, from: Data(contentsOf: $0)) }
            .sorted { $0.upload.note.date > $1.upload.note.date }
    }

    @discardableResult
    func connect(to text: String) -> Bool {
        guard let address = Mac.address(from: text) else { return false }
        UserDefaults.standard.set(address.absoluteString, forKey: Self.macKey)
        mac = Mac(address: address)
        hasLoaded = false
        Task { await refresh() }
        return true
    }

    func forgetMac() {
        UserDefaults.standard.removeObject(forKey: Self.macKey)
        UserDefaults.standard.removeObject(forKey: Self.sitesKey)
        mac = nil
        sites = []
        selection = nil
        problem = nil
    }

    func refresh() async {
        guard let mac else { return }
        do {
            let sites = try await mac.sites()
            if sites != self.sites { self.sites = sites }
            UserDefaults.standard.set(try? PhoneCoding.encoder.encode(sites), forKey: Self.sitesKey)
            problem = nil
            hasLoaded = true
            await sendWaiting()
        } catch {
            report(error)
        }
    }

    func stop(_ site: PhoneSite) async -> String? {
        guard let mac else { return nil }
        var message: String?
        do {
            message = try await mac.stop(site.name).error
        } catch {
            message = error.localizedDescription
        }
        await refresh()
        return message
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        problem = error as? Mac.Problem ?? .other(error.localizedDescription)
        hasLoaded = true
    }

    // MARK: - Notes

    func waiting(for site: String) -> [WaitingNote] { waiting.filter { $0.site == site } }

    func noteCount(for site: PhoneSite) -> Int { site.notes + waiting(for: site.name).count }

    /// Kept on this device first, so a note is never lost to a sleeping Mac.
    func add(_ upload: NoteUpload, site: String) throws {
        let note = WaitingNote(site: site, upload: upload)
        try FileManager.default.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        try PhoneCoding.encoder.encode(note).write(to: Self.file(for: note), options: .atomic)
        waiting.insert(note, at: 0)
        Task { await refresh() }
    }

    func remove(_ note: WaitingNote) {
        try? FileManager.default.removeItem(at: Self.file(for: note))
        waiting.removeAll { $0.id == note.id }
    }

    private func sendWaiting() async {
        guard let mac, !isSending, !waiting.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        var sent = false
        for note in waiting.reversed() {
            do {
                try await mac.save(note.upload, site: note.site)
                remove(note)
                sent = true
            } catch Mac.Problem.other {
                continue // About this note only, such as a deleted site.
            } catch {
                return report(error)
            }
        }
        if sent, let sites = try? await mac.sites() { self.sites = sites }
    }

    private static func file(for note: WaitingNote) -> URL {
        outbox.appending(path: note.id.uuidString + ".json")
    }
}
