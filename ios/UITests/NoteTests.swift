import XCTest

/// The whole trip against a real Mac: open a site, write a note with a mark,
/// see it arrive, mark it done. Set FARO_MAC and FARO_SITE to run it, for
/// example `TEST_RUNNER_FARO_MAC=https://my-mac.example.ts.net:8443`.
final class NoteTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch() throws -> String {
        let environment = ProcessInfo.processInfo.environment
        guard let mac = environment["FARO_MAC"], let site = environment["FARO_SITE"] else {
            throw XCTSkip("Set FARO_MAC and FARO_SITE")
        }
        app.launchArguments = ["-mac", mac]
        app.launch()
        return site
    }

    /// The Mac answered: without it there's only one section, "Sites".
    private var list: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label IN {'Running', 'Not Running'}")).firstMatch
    }

    private func open(_ site: String, starting: Bool = true) {
        // A row is a button on iPhone and text in the iPad's sidebar.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", site)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        // Clear of the search bar that floats over the end of the list.
        for _ in 0..<6 where row.frame.maxY > app.frame.maxY - 130 { app.swipeUp(velocity: .slow) }
        row.tap()
        guard starting else { return }
        // Running sites open straight away.
        let start = app.buttons.matching(NSPredicate(format: "label IN %@", ["Start \(site)", "Try to Open \(site)"])).firstMatch
        if start.waitForExistence(timeout: 2) { start.tap() }
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNoteReachesTheMac() throws {
        let site = try launch()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        keep("1-sites")
        open(site)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 60))
        sleep(4)
        keep("2-site")

        let text = "Test \(Int.random(in: 1000...9999))"
        app.buttons["New Note"].firstMatch.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == %@", "What's wrong here?")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        keep("3-note")

        app.buttons["Mark"].firstMatch.tap()
        let picture = app.images["screenshot"]
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.12)).tap()
        let markField = app.textFields.firstMatch
        XCTAssertTrue(markField.waitForExistence(timeout: 5))
        markField.tap()
        markField.typeText("this spot")
        keep("4-mark")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit Marks"].waitForExistence(timeout: 5))
        keep("4b-edit")

        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))

        sleep(2)
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["On Your Mac"].waitForExistence(timeout: 20))
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertTrue(note.label.contains("this spot"))
        keep("5-notes")
        note.tap()
        XCTAssertTrue(app.images["Screenshot"].waitForExistence(timeout: 10))
        keep("6-detail")
        app.navigationBars["Note"].buttons.firstMatch.tap()

        note.swipeLeft()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10))

        app.buttons["Close"].firstMatch.tap()
        let sidebar = app.buttons["Show Sidebar"].firstMatch
        if sidebar.waitForExistence(timeout: 3) {
            sidebar.tap()
            sleep(1)
            keep("7-sidebar")
        }
    }

    /// A note written while the Mac is away waits here, survives a relaunch,
    /// and goes once the Mac is back.
    func testNoteWaitsForTheMac() throws {
        let site = try launch()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        let mac = app.launchArguments

        app.terminate()
        app.launchArguments = mac + ["-pretendAway", "YES"]
        app.launch()
        open(site)
        XCTAssertTrue(app.staticTexts["Can't Open \(site)"].waitForExistence(timeout: 30))
        app.buttons["New Note"].firstMatch.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == %@", "What needs fixing?")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let text = "Later \(Int.random(in: 1000...9999))"
        field.tap()
        field.typeText(text)
        app.buttons["Send"].firstMatch.tap()
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Waiting for Your Mac"].waitForExistence(timeout: 10))
        keep("8-waiting")

        app.terminate()
        app.launchArguments = mac
        app.launch()
        open(site)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 60))
        app.buttons["Notes"].firstMatch.tap()
        let note = app.staticTexts[text]
        XCTAssertTrue(note.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["On Your Mac"].exists)
        XCTAssertFalse(app.staticTexts["Waiting for Your Mac"].exists)
        note.swipeLeft()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10))
    }

    func testSiteStops() throws {
        let site = try launch()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        open(site)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 60))
        sleep(4)
        // Back to the list: Close on iPhone, the sidebar on iPad.
        let sidebar = app.buttons["Show Sidebar"].firstMatch
        if sidebar.exists { sidebar.tap() } else { app.buttons["Close"].firstMatch.tap() }
        let stop = app.buttons["Stop \(site)"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        keep("9-stop")
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 40))
        sleep(1)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        keep("10-stopped")

        // Its last screenshot and notes, without starting it.
        // The iPad is already there: the site on screen was stopped.
        if !app.buttons["Start \(site)"].waitForExistence(timeout: 3) { open(site, starting: false) }
        XCTAssertTrue(app.buttons["Start \(site)"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.images["Last screenshot"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No notes"].waitForExistence(timeout: 10))
        sleep(3)
        keep("16-off")
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testWelcomeUntilConnected() throws {
        // Whatever another test connected to.
        app.launchArguments = ["-mac", "", "-macs", "()"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Connect your Mac"].waitForExistence(timeout: 20))
        keep("11-welcome")
        app.buttons["Enter Address"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("example.com")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["That isn't a Tailscale address. It ends in .ts.net."].waitForExistence(timeout: 5))
        keep("12-address")
    }

    func testWelcomeIsInTheMenu() throws {
        app.launchArguments = ["-mac", "https://no-such-mac.example.ts.net:8443"]
        app.launch()
        app.buttons["More"].firstMatch.tap()
        app.buttons["How Faro Works"].tap()
        XCTAssertTrue(app.staticTexts["Notes go to your Mac"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Connect your Mac"].exists)
        keep("13-again")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Notes go to your Mac"].waitForNonExistence(timeout: 5))
    }

    /// Each Mac keeps its own waiting notes, and one can stand in for another.
    func testSwitchingMacs() throws {
        let mac = try XCTUnwrap(ProcessInfo.processInfo.environment["FARO_MAC"])
        let site = try launch()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        app.terminate()

        // The first Mac's list is needed on the second, which never answers.
        let away = "https://no-such-mac.example.ts.net:8443"
        app.launchArguments = ["-mac", away, "-macs", "(\"\(away)\", \"\(mac)\")"]
        app.launch()
        XCTAssertTrue(app.staticTexts["no-such-mac isn't answering"].waitForExistence(timeout: 30))
        keep("14-away")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Switch to '")).firstMatch.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", site)).firstMatch.waitForExistence(timeout: 10))
        app.buttons["More"].firstMatch.tap()
        XCTAssertTrue(app.buttons["no-such-mac"].waitForExistence(timeout: 5))
        keep("15-macs")
        app.buttons["no-such-mac"].tap()
        XCTAssertTrue(app.staticTexts["no-such-mac isn't answering"].waitForExistence(timeout: 30))

        app.buttons["More"].firstMatch.tap()
        app.buttons["Disconnect…"].tap()
        app.buttons["Disconnect"].firstMatch.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 20))
    }

    func testAwayMacIsExplained() throws {
        app.launchArguments = ["-mac", "https://no-such-mac.example.ts.net:8443", "-macs", "()"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your Mac isn't answering"].waitForExistence(timeout: 30))
        keep("away")
    }
}
