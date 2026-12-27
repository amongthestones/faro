import Foundation

// What the phone page's process and the iPhone and iPad app say to each
// other. This file is compiled into both.

/// The Mac's name as its owner knows it, to tell several apart.
struct PhoneMac: Codable {
    let name: String
}

struct PhoneSite: Codable, Hashable, Identifiable {
    let name: String
    let isRunning: Bool
    /// Started by Claude or in a terminal, so ask before stopping.
    let isStartedElsewhere: Bool
    /// Notes not marked done yet.
    let notes: Int

    var id: String { name }
}

/// What a tap on a site leads to: a link, a question, or the reason there is
/// no link.
struct PhoneOpenResult: Codable, Equatable {
    var url: String?
    /// Running in a way the phone can't open. Restarting could interrupt a
    /// Claude session, so ask first.
    var needsRestart = false
    var error: String?
}

/// Something to fix on a page, written while looking at it.
struct SiteNote: Codable, Hashable, Identifiable {
    /// A spot on the screenshot, as fractions of its width and height.
    struct Mark: Codable, Hashable, Identifiable {
        var id = UUID()
        var x: Double
        var y: Double
        var text: String
    }

    var id = UUID()
    var text: String
    var marks: [Mark] = []
    /// Path on the site, like `/contacto/`.
    var page: String
    /// Width of the page in points, like `402`.
    var width: String
    var device: String
    var date = Date()
}

struct NoteUpload: Codable {
    let note: SiteNote
    /// JPEG, with the marks drawn on it.
    let picture: Data?
}

enum PhoneCoding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
