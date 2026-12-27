import AppKit
import Foundation
import UserNotifications

/// A project folder that can run a dev server, whether or not one is running.
///
/// A site is any folder directly under the sites folder whose `package.json`
/// has a `dev` script, or a plain website in a `site` folder. Listeners only show what is already up; sites are
/// what lets a stopped project be started from Faro.
struct Site: Identifiable, Hashable {
    let path: String
    let framework: String?
    let flavor: DevFlavor
    let packageManager: PackageManager
    let hasBuildScript: Bool

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    var logPath: String {
        (Sites.logDirectory as NSString).appendingPathComponent(name + ".log")
    }

    var hasLog: Bool {
        FileManager.default.fileExists(atPath: logPath)
    }

    /// Always the same for a site, so a link saved on the phone keeps working.
    var port: Int { SitePorts.port(for: path) }

    /// Folders a server for this site may run from. A plain site's server is
    /// often started inside `site` itself.
    var serverFolders: [String] {
        flavor == .plain ? [path, (path as NSString).appendingPathComponent("site")] : [path]
    }

    func startArguments(port: Int) -> [String] {
        if flavor == .plain {
            return ["/usr/bin/python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", "site"]
        }
        return [packageManager.rawValue] + packageManager.scriptArguments("dev", extra: flavor.flags(port: port))
    }

    /// What Start runs, for display.
    var startCommand: String { startArguments(port: port).joined(separator: " ") }

    var buildCommand: String {
        ([packageManager.rawValue] + packageManager.scriptArguments("build", extra: [])).joined(separator: " ")
    }
}

/// How a dev script takes a host and port.
enum DevFlavor: Hashable {
    /// Astro, Vite, Nuxt, SvelteKit: `--host 127.0.0.1 --port N`.
    case vite
    /// Next.js: `--hostname 127.0.0.1 --port N`.
    case next
    /// Anything else (a custom server script): `PORT` and `HOST` in the
    /// environment, which most Node servers read.
    case environment
    /// No dev script: the files in `site`, served as they are.
    case plain

    init(devScript: String) {
        let first = devScript.split(separator: " ").first.map(String.init) ?? ""
        switch first {
        case "astro", "vite", "nuxt", "nuxi": self = .vite
        case "next": self = .next
        default: self = .environment
        }
    }

    func flags(port: Int) -> [String] {
        let portFlags = ["--port", String(port)]
        switch self {
        case .vite: return ["--host", "127.0.0.1"] + portFlags
        case .next: return ["--hostname", "127.0.0.1"] + portFlags
        case .environment, .plain: return []
        }
    }
}

enum PackageManager: String, Hashable {
    case npm, yarn, pnpm, bun

    /// From the lockfile in the folder; npm when there is none.
    init(folder: String) {
        let fm = FileManager.default
        func has(_ file: String) -> Bool {
            fm.fileExists(atPath: (folder as NSString).appendingPathComponent(file))
        }
        if has("pnpm-lock.yaml") { self = .pnpm }
        else if has("yarn.lock") { self = .yarn }
        else if has("bun.lockb") || has("bun.lock") { self = .bun }
        else { self = .npm }
    }

    /// npm needs `--` before arguments meant for the script; the others
    /// pass them through.
    func scriptArguments(_ script: String, extra: [String]) -> [String] {
        switch self {
        case .npm: return ["run", script] + (extra.isEmpty ? [] : ["--"] + extra)
        case .yarn: return [script] + extra
        case .pnpm, .bun: return ["run", script] + extra
        }
    }
}

/// What the app is doing to a site, as distinct from whether it is running.
enum SiteActivity: Equatable {
    case starting(port: Int)
    case startFailed(message: String)
    case building
    case buildPassed
    case buildFailed
}

enum SiteError: LocalizedError {
    case launchFailed(reason: String)
    case exited(code: Int32)
    case timedOut
    case portTaken(port: Int, by: String)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let reason):
            return "Could not run the dev script: \(reason)"
        case .exited(let code):
            return "The dev script exited with code \(code) before the server came up"
        case .timedOut:
            return "Still not listening after 30 seconds"
        case .portTaken(let port, let name):
            return "Port \(port) is this site's own, but \(name) is using it. Stop that and start again"
        }
    }
}

