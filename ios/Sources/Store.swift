import SwiftUI

/// A note this device hasn't managed to send yet.
struct WaitingNote: Codable, Identifiable {
    let site: String
    let upload: NoteUpload
    /// Where it goes. Missing in notes from before there could be several Macs.
    var mac: URL?
    var id: UUID { upload.note.id }
}

@MainActor
@Observable
final class Store {
    /// The Mac on screen. Each has its own sites and notes.
    private(set) var mac: Mac?
    private(set) var macs: [Mac] = []
    private var names: [String: String] = [:]
    private(set) var sites: [PhoneSite] = []
    private(set) var waiting: [WaitingNote] = []
    private(set) var problem: Mac.Problem?
    private(set) var hasLoaded = false
    /// The site on screen, by name.
    var selection: String?
    /// Goes up when the site on screen is stopped, so it's shown afresh.
    private(set) var visit = 0

    private var isSending = false
    private static let macKey = "mac", macsKey = "macs", namesKey = "macNames"
    private static let outbox = URL.applicationSupportDirectory.appending(path: "Waiting", directoryHint: .isDirectory)

    init() {
        let defaults = UserDefaults.standard
        mac = defaults.string(forKey: Self.macKey).flatMap(Mac.address(from:)).map(Mac.init)
        macs = (defaults.stringArray(forKey: Self.macsKey) ?? []).compactMap(Mac.address(from:)).map(Mac.init)
        if let mac, !macs.contains(mac) { macs.append(mac) }
        names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        loadSites()
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.outbox, includingPropertiesForKeys: nil)) ?? []
        waiting = files
            .compactMap { try? PhoneCoding.decoder.decode(WaitingNote.self, from: Data(contentsOf: $0)) }
            .map { note in
                var note = note
                note.mac = note.mac ?? mac?.address
                return note
            }
            .sorted { $0.upload.note.date > $1.upload.note.date }
    }

    // MARK: - Macs

    @discardableResult
    func connect(to text: String) -> Bool {
        guard let address = Mac.address(from: text) else { return false }
        show(Mac(address: address))
        return true
    }

    func show(_ mac: Mac) {
        guard mac != self.mac else { return }
        if !macs.contains(mac) { macs.append(mac) }
        self.mac = mac
        saveMacs()
        selection = nil
        problem = nil
        hasLoaded = false
        loadSites()
        Task { await refresh() }
    }

    /// Takes the Mac on screen off the list and shows another, if there is one.
    func forgetMac() {
        guard let mac else { return }
        macs.removeAll { $0 == mac }
        names[mac.address.absoluteString] = nil
        UserDefaults.standard.removeObject(forKey: Self.sitesKey(mac))
        try? FileManager.default.removeItem(at: Self.snapshots(of: mac))
        self.mac = nil
        if let next = macs.first { return show(next) }
        saveMacs()
        sites = []
        selection = nil
        problem = nil
    }

    func name(of mac: Mac) -> String {
        names[mac.address.absoluteString] ?? mac.address.host()?.split(separator: ".").first.map(String.init) ?? "Mac"
    }

    private func saveMacs() {
        UserDefaults.standard.set(mac?.address.absoluteString, forKey: Self.macKey)
        UserDefaults.standard.set(macs.map(\.address.absoluteString), forKey: Self.macsKey)
        UserDefaults.standard.set(names, forKey: Self.namesKey)
    }

    /// The last list, so notes can be read and written while the Mac is away.
    private func loadSites() {
        let data = mac.flatMap { UserDefaults.standard.data(forKey: Self.sitesKey($0)) }
        sites = data.flatMap { try? PhoneCoding.decoder.decode([PhoneSite].self, from: $0) } ?? []
    }

    private static func sitesKey(_ mac: Mac) -> String { "sites " + mac.address.absoluteString }

    func refresh() async {
        guard let mac else { return }
        do {
            let sites = try await mac.sites()
            // Another Mac may have been chosen while this one answered.
            guard mac == self.mac else { return }
            if sites != self.sites { self.sites = sites }
            UserDefaults.standard.set(try? PhoneCoding.encoder.encode(sites), forKey: Self.sitesKey(mac))
            problem = nil
            hasLoaded = true
            if let name = try? await mac.name(), macs.contains(mac), names[mac.address.absoluteString] != name {
                names[mac.address.absoluteString] = name
                saveMacs()
            }
        } catch {
            if mac == self.mac { report(error) }
        }
        await sendWaiting()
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
        if message == nil, selection == site.name { visit += 1 }
        return message
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        problem = error as? Mac.Problem ?? .other(error.localizedDescription)
        hasLoaded = true
    }

    // MARK: - Snapshots

    /// How the site looked last time, to show without starting it.
    func snapshotFile(for site: String) -> URL? {
        mac.map { Self.snapshots(of: $0).appending(path: site + ".jpg") }
    }

    private static func snapshots(of mac: Mac) -> URL {
        URL.cachesDirectory.appending(path: "Snapshots/\(mac.address.host() ?? "")-\(mac.address.port ?? 443)", directoryHint: .isDirectory)
    }

    // MARK: - Notes

    func waiting(for site: String) -> [WaitingNote] { waitingHere.filter { $0.site == site } }

    /// Notes waiting for the Mac on screen.
    var waitingHere: [WaitingNote] { waiting.filter { $0.mac == mac?.address } }

    func noteCount(for site: PhoneSite) -> Int { site.notes + waiting(for: site.name).count }

    /// Kept on this device first, so a note is never lost to a sleeping Mac.
    func add(_ upload: NoteUpload, site: String) throws {
        let note = WaitingNote(site: site, upload: upload, mac: mac?.address)
        try FileManager.default.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        try PhoneCoding.encoder.encode(note).write(to: Self.file(for: note), options: .atomic)
        waiting.insert(note, at: 0)
        Task { await refresh() }
    }

    func remove(_ note: WaitingNote) {
        try? FileManager.default.removeItem(at: Self.file(for: note))
        waiting.removeAll { $0.id == note.id }
    }

    /// To every Mac, not only the one on screen.
    private func sendWaiting() async {
        guard !isSending, !waiting.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        for mac in macs {
            // It just didn't answer, so don't wait for it again.
            if mac == self.mac, problem != nil { continue }
            var sent = false
            for note in waiting.reversed() where note.mac == mac.address {
                do {
                    try await mac.save(note.upload, site: note.site)
                    remove(note)
                    sent = true
                } catch Mac.Problem.other {
                    continue // About this note only, such as a deleted site.
                } catch {
                    if mac == self.mac { report(error) }
                    break
                }
            }
            if sent, let sites = try? await mac.sites(), mac == self.mac { self.sites = sites }
        }
    }

    private static func file(for note: WaitingNote) -> URL {
        outbox.appending(path: note.id.uuidString + ".json")
    }
}
