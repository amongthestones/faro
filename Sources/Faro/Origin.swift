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

/// This Mac's Tailscale IPv4 address, so a server bound with `--host` can be
/// opened from a phone on the tailnet.
///
/// The IP rather than the MagicDNS name: Vite rejects requests whose Host
/// header is a name it doesn't know ("Blocked request. This host is not
/// allowed"), but always accepts IP addresses. The name would need
/// `server.allowedHosts` in every project.
enum Tailnet {
    private static let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

    /// Blocking: call from a background task.
    static func address() -> String? {
        guard FileManager.default.isExecutableFile(atPath: cli),
              // The app binary acts as a CLI only when it sees a terminal;
              // without TERM it tries to launch the GUI and fails.
              let result = try? Subprocess.run(cli, ["status", "--json"], timeout: 3, environment: ["TERM": "dumb"]),
              result.status == 0,
              let json = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any],
              let me = json["Self"] as? [String: Any],
              let ips = me["TailscaleIPs"] as? [String]
        else { return nil }

        return ips.first { $0.contains(".") }
    }
}

/// This Mac's address on the local network, for a phone on the same Wi-Fi
/// that isn't on the tailnet.
enum LocalNetwork {
    /// IPv4 on the first `en` interface that has one, skipping link-local.
    static func address() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var candidates: [(name: String, ip: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (entry.ifa_flags & UInt32(IFF_UP)) != 0
            else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let ip = String(cString: host)
            guard !ip.hasPrefix("169.254.") else { continue }
            candidates.append((name, ip))
        }
        return candidates.sorted { $0.name < $1.name }.first?.ip
    }
}

/// A way for the phone to reach this Mac.
struct PhoneRoute: Hashable, Identifiable {
    enum Kind: String {
        case wifi = "Wi-Fi"
        case tailscale = "Tailscale"
    }

    let kind: Kind
    let url: String

    var id: String { kind.rawValue }
}
