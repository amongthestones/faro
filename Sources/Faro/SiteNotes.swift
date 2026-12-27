import Foundation

/// Notes from the phone, one Markdown file each in the project's `.faro`
/// folder, next to a screenshot. Claude reads them there and moves them to
/// `done` once they're fixed.
struct SiteNotes {
    let site: String

    private var root: String { (site as NSString).appendingPathComponent(".faro") }
    var folder: String { (root as NSString).appendingPathComponent("notes") }
    private var doneFolder: String { (root as NSString).appendingPathComponent("done") }

    /// What to paste into Claude Code.
    static let prompt = "Fix the notes in .faro/notes. Read .faro/README.md first."

    var count: Int { files(in: folder).count }

    func list() -> [SiteNote] {
        files(in: folder)
            .compactMap { Self.parse(read($0, in: folder)) }
            .sorted { $0.date > $1.date }
    }

    func picture(of id: UUID) -> Data? {
        guard let file = file(of: id, in: folder) else { return nil }
        return FileManager.default.contents(atPath: path(picture(for: file), in: folder))
    }

    /// Saving the same note twice changes nothing: the phone sends again when
    /// it didn't hear back.
    func save(_ upload: NoteUpload) throws {
        guard file(of: upload.note.id, in: folder) == nil, file(of: upload.note.id, in: doneFolder) == nil else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let readme = path("README.md", in: root)
        if !FileManager.default.fileExists(atPath: readme) {
            try Self.readme.write(toFile: readme, atomically: true, encoding: .utf8)
        }
        keepOutOfGit()

        let file = Self.fileName(for: upload.note)
        // The picture first, so a note never points to one that isn't there.
        if let picture = upload.picture {
            try picture.write(to: URL(fileURLWithPath: path(self.picture(for: file), in: folder)), options: .atomic)
        }
        try Self.markdown(upload.note, picture: upload.picture == nil ? nil : self.picture(for: file))
            .write(toFile: path(file, in: folder), atomically: true, encoding: .utf8)
    }

    func markDone(_ id: UUID) throws {
        guard let file = file(of: id, in: folder) else { return }
        try FileManager.default.createDirectory(atPath: doneFolder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: path(file, in: folder), toPath: path(file, in: doneFolder))
        try? FileManager.default.moveItem(
            atPath: path(picture(for: file), in: folder), toPath: path(picture(for: file), in: doneFolder))
    }

    // MARK: - Files

    private func path(_ file: String, in folder: String) -> String {
        (folder as NSString).appendingPathComponent(file)
    }

    private func picture(for file: String) -> String {
        (file as NSString).deletingPathExtension + ".jpg"
    }

    private func files(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".md") }
    }

    private func file(of id: UUID, in folder: String) -> String? {
        files(in: folder).first { $0.hasSuffix("-\(id.uuidString.lowercased()).md") }
    }

    private func read(_ file: String, in folder: String) -> String {
        (try? String(contentsOfFile: path(file, in: folder), encoding: .utf8)) ?? ""
    }

    private static func fileName(for note: SiteNote) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "\(formatter.string(from: note.date))-\(note.id.uuidString.lowercased()).md"
    }

    /// Ignored through the repository's own exclude file, so nothing in the
    /// project changes and nobody else sees it.
    private func keepOutOfGit() {
        guard let result = try? Subprocess.run("/usr/bin/git", ["-C", site, "rev-parse", "--git-path", "info/exclude"]),
              result.status == 0
        else { return }
        let relative = result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        let file = URL(fileURLWithPath: relative, relativeTo: URL(fileURLWithPath: site, isDirectory: true))
        let current = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard !current.split(separator: "\n").contains(".faro/") else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let separator = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
        try? (current + separator + ".faro/\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: - Markdown

    static func markdown(_ note: SiteNote, picture: String?) -> String {
        func line(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }
        var lines = [
            "---",
            "id: \(note.id.uuidString)",
            "page: \(line(note.page))",
            "width: \(line(note.width))",
            "device: \(line(note.device))",
            "date: \(note.date.ISO8601Format())",
        ]
        if let picture { lines.append("screenshot: \(picture)") }
        lines += ["---", ""]
        if !note.text.isEmpty { lines += [note.text, ""] }
        for (index, mark) in note.marks.enumerated() {
            lines.append("\(index + 1). \(line(mark.text)) (\(Int(mark.x * 100))% across, \(Int(mark.y * 100))% down)")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// Marks come back as part of the text; they're already on the picture.
    static func parse(_ markdown: String) -> SiteNote? {
        let parts = markdown.components(separatedBy: "\n---\n")
        guard parts.count >= 2, parts[0].hasPrefix("---\n") else { return nil }
        var fields: [String: String] = [:]
        for line in parts[0].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let id = fields["id"].flatMap(UUID.init) else { return nil }
        return SiteNote(
            id: id,
            text: parts.dropFirst().joined(separator: "\n---\n").trimmingCharacters(in: .whitespacesAndNewlines),
            page: fields["page"] ?? "/",
            width: fields["width"] ?? "",
            device: fields["device"] ?? "",
            date: fields["date"].flatMap { try? Date($0, strategy: .iso8601) } ?? .distantPast
        )
    }

    static let readme = """
    # Notes from Faro

    Written on an iPhone or iPad while looking at this site's dev server. Each note in `notes/` is a Markdown file with a screenshot of the same name.

    - `page` is the path on the site, and `width` is how wide the page was, in CSS pixels. Check fixes at that width. `402 and 834` means the screenshot shows both widths side by side.
    - Numbered lines match the numbered pins on the screenshot.
    - The screenshot shows how the page looked when the note was written. It may have changed since.
    - When a note is fixed, move its `.md` and `.jpg` to `done/`. If it's unclear, ask before changing anything.

    This folder is ignored by git, through `.git/info/exclude`.

    """
}
