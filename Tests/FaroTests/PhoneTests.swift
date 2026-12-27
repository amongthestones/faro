import XCTest
@testable import Faro

final class PhoneTests: XCTestCase {
    private func status(_ state: String, now: String = "2026-12-16T00:00:00Z") throws -> TailnetStatus {
        let json = """
        {"BackendState":"\(state)","CurrentTailnet":{"MagicDNSEnabled":true},
         "Self":{"DNSName":"my-mac.example.ts.net.","TailscaleIPs":["100.1.2.3","fd7a::1"]},
         "Peer":{"a":{"DNSName":"my-phone.example.ts.net.","OS":"iOS","Online":false,"LastSeen":"2026-12-15T20:54:58.1Z"},
                 "b":{"DNSName":"my-ipad.example.ts.net.","OS":"iOS","Online":true,"LastSeen":"0001-01-01T00:00:00Z"},
                 "c":{"DNSName":"server.example.ts.net.","OS":"macOS","Online":true}}}
        """
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: now))
        return try XCTUnwrap(TailnetStatus.parse(Data(json.utf8), now: date))
    }

    func testTailnetStatusListsPhonesOnly() throws {
        let status = try status("Running")
        XCTAssertTrue(status.isRunning)
        XCTAssertEqual(status.name, "my-mac.example.ts.net")
        XCTAssertEqual(status.ip, "100.1.2.3")
        XCTAssertEqual(status.devices.map(\.name), ["my-ipad", "my-phone"])
        XCTAssertEqual(status.devices.map(\.isOnline), [true, false])
        XCTAssertNil(status.devices[0].lastSeen)
        XCTAssertNotNil(status.devices[1].lastSeen)
    }

    func testPhoneOffForOverAWeekIsLeftOut() throws {
        XCTAssertEqual(try status("Running", now: "2026-12-27T00:00:00Z").devices.map(\.name), ["my-ipad"])
    }

    func testStoppedTailscaleIsNotRunningEvenWithAnAddress() throws {
        XCTAssertFalse(try status("Stopped").isRunning)
    }

    func testLinkCheckReadsStatusCodes() {
        XCTAssertEqual(LinkCheck(url: "u", status: 200), .works(url: "u"))
        XCTAssertEqual(LinkCheck(url: "u", status: 403), .refused(url: "u"))
        XCTAssertEqual(LinkCheck(url: "u", status: 404), .failing(url: "u", code: 404))
        XCTAssertEqual(LinkCheck(url: "u", status: 502), .noAnswer(url: "u"))
        XCTAssertEqual(LinkCheck(url: "u", status: 0), .noAnswer(url: "u"))
    }

    func testServeEntryIsMatchedByAddressAndTarget() {
        let status = Data(#"{"Web":{"mac.ts.net:4401":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:4401"}}}}}"#.utf8)
        XCTAssertTrue(status.isServing("http://127.0.0.1:4401", at: "mac.ts.net:4401"))
        XCTAssertFalse(status.isServing("http://127.0.0.1:8770", at: "mac.ts.net:4401"))
        XCTAssertFalse(status.isServing("http://127.0.0.1:4401", at: "mac.ts.net:4402"))
    }

    func testPhonePageTakesAFreePort() {
        let target = "http://127.0.0.1:4400"
        let other = Data(#"{"TCP":{"8443":{"HTTPS":true},"8444":{"TCPForward":"127.0.0.1:1"}},"Web":{"mac.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:4321"}}}}}"#.utf8)
        XCTAssertEqual(other.servePort(for: target, preferring: 8443), 8445)
        XCTAssertEqual(other.servePorts(for: target), [])
        XCTAssertEqual(Data("{}".utf8).servePort(for: target, preferring: 8443), 8443)
        let own = Data(#"{"TCP":{"8445":{"HTTPS":true}},"Web":{"mac.ts.net:8445":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:4400"}}}}}"#.utf8)
        XCTAssertEqual(own.servePort(for: target, preferring: 8443), 8445)
        XCTAssertEqual(own.servePorts(for: target), [8445])
    }

    // MARK: - Notes

    func testNoteSurvivesTheTripThroughMarkdown() throws {
        let note = SiteNote(text: "Menu: too wide\n---\nreally", marks: [.init(x: 0.5, y: 0.25, text: "here")],
                            page: "/contacto/", width: "402", device: "iPhone", date: Date(timeIntervalSince1970: 1_800_000_000))
        let markdown = SiteNotes.markdown(note, picture: "a.jpg")
        XCTAssertTrue(markdown.contains("1. here (50% across, 25% down)"))
        let back = try XCTUnwrap(SiteNotes.parse(markdown))
        XCTAssertEqual(back.id, note.id)
        XCTAssertEqual(back.page, "/contacto/")
        XCTAssertEqual(back.date, note.date)
        XCTAssertTrue(back.text.hasPrefix("Menu: too wide\n---\nreally"))
        XCTAssertNil(SiteNotes.parse("just text"))
    }

    func testNotesAreSavedOnceKeptOutOfGitAndMarkedDone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try Subprocess.run("/usr/bin/git", ["init", "-q", folder.path])

        let notes = SiteNotes(site: folder.path)
        let upload = NoteUpload(note: SiteNote(text: "a", page: "/", width: "402", device: "iPhone"), picture: Data("jpg".utf8))
        try notes.save(upload)
        try notes.save(upload)
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.picture(of: upload.note.id), Data("jpg".utf8))
        let status = try Subprocess.run("/usr/bin/git", ["-C", folder.path, "status", "--porcelain"])
        XCTAssertEqual(status.stdoutString, "")

        try notes.markDone(upload.note.id)
        XCTAssertEqual(notes.count, 0)
        try notes.save(upload)
        XCTAssertEqual(notes.count, 0, "a late resend must not reopen a finished note")
    }

    // MARK: - Phone page

    private func request(_ line: String, _ headers: String...) -> PhoneRequest? {
        PhoneRequest(head: ([line] + headers).joined(separator: "\r\n"))
    }

    func testPhoneRequestParsing() throws {
        let request = try XCTUnwrap(request("POST /open?site=my%20site&restart=1 HTTP/1.1", "Host: mac.example.ts.net:8443", "X-Faro: 1"))
        XCTAssertEqual(request.path, "/open")
        XCTAssertEqual(request.query, ["site": "my site", "restart": "1"])
        XCTAssertTrue(request.isAllowed)
        XCTAssertNil(PhoneRequest(head: "nonsense"))
    }

    func testPhonePageRefusesOtherWebPages() async throws {
        let ours = "Host: mac.example.ts.net:8443"
        XCTAssertEqual(request("POST /open?site=a HTTP/1.1", ours)?.isAllowed, false)
        XCTAssertEqual(request("POST /stop?site=a HTTP/1.1", ours)?.isAllowed, false)
        XCTAssertEqual(request("GET /sites HTTP/1.1", "Host: evil.example")?.isAllowed, false)
        XCTAssertEqual(request("GET /sites HTTP/1.1", "Host: 127.0.0.1:4400")?.isAllowed, false)
        let page = await PhonePage.respond(to: request("GET / HTTP/1.1", ours))
        XCTAssertEqual(page.status, "200 OK")
    }

    func testUnknownSiteIsAnErrorNotAStart() async {
        let result = await SiteOpener.shared.open("no-such-site", restart: false)
        XCTAssertNil(result.url)
        XCTAssertNotNil(result.error)
    }
}