/// One port per site, kept for good. A site that moved between ports would
/// leave links on the phone opening some other site.
enum SitePorts {
    static let defaultsKey = "sitePorts"
    /// Above 4321 and the ports Astro tries after it, which servers started
    /// outside Faro use.
    static let first = 4401
    private static let lock = NSLock()

    static func port(for path: String, defaults: UserDefaults = .standard) -> Int {
        lock.lock()
        defer { lock.unlock() }
        // The phone page is a second process handing out ports from the same
        // list, so a lock inside this one isn't enough.
        let file = Darwin.open((NSTemporaryDirectory() as NSString).appendingPathComponent("faro-ports.lock"), O_CREAT | O_RDWR, 0o600)
        flock(file, LOCK_EX)
        defer { close(file) }
        defaults.synchronize()
        var ports = (defaults.dictionary(forKey: defaultsKey) as? [String: Int]) ?? [:]
        if let port = ports[path] { return port }
        let taken = Set(ports.values)
        var port = first
        while taken.contains(port) { port += 1 }
        ports[path] = port
        defaults.set(ports, forKey: defaultsKey)
        defaults.synchronize()
        return port
    }
}

enum Sites {
    static var root: String {
        (Preferences.sitesRoot as NSString).expandingTildeInPath
    }

    static let logDirectory = ("~/Library/Logs/Faro" as NSString).expandingTildeInPath

    /// Set in the environment of every server started from Faro, so the
    /// origin check can tell them apart from terminal and Claude servers.
    static let markerVariable = "FARO"
    /// Servers started before the rename still carry the old marker.
    static let legacyMarkerVariable = "PORT_HARBOR"

