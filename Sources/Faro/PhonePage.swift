import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers

/// The phone page: every site in one list at one address. Tapping a site
/// opens it, starting it first if needed.
///
/// It runs as its own process (`Faro --phone-page`, kept up by launchd)
/// because the app quits with its window. It listens on this Mac only;
/// Tailscale Serve puts it on the tailnet over HTTPS, so nobody else on the
/// same Wi-Fi can reach it.
enum PhonePage {
    static let argument = "--phone-page"
    /// Turns the page on without the window, for a Mac reached over SSH.
    static let turnOnArgument = "--turn-on-phone-page"
    static let port: UInt16 = 4400
    static let target = "http://127.0.0.1:\(port)"

    static func run() -> Never {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        guard let listener = try? NWListener(using: parameters) else { exit(1) }
        listener.stateUpdateHandler = { state in
            // launchd starts it again, by which time the port may be free.
            if case .failed(let error) = state {
                FileHandle.standardError.write(Data("Phone page stopped: \(error)\n".utf8))
                exit(1)
            }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global(qos: .userInitiated))
            receive(on: connection, buffer: Data())
        }
        listener.start(queue: .main)
        dispatchMain()
    }

    // MARK: - HTTP

    /// Room for a large screenshot.
    private static let maximumBody = 30_000_000

    private static func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, error in
            let buffer = buffer + (data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let request = PhoneRequest(head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
                let body = buffer[end.upperBound...]
                let length = request?.contentLength ?? 0
                guard length <= maximumBody else { return connection.cancel() }
                if body.count < length, !isComplete, error == nil {
                    return receive(on: connection, buffer: buffer)
                }
                Task {
                    let response = await respond(to: request, body: Data(body.prefix(length)))
                    connection.send(content: response.data, completion: .contentProcessed { _ in connection.cancel() })
                }
            } else if isComplete || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                receive(on: connection, buffer: buffer)
            }
        }
    }

    static func respond(to request: PhoneRequest?, body: Data = Data()) async -> PhoneResponse {
        guard let request else { return .init(status: "400 Bad Request") }
        guard request.isAllowed else { return .init(status: "403 Forbidden") }

        switch (request.method, request.path) {
        case ("GET", "/"):
            return .init(type: "text/html; charset=utf-8", body: Data(phonePageHTML.utf8))
        case ("GET", "/icon.png"):
            guard let icon else { return .init(status: "404 Not Found") }
            return .init(type: "image/png", body: icon)
        case ("GET", "/mac"):
            return json(PhoneMac(name: Host.current().localizedName ?? "Mac"))
        case ("GET", "/sites"):
            return json(await SiteOpener.shared.list())
        case ("POST", "/open"):
            guard let name = request.query["site"] else { return .init(status: "400 Bad Request") }
            return json(await SiteOpener.shared.open(name, restart: request.query["restart"] == "1"))
        case ("POST", "/stop"):
            guard let name = request.query["site"] else { return .init(status: "400 Bad Request") }
            return json(await SiteOpener.shared.stop(name))
        case (_, "/notes"), (_, "/notes/picture"), (_, "/notes/done"):
            guard let site = Sites.scan().first(where: { $0.name == request.query["site"] }) else {
                return .init(status: "404 Not Found")
            }
            return notes(request, body: body, notes: SiteNotes(site: site.path))
        default:
            return .init(status: "404 Not Found")
        }
    }

    private static func notes(_ request: PhoneRequest, body: Data, notes: SiteNotes) -> PhoneResponse {
        let id = request.query["id"].flatMap(UUID.init)
        do {
            switch (request.method, request.path) {
            case ("GET", "/notes"):
                return json(notes.list())
            case ("POST", "/notes"):
                guard let upload = try? PhoneCoding.decoder.decode(NoteUpload.self, from: body) else {
                    return .init(status: "400 Bad Request")
                }
                try notes.save(upload)
                return json(true)
            case ("GET", "/notes/picture"):
                guard let id, let picture = notes.picture(of: id) else { return .init(status: "404 Not Found") }
                return .init(type: "image/jpeg", body: picture)
            case ("POST", "/notes/done"):
                guard let id else { return .init(status: "400 Bad Request") }
                try notes.markDone(id)
                return json(true)
            default:
                return .init(status: "405 Method Not Allowed")
            }
        } catch {
            return .init(status: "500 Internal Server Error", body: Data(error.localizedDescription.utf8))
        }
    }

    private static func json(_ value: some Encodable) -> PhoneResponse {
        .init(type: "application/json", body: (try? PhoneCoding.encoder.encode(value)) ?? Data())
    }

    /// The app icon at Home Screen size.
    private static let icon: Data? = {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 180,
              ] as CFDictionary)
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }()
}

