import Foundation

/// Requests to the Mac's phone page.
struct Mac: Hashable {
    let address: URL

    enum Problem: LocalizedError, Equatable {
        /// The name doesn't resolve: Tailscale answers for it, so it's
        /// probably off on this device.
        case noTailscale
        case noAnswer
        case other(String)

        var errorDescription: String? {
            switch self {
            case .noTailscale: return "Tailscale seems to be off on this device. Turn it on and try again."
            case .noAnswer: return "The Mac may be asleep, or Tailscale or Faro's phone page may be off there."
            case .other(let text): return text
            }
        }
    }

    /// Accepts what a person might type: with or without https and the port.
    static func address(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), parts.scheme == "https",
              let host = parts.host, host.hasSuffix(".ts.net")
        else { return nil }
        parts.port = parts.port ?? 8443
        parts.path = ""
        parts.query = nil
        return parts.url
    }

    func name() async throws -> String {
        let mac: PhoneMac = try await get("/mac")
        return mac.name
    }

    func sites() async throws -> [PhoneSite] { try await get("/sites") }

    func open(_ site: String, restart: Bool) async throws -> PhoneOpenResult {
        // A cold start can take half a minute.
        try await send("POST", "/open", ["site": site, "restart": restart ? "1" : "0"], timeout: 70)
    }

    func stop(_ site: String) async throws -> PhoneOpenResult {
        try await send("POST", "/stop", ["site": site], timeout: 40)
    }

    func notes(_ site: String) async throws -> [SiteNote] { try await get("/notes", ["site": site]) }

    func picture(of note: UUID, site: String) async throws -> Data {
        try await data("GET", "/notes/picture", ["site": site, "id": note.uuidString])
    }

    func save(_ upload: NoteUpload, site: String) async throws {
        let body = try PhoneCoding.encoder.encode(upload)
        let _: Bool = try await send("POST", "/notes", ["site": site], body: body, timeout: 60)
    }

    func markDone(_ note: UUID, site: String) async throws {
        let _: Bool = try await send("POST", "/notes/done", ["site": site, "id": note.uuidString])
    }

    // MARK: -

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await send("GET", path, query)
    }

    private func send<T: Decodable>(
        _ method: String, _ path: String, _ query: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 10
    ) async throws -> T {
        let data = try await data(method, path, query, body: body, timeout: timeout)
        do {
            return try PhoneCoding.decoder.decode(T.self, from: data)
        } catch {
            throw Problem.other("Faro on the Mac and this app don't match. Update both.")
        }
    }

    private func data(
        _ method: String, _ path: String, _ query: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 10
    ) async throws -> Data {
        #if DEBUG
        // For the UI tests: the same Mac, asleep.
        if UserDefaults.standard.bool(forKey: "pretendAway") { throw Problem.noAnswer }
        #endif
        var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // "+" is legal in a query, but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("1", forHTTPHeaderField: "X-Faro")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return data
            // Tailscale on the Mac answers, but the phone page doesn't.
            case 502: throw Problem.noAnswer
            case 404: throw Problem.other("The Mac can't find that anymore.")
            case let code: throw Problem.other("The Mac answered with error \(code).")
            }
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet: throw Problem.noTailscale
            default: throw Problem.noAnswer
            }
        }
    }
}