    /// Apps launched from Finder get a stripped PATH without
    /// Homebrew, and the package manager needs to find node.
    private static let launchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Parsed `package.json` files by path, kept until the file changes:
    /// the scan runs every few seconds while a window is open.
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (modified: Date, site: Site?)] = [:]

    static func scan() -> [Site] {
        let fm = FileManager.default
        let root = self.root
        guard let children = try? fm.contentsOfDirectory(atPath: root) else { return [] }

        return children
            .filter { !$0.hasPrefix(".") }
            .compactMap { name in
                let folder = (root as NSString).appendingPathComponent(name)
                return site(at: folder) ?? plainSite(at: folder)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// A project with a finished website in `site` and no dev script.
    static func plainSite(at folder: String) -> Site? {
        let index = (folder as NSString).appendingPathComponent("site/index.html")
        guard FileManager.default.fileExists(atPath: index) else { return nil }
        return Site(path: folder, framework: "Plain files", flavor: .plain, packageManager: .npm, hasBuildScript: false)
    }

    private static func site(at folder: String) -> Site? {
        let manifest = (folder as NSString).appendingPathComponent("package.json")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: manifest),
              let modified = attributes[.modificationDate] as? Date
        else { return nil }

        cacheLock.lock()
        if let cached = cache[manifest], cached.modified == modified {
            cacheLock.unlock()
            return cached.site
        }
        cacheLock.unlock()

        let site = parse(manifest: manifest, folder: folder)
        cacheLock.lock()
        cache[manifest] = (modified, site)
        cacheLock.unlock()
        return site
    }

    static func parse(manifest: String, folder: String) -> Site? {
        guard let data = FileManager.default.contents(atPath: manifest),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: String],
              let dev = scripts["dev"]
        else { return nil }

        let dependencies = ((json["dependencies"] as? [String: Any]) ?? [:])
            .merging((json["devDependencies"] as? [String: Any]) ?? [:]) { first, _ in first }
        let known: [(package: String, label: String)] = [
            ("astro", "Astro"), ("next", "Next.js"), ("nuxt", "Nuxt"),
            ("@sveltejs/kit", "SvelteKit"), ("@remix-run/dev", "Remix"),
            ("vite", "Vite"), ("express", "Express"),
        ]
        let framework = known.first { dependencies[$0.package] != nil }?.label

        return Site(
            path: folder,
            framework: framework,
            flavor: DevFlavor(devScript: dev),
            packageManager: PackageManager(folder: folder),
            hasBuildScript: scripts["build"] != nil
        )
    }

    // MARK: - Start

    /// Runs the dev script on the given port, open to this Mac only, and waits until the port is listening, so the caller can refresh once
    /// and see it.
    ///
    /// Blocking: call from a background task.
    static func start(_ site: Site, port: Int) throws {
        // The old server may need a moment to let go of the port on a restart.
        for _ in 0..<10 where isListening(port: port) { Thread.sleep(forTimeInterval: 0.5) }
        if let holder = holder(of: port) {
            throw SiteError.portTaken(port: port, by: holder)
        }

        var extraEnvironment: [String: String] = [:]
        // Vite refuses names it doesn't know. This lets the Mac's Tailscale
        // name in without editing each project's config.
        if let name = Tailnet.status()?.name {
            extraEnvironment["__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS"] = name
        }
        if site.flavor == .environment {
            extraEnvironment["PORT"] = String(port)
            extraEnvironment["HOST"] = "127.0.0.1"
        }
        let process = try launch(site, command: site.startArguments(port: port), environment: extraEnvironment)

        for attempt in 0..<60 {
            if isListening(port: port) { return }
            if !process.isRunning {
                throw SiteError.exited(code: process.terminationStatus)
            }
            // A custom server script may ignore PORT and pick its own; once
            // it has stayed up a few seconds, call it started and let the
            // scan find wherever it listens.
            if site.flavor == .environment, attempt >= 6 { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw SiteError.timedOut
    }

    /// The process listening on a port, by name, or nil when it's free.
    ///
    /// Tailscale doesn't count: it holds the same port number on this Mac's
    /// tailnet address, to pass requests on to the site.
    private static func holder(of port: Int) -> String? {
        let output = (try? Subprocess.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "c"]))?
            .stdoutString ?? ""
        return output.split(separator: "\n")
            .filter { $0.hasPrefix("c") }
            .map { String($0.dropFirst()) }
            .first { !$0.hasPrefix("IPNExtens") && !$0.lowercased().hasPrefix("tailscale") }
    }

    private static func isListening(port: Int) -> Bool { holder(of: port) != nil }

    // MARK: - Build

    /// Runs the build script to completion. Returns whether it passed.
    ///
    /// Blocking: call from a background task.
    static func build(_ site: Site) throws -> Bool {
        let process = try launch(site, command: [site.packageManager.rawValue] + site.packageManager.scriptArguments("build", extra: []))
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Plumbing

    /// Runs a command in the site folder with its output going
    /// to the site's log.
    private static func launch(_ site: Site, command: [String], environment extra: [String: String] = [:]) throws -> Process {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: logDirectory, withIntermediateDirectories: true)
        fm.createFile(atPath: site.logPath, contents: nil)
        guard let log = FileHandle(forWritingAtPath: site.logPath) else {
            throw SiteError.launchFailed(reason: "could not open \(site.logPath)")
        }

        var environment = ProcessInfo.processInfo.environment.merging(extra) { _, new in new }
        environment["PATH"] = launchPath
        environment[markerVariable] = "1"
        // Claude Code's variables would make a Faro start look like a Claude
        // one when Faro itself was launched from a Claude session.
        environment["CLAUDECODE"] = nil
        environment["CLAUDE_PID"] = nil
        // Plain output in the log window: no color codes or spinners.
        environment["NO_COLOR"] = "1"
        environment["FORCE_COLOR"] = "0"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.currentDirectoryURL = URL(fileURLWithPath: site.path)
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log

        do {
            try process.run()
        } catch {
            throw SiteError.launchFailed(reason: error.localizedDescription)
        }
        return process
    }
}

// MARK: - Notifications

/// Build and start results as native notifications, with a Show Log button.
/// The window is often covered or closed by the time a build finishes.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()

    private static let category = "site-result"
    private static let showLogAction = "show-log"

    /// Called once at launch, so a click on a notification reaches us even
    /// when Faro was not running when it was posted.
    func register() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let showLog = UNNotificationAction(identifier: Self.showLogAction, title: "Show Log")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [showLog], intentIdentifiers: [])
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String, logPath: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let logPath {
            content.categoryIdentifier = category
            content.userInfo = ["logPath": logPath]
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Show banners even while a Faro window is in front.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    /// Show Log opens the log; a click on the notification itself opens the
    /// window.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let logPath = response.notification.request.content.userInfo["logPath"] as? String
        await MainActor.run {
            if response.actionIdentifier == Self.showLogAction, let logPath {
                NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
            } else {
                WindowOpener.openSites()
            }
        }
    }
}