struct PhoneRequest {
    let method: String
    let path: String
    let query: [String: String]
    /// Names in lowercase.
    let headers: [String: String]

    init?(head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, let url = URLComponents(string: String(first[1])) else { return nil }
        method = String(first[0])
        path = url.path
        query = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
        headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }) { first, _ in first }
    }

    var contentLength: Int { headers["content-length"].flatMap(Int.init).map { max($0, 0) } ?? 0 }

    /// Any web page open in this Mac's browser can send requests to a local
    /// port. Asking for the Tailscale name stops pages that point their own
    /// domain here, and the extra header stops the rest from starting sites:
    /// a browser only sends it from our own page.
    var isAllowed: Bool {
        let host = (headers["host"] ?? "").split(separator: ":").first ?? ""
        guard host.hasSuffix(".ts.net") else { return false }
        return method == "GET" || headers["x-faro"] == "1"
    }
}

struct PhoneResponse {
    var status = "200 OK"
    var type = "text/plain"
    var body = Data()

    var data: Data {
        Data("""
        HTTP/1.1 \(status)\r
        Content-Type: \(type)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        X-Frame-Options: DENY\r
        Connection: close\r
        \r

        """.utf8) + body
    }
}

// MARK: - Sites

actor SiteOpener {
    static let shared = SiteOpener()

    /// A second tap waits for the first instead of starting a second server.
    private var opening: [String: Task<PhoneOpenResult, Never>] = [:]

    func list() async -> [PhoneSite] {
        let sites = Sites.scan()
        let rows = (try? await ServerScan.rows(sites: sites)) ?? []
        return sites.map { site in
            let servers = rows.filter { $0.site == site }
            return PhoneSite(
                name: site.name,
                isRunning: !servers.isEmpty,
                isStartedElsewhere: servers.contains { $0.origin != .faro },
                notes: SiteNotes(site: site.path).count
            )
        }
    }

    func stop(_ name: String) async -> PhoneOpenResult {
        // A site still starting would come up right after being stopped.
        if let task = opening[name] { _ = await task.value }
        return await Task.detached(priority: .userInitiated) {
            do {
                for server in try await ServerScan.rows(sites: Sites.scan()) where server.site?.name == name {
                    try Actions.stop(pid: server.pid, expectedCommand: server.fullCommand)
                }
                return PhoneOpenResult()
            } catch {
                return PhoneOpenResult(error: "\(name) didn't stop: \(error.localizedDescription)")
            }
        }.value
    }

    func open(_ name: String, restart: Bool) async -> PhoneOpenResult {
        if let task = opening[name] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { await Self.link(name, restart: restart) }
        opening[name] = task
        defer { opening[name] = nil }
        return await task.value
    }

    private static func link(_ name: String, restart: Bool) async -> PhoneOpenResult {
        let sites = Sites.scan()
        guard let site = sites.first(where: { $0.name == name }) else {
            return PhoneOpenResult(error: "\(name) isn't in the sites folder anymore.")
        }
        func servers() async throws -> [ListenerRow] {
            try await ServerScan.rows(sites: sites).filter { $0.site == site }
        }
        do {
            var running = try await servers()
            if running.isEmpty || restart {
                for server in running {
                    try Actions.stop(pid: server.pid, expectedCommand: server.fullCommand)
                }
                try Sites.start(site, port: site.port)
                // Look again: a custom script may have picked its own port.
                running = try await servers()
            }
            guard let server = running.first else {
                return PhoneOpenResult(error: "\(name) started, then stopped. Its log on the Mac says why.")
            }
            switch PhoneLink.connect(site, to: server) {
            case .failure(let error): return PhoneOpenResult(error: error.localizedDescription)
            case .success(.refused(let url)):
                return restart ? PhoneOpenResult(url: url) : PhoneOpenResult(needsRestart: true)
            case .success(.noAnswer): return PhoneOpenResult(error: "\(name) isn't answering.")
            // An error page is still worth seeing: it says what broke.
            case .success(let check): return PhoneOpenResult(url: check.url)
            }
        } catch {
            return PhoneOpenResult(error: "\(name): \(error.localizedDescription)")
        }
    }
}

