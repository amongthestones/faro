import Foundation

/// Who started a server.
///
/// Claude Code puts `CLAUDECODE=1` and `CLAUDE_PID` in the environment of
/// every command it runs, and a dev server inherits them. If that Claude
/// process is gone, the session that started the server has closed and the
/// server is a leftover nobody is watching.
enum ServerOrigin: Equatable {
    case faro
    case claude
    case claudeClosed
    case terminal

    var isClaude: Bool { self == .claude || self == .claudeClosed }

    var label: String {
        switch self {
        case .faro: return "Started from Faro"
        case .claude: return "Started by Claude, session still open"
        case .claudeClosed: return "Started by Claude, session closed"
        case .terminal: return "Started in a terminal"
        }
    }
}

enum OriginFetcher {
    /// Two `ps` calls per scan: one for every listener's environment, one to
    /// check which Claude sessions are still alive.
    static func fetch(for pids: [Int]) async -> [Int: ServerOrigin] {
        await Task.detached(priority: .utility) {
            let uniquePids = Array(Set(pids)).sorted()
            guard !uniquePids.isEmpty else { return [:] }

            let pidList = uniquePids.map(String.init).joined(separator: ",")
            let output = (try? Subprocess.run("/bin/ps", ["-E", "-ww", "-p", pidList, "-o", "pid=,command="]))?
                .stdoutString ?? ""
            let environments = parse(output)

            let owners = Set(environments.values.compactMap { env -> Int? in
                env["CLAUDECODE"] == "1" ? env["CLAUDE_PID"].flatMap(Int.init) : nil
            })
            let liveOwners = liveClaudeProcesses(among: owners)

            var result: [Int: ServerOrigin] = [:]
            for pid in uniquePids {
                let env = environments[pid] ?? [:]
                if env[Sites.markerVariable] == "1" || env[Sites.legacyMarkerVariable] == "1" {
                    result[pid] = .faro
                } else if env["CLAUDECODE"] == "1" {
                    let owner = env["CLAUDE_PID"].flatMap(Int.init)
                    result[pid] = owner.map(liveOwners.contains) == true ? .claude : .claudeClosed
                } else {
                    result[pid] = .terminal
                }
            }
            return result
        }.value
    }

    /// `ps -E` appends the environment to the command line, space separated.
    /// Only the few variables we look for matter, and none of them hold spaces.
    static func parse(_ output: String) -> [Int: [String: String]] {
        let wanted: Set<String> = ["CLAUDECODE", "CLAUDE_PID", Sites.markerVariable, Sites.legacyMarkerVariable]
        var result: [Int: [String: String]] = [:]
        for line in output.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard let first = words.first, let pid = Int(first) else { continue }
            var env: [String: String] = [:]
            for word in words.dropFirst() {
                guard let eq = word.firstIndex(of: "=") else { continue }
                let key = String(word[..<eq])
                if wanted.contains(key) {
                    env[key] = String(word[word.index(after: eq)...])
                }
            }
            result[pid] = env
        }
        return result
    }

    /// A PID can be reused, so check it still belongs to a Claude process.
    private static func liveClaudeProcesses(among pids: Set<Int>) -> Set<Int> {
        guard !pids.isEmpty else { return [] }
        let pidList = pids.sorted().map(String.init).joined(separator: ",")
        let output = (try? Subprocess.run("/bin/ps", ["-p", pidList, "-o", "pid=,command="]))?.stdoutString ?? ""
        return Set(ProcessDetailsFetcher.parsePsCommands(output).compactMap { pid, command in
            command.contains("claude") ? pid : nil
        })
    }
}

/// A phone or tablet on the tailnet, and whether Tailscale is on there.
struct TailnetDevice: Hashable, Identifiable {
    let name: String
    let isOnline: Bool
    let lastSeen: Date?

    var id: String { name }

    /// Off for over a week: most likely a retired phone still on the tailnet.
    func isRetired(now: Date) -> Bool {
        guard !isOnline, let lastSeen else { return false }
        return now.timeIntervalSince(lastSeen) > 7 * 24 * 3600
    }
}

/// What Tailscale says about this Mac and the phones that could reach it.
struct TailnetStatus: Equatable {
    /// `tailscale status --json` still lists this Mac's addresses while
    /// Tailscale is off, so an address alone doesn't mean it works.
    let isRunning: Bool
    let name: String?
    let ip: String?
    let devices: [TailnetDevice]

    static func parse(_ data: Data, now: Date = Date()) -> TailnetStatus? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = json["BackendState"] as? String
        else { return nil }
        let me = json["Self"] as? [String: Any]
        let peers = (json["Peer"] as? [String: [String: Any]]) ?? [:]
        let usesNames = (json["CurrentTailnet"] as? [String: Any])?["MagicDNSEnabled"] as? Bool ?? false

        let devices = peers.values.compactMap { peer -> TailnetDevice? in
            guard let os = peer["OS"] as? String, ["ios", "android"].contains(os.lowercased()),
                  let name = (peer["DNSName"] as? String)?.split(separator: ".").first
            else { return nil }
            return TailnetDevice(
                name: String(name),
                isOnline: peer["Online"] as? Bool ?? false,
                lastSeen: (peer["LastSeen"] as? String).flatMap(date)
            )
        }
        return TailnetStatus(
            isRunning: state == "Running",
            name: usesNames ? (me?["DNSName"] as? String).map { $0.trimmingCharacters(in: ["."]) }.flatMap { $0.isEmpty ? nil : $0 } : nil,
            ip: (me?["TailscaleIPs"] as? [String])?.first { $0.contains(".") },
            devices: devices.filter { !$0.isRetired(now: now) }.sorted { $0.name < $1.name }
        )
    }

    /// Whole seconds are enough; year 1 is Tailscale's "never".
    private static func date(_ text: String) -> Date? {
        guard !text.hasPrefix("0001"), text.count >= 19 else { return nil }
        return ISO8601DateFormatter().date(from: String(text.prefix(19)) + "Z")
    }
}

