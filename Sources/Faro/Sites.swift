import AppKit
import Foundation
import UserNotifications

/// A project folder that can run a dev server, whether or not one is running.
///
/// A site is any folder directly under the sites folder whose `package.json`
/// has a `dev` script. Listeners only show what is already up; sites are
/// what lets a stopped project be started from the menu.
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

    /// What Start runs, for display. The port is filled in at start time.
    var startCommand: String {
        ([packageManager.rawValue] + packageManager.scriptArguments("dev", extra: flavor.flags(port: nil)))
            .joined(separator: " ")
    }

    var buildCommand: String {
        ([packageManager.rawValue] + packageManager.scriptArguments("build", extra: [])).joined(separator: " ")
    }
}

/// How a dev script takes a host and port.
enum DevFlavor: Hashable {
    /// Astro, Vite, Nuxt, SvelteKit: `--host --port N`.
    case vite
    /// Next.js: `--hostname 0.0.0.0 --port N`.
    case next
    /// Anything else (a custom server script): `PORT` and `HOST` in the
    /// environment, which most Node servers read.
    case environment

    init(devScript: String) {
        let first = devScript.split(separator: " ").first.map(String.init) ?? ""
        switch first {
        case "astro", "vite", "nuxt", "nuxi": self = .vite
        case "next": self = .next
        default: self = .environment
        }
    }

    func flags(port: Int?) -> [String] {
        let portFlags = ["--port", port.map(String.init) ?? "<port>"]
        switch self {
        case .vite: return ["--host"] + portFlags
        case .next: return ["--hostname", "0.0.0.0"] + portFlags
        case .environment: return []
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

    var errorDescription: String? {
        switch self {
        case .launchFailed(let reason):
            return "Could not run the dev script: \(reason)"
        case .exited(let code):
            return "The dev script exited with code \(code) before the server came up"
        case .timedOut:
            return "Still not listening after 30 seconds"
        }
    }
}

enum Sites {
    static var root: String {
        (Preferences.sitesRoot as NSString).expandingTildeInPath
    }

    static let logDirectory = ("~/Library/Logs/Faro" as NSString).expandingTildeInPath

    /// Set in the environment of every server started from the menu, so the
    /// origin check can tell them apart from terminal and Claude servers.
    static let markerVariable = "FARO"
    /// Servers started before the rename still carry the old marker.
    static let legacyMarkerVariable = "PORT_HARBOR"

    /// Menu bar apps launched from Finder get a stripped PATH without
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
            .compactMap { site(at: (root as NSString).appendingPathComponent($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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

    /// Runs the dev script on the given port, reachable from other devices,
    /// and waits until the port is listening, so the caller can refresh once
    /// and see it.
    ///
    /// Blocking: call from a background task.
    static func start(_ site: Site, port: Int) throws {
        let arguments = site.packageManager.scriptArguments("dev", extra: site.flavor.flags(port: port))
        var extraEnvironment: [String: String] = [:]
        if site.flavor == .environment {
            extraEnvironment = ["PORT": String(port), "HOST": "0.0.0.0"]
        }
        let process = try launch(site, arguments: arguments, environment: extraEnvironment)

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

    /// Lowest port from 4321 up that nothing listens on, on any address.
    ///
    /// Vite's own check misses this: macOS lets `*:4321` bind while
    /// `[::1]:4321` is held, and then `localhost:4321` reaches only one of the
    /// two servers.
    static func freePort(from start: Int = 4321) -> Int {
        let output = (try? Subprocess.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "n"]))?
            .stdoutString ?? ""
        let taken = Set(output.split(separator: "\n").compactMap { line -> Int? in
            guard line.hasPrefix("n"), let colon = line.lastIndex(of: ":") else { return nil }
            return Int(line[line.index(after: colon)...])
        })
        var port = start
        while taken.contains(port) { port += 1 }
        return port
    }

    private static func isListening(port: Int) -> Bool {
        let result = try? Subprocess.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-t"])
        return !(result?.stdoutString.isEmpty ?? true)
    }

    // MARK: - Build

    /// Runs the build script to completion. Returns whether it passed.
    ///
    /// Blocking: call from a background task.
    static func build(_ site: Site) throws -> Bool {
        let process = try launch(site, arguments: site.packageManager.scriptArguments("build", extra: []))
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Plumbing

    /// Starts the package manager in the site folder with its output going
    /// to the site's log.
    private static func launch(_ site: Site, arguments: [String], environment extra: [String: String] = [:]) throws -> Process {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: logDirectory, withIntermediateDirectories: true)
        fm.createFile(atPath: site.logPath, contents: nil)
        guard let log = FileHandle(forWritingAtPath: site.logPath) else {
            throw SiteError.launchFailed(reason: "could not open \(site.logPath)")
        }

        var environment = ProcessInfo.processInfo.environment.merging(extra) { _, new in new }
        environment["PATH"] = launchPath
        environment[markerVariable] = "1"
        // Claude Code's variables would make a menu start look like a Claude
        // one when Faro itself was launched from a Claude session.
        environment["CLAUDECODE"] = nil
        environment["CLAUDE_PID"] = nil
        // Plain output in the log window: no color codes or spinners.
        environment["NO_COLOR"] = "1"
        environment["FORCE_COLOR"] = "0"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [site.packageManager.rawValue] + arguments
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
/// They land here because the menu has usually closed by the time a build
/// finishes.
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
    /// Sites window.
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
