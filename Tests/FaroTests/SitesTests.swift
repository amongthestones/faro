import XCTest
@testable import Faro

final class SitesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func site(_ json: String, lockfile: String? = nil) throws -> Site? {
        let manifest = folder.appendingPathComponent("package.json")
        try json.write(to: manifest, atomically: true, encoding: .utf8)
        if let lockfile {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(lockfile).path, contents: Data())
        }
        return Sites.parse(manifest: manifest.path, folder: folder.path)
    }

    func testAstroSiteUsesHostAndPortFlagsThroughNpm() throws {
        let astro = try XCTUnwrap(site(#"{"scripts":{"dev":"astro dev","build":"astro build"},"dependencies":{"astro":"^5"}}"#))
        XCTAssertEqual(astro.framework, "Astro")
        XCTAssertEqual(astro.flavor, .vite)
        XCTAssertTrue(astro.hasBuildScript)
        XCTAssertEqual(
            astro.packageManager.scriptArguments("dev", extra: astro.flavor.flags(port: 4321)),
            ["run", "dev", "--", "--host", "127.0.0.1", "--port", "4321"]
        )
    }

    func testNextSiteOnYarnUsesHostname() throws {
        let next = try XCTUnwrap(site(#"{"scripts":{"dev":"next dev"},"dependencies":{"next":"14"}}"#, lockfile: "yarn.lock"))
        XCTAssertEqual(next.framework, "Next.js")
        XCTAssertEqual(next.packageManager, .yarn)
        XCTAssertFalse(next.hasBuildScript)
        XCTAssertEqual(
            next.packageManager.scriptArguments("dev", extra: next.flavor.flags(port: 3000)),
            ["dev", "--hostname", "127.0.0.1", "--port", "3000"]
        )
    }

    func testCustomServerScriptGetsNoFlags() throws {
        let server = try XCTUnwrap(site(#"{"scripts":{"dev":"NODE_ENV=development tsx server/index.ts"},"dependencies":{"express":"4"}}"#))
        XCTAssertEqual(server.flavor, .environment)
        XCTAssertEqual(server.framework, "Express")
        XCTAssertEqual(server.packageManager.scriptArguments("dev", extra: server.flavor.flags(port: 5000)), ["run", "dev"])
    }

    func testFolderWithoutDevScriptIsNotASite() throws {
        XCTAssertNil(try site(#"{"scripts":{"build":"tsc"}}"#))
        XCTAssertNil(try site(#"not json"#))
    }

    func testPlainSiteFolderIsServedAsFiles() throws {
        XCTAssertNil(Sites.plainSite(at: folder.path))
        let site = folder.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try "hi".write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let plain = try XCTUnwrap(Sites.plainSite(at: folder.path))
        XCTAssertEqual(plain.serverFolders, [folder.path, site.path])
        XCTAssertEqual(plain.startArguments(port: 4401).suffix(5), ["4401", "--bind", "127.0.0.1", "--directory", "site"])
    }

    func testEachSiteKeepsItsOwnPort() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(SitePorts.port(for: "/b", defaults: defaults), 4401)
        XCTAssertEqual(SitePorts.port(for: "/a", defaults: defaults), 4402)
        XCTAssertEqual(SitePorts.port(for: "/b", defaults: defaults), 4401)
    }
}