enum Tailnet {
    private static let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

    /// Nil when Tailscale isn't installed or doesn't answer.
    ///
    /// Blocking: call from a background task.
    static func status() -> TailnetStatus? {
        guard FileManager.default.isExecutableFile(atPath: cli),
              let result = try? run(["status", "--json"], timeout: 3),
              result.status == 0
        else { return nil }
        return TailnetStatus.parse(result.stdout)
    }

    /// The app binary acts as a CLI only when it sees a terminal; without
    /// TERM it tries to launch the GUI and fails.
    static func run(_ arguments: [String], timeout: TimeInterval = 15) throws -> Subprocess.Output {
        try Subprocess.run(cli, arguments, timeout: timeout, environment: ["TERM": "dumb"])
    }
}

/// A site's address for the phone: https on the tailnet, at the site's own
/// port, whichever port its server is really on.
///
/// Tailscale Serve passes requests on to a server that listens on this Mac
/// only, so nobody else on the same Wi-Fi can reach it.
enum PhoneLink {
    static func url(name: String, port: Int) -> String { "https://\(name):\(port)" }

    /// Points the site's address at a running server and tries it.
    ///
    /// Blocking: call from a background task.
    static func connect(_ site: Site, to server: ListenerRow) -> Result<LinkCheck, PhoneLinkError> {
        guard let tailnet = Tailnet.status(), tailnet.isRunning else { return .failure(.tailscaleOff) }
        guard let name = tailnet.name else { return .failure(.noName) }

        let target = target(for: server)
        do {
            if try Tailnet.run(["serve", "status", "--json"]).stdout.isServing(target, at: "\(name):\(site.port)") == false {
                let result = try Tailnet.run(["serve", "--bg", "--https=\(site.port)", target])
                guard result.status == 0 else { return .failure(.serve(result.stderrString)) }
            }
        } catch {
            return .failure(.serve(error.localizedDescription))
        }
        return .success(LinkCheck.run(url(name: name, port: site.port)))
    }

    static func target(for server: ListenerRow) -> String {
        "http://\(server.binds.hasIPv4 ? "127.0.0.1" : "[::1]"):\(server.port)"
    }
}

extension Data {
    /// Whether `tailscale serve status --json` already has this entry.
    func isServing(_ target: String, at host: String) -> Bool {
        let json = (try? JSONSerialization.jsonObject(with: self)) as? [String: Any]
        let web = json?["Web"] as? [String: [String: Any]]
        let handlers = web?[host]?["Handlers"] as? [String: [String: Any]]
        return handlers?["/"]?["Proxy"] as? String == target
    }

    /// Ports in `tailscale serve status --json` that lead to this target.
    func servePorts(for target: String) -> [Int] {
        let json = (try? JSONSerialization.jsonObject(with: self)) as? [String: Any]
        let web = json?["Web"] as? [String: Any] ?? [:]
        return web.keys.filter { isServing(target, at: $0) }
            .compactMap { $0.split(separator: ":").last.flatMap { Int($0) } }
            .sorted()
    }

    /// The port that already leads to this target, or else the first one from
    /// `preferred` up that nothing is served at.
    func servePort(for target: String, preferring preferred: Int) -> Int {
        let own = servePorts(for: target)
        if own.contains(preferred) { return preferred }
        if let port = own.first { return port }
        let json = (try? JSONSerialization.jsonObject(with: self)) as? [String: Any]
        let taken = json?["TCP"] as? [String: Any] ?? [:]
        var port = preferred
        while taken[String(port)] != nil { port += 1 }
        return port
    }
}

enum PhoneLinkError: LocalizedError, Equatable {
    case tailscaleOff
    case noName
    case serve(String)

    var errorDescription: String? {
        switch self {
        case .tailscaleOff: return "Tailscale is off on this Mac."
        case .noName: return "This Mac has no Tailscale name. Turn on MagicDNS in the Tailscale admin console."
        case .serve(let reason): return "Tailscale couldn't share the site: \(reason)"
        }
    }
}

/// Whether a phone link opens, tried from this Mac. It can't see the phone's
/// side, so Tailscale being off there is reported separately.
enum LinkCheck: Equatable {
    case works(url: String)
    /// Vite turns away names it doesn't know. A server started by Faro is
    /// told this Mac's name, so a restart fixes it.
    case refused(url: String)
    case failing(url: String, code: Int)
    case noAnswer(url: String)

    init(url: String, status: Int) {
        switch status {
        case 200..<400, 401: self = .works(url: url)
        case 403: self = .refused(url: url)
        // 502 is Tailscale saying nothing is there.
        case 0, 502: self = .noAnswer(url: url)
        default: self = .failing(url: url, code: status)
        }
    }

    var url: String {
        switch self {
        case .works(let url), .refused(let url), .failing(let url, _), .noAnswer(let url): return url
        }
    }

    /// The first page of a cold dev server can take several seconds.
    ///
    /// Blocking: call from a background task.
    static func run(_ url: String) -> LinkCheck {
        let result = try? Subprocess.run(
            "/usr/bin/curl",
            ["-s", "-o", "/dev/null", "-m", "20", "--noproxy", "*", "-w", "%{http_code}", url],
            timeout: 22
        )
        return LinkCheck(url: url, status: result.flatMap { Int($0.stdoutString) } ?? 0)
    }
}