// MARK: - On and off

/// Turns the page on and off: a launch agent for the process, and a Tailscale
/// Serve entry for the address.
@MainActor
final class PhonePageSwitch: ObservableObject {
    @Published private(set) var isOn = FileManager.default.fileExists(atPath: plistPath)
    @Published private(set) var isBusy = false
    @Published private(set) var lastError: String?

    nonisolated static let label = "com.amongthestones.faro.phone-page"
    /// The page's port on the tailnet, kept so the address on the phone stays
    /// right. Chosen when the page is turned on.
    nonisolated static var publicPort: Int {
        get { UserDefaults.standard.object(forKey: "phonePagePort") as? Int ?? 8443 }
        set { UserDefaults.standard.set(newValue, forKey: "phonePagePort") }
    }
    nonisolated static let plistPath = ("~/Library/LaunchAgents/\(label).plist" as NSString).expandingTildeInPath

    static func url(for tailnet: TailnetStatus?) -> String? {
        tailnet?.name.map { "https://\($0):\(publicPort)" }
    }

    func set(_ on: Bool) {
        isBusy = true
        lastError = nil
        Task {
            let error = await Task.detached { () -> String? in
                do {
                    try on ? Self.turnOn() : Self.turnOff()
                    return nil
                } catch {
                    if on { try? Self.turnOff() }
                    return error.localizedDescription
                }
            }.value
            lastError = error
            isOn = FileManager.default.fileExists(atPath: Self.plistPath)
            isBusy = false
        }
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
    }

    nonisolated static func turnOn() throws {
        guard let executable = Bundle.main.executablePath else { return }
        try? FileManager.default.createDirectory(atPath: Sites.logDirectory, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, PhonePage.argument],
            "RunAtLoad": true,
            "KeepAlive": true,
            // Sites started from the phone outlive the page's process.
            "AbandonProcessGroup": true,
            "ProcessType": "Interactive",
            "StandardErrorPath": (Sites.logDirectory as NSString).appendingPathComponent("phone-page.log"),
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(
            atPath: (plistPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: plistPath))

        _ = try? Subprocess.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
        let start = try Subprocess.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plistPath])
        guard start.status == 0 else { throw Problem(errorDescription: "Couldn't start the phone page: \(start.stderrString)") }
        let config = try Tailnet.run(["serve", "status", "--json"])
        // Without the list, serving could replace someone else's entry.
        guard config.status == 0 else { throw Problem(errorDescription: "Tailscale didn't say which addresses are in use: \(config.stderrString)") }
        publicPort = config.stdout.servePort(for: PhonePage.target, preferring: publicPort)
        let serve = try Tailnet.run(["serve", "--bg", "--https=\(publicPort)", PhonePage.target])
        guard serve.status == 0 else { throw Problem(errorDescription: "Tailscale couldn't serve the page: \(serve.stderrString)") }
    }

    nonisolated static func turnOff() throws {
        _ = try? Subprocess.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
        if FileManager.default.fileExists(atPath: plistPath) {
            try FileManager.default.removeItem(atPath: plistPath)
        }
        // Only Faro's own entry: the port may have gone to something else.
        guard let config = try? Tailnet.run(["serve", "status", "--json"]),
              config.stdout.servePorts(for: PhonePage.target).contains(publicPort)
        else { return }
        _ = try? Tailnet.run(["serve", "--https=\(publicPort)", "off"])
    }
}
