import XCTest
@testable import Faro

final class OriginTests: XCTestCase {
    func testParsePicksOutClaudeAndMarkerVariables() {
        let output = """
          4321 node /opt/homebrew/bin/astro dev --host TERM=xterm CLAUDECODE=1 CLAUDE_PID=12345 HOME=/Users/me
          4400 node astro dev FARO=1 PATH=/usr/bin
          4500 node astro dev HOME=/Users/me
        """
        let parsed = OriginFetcher.parse(output)

        XCTAssertEqual(parsed[4321], ["CLAUDECODE": "1", "CLAUDE_PID": "12345"])
        XCTAssertEqual(parsed[4400], ["FARO": "1"])
        XCTAssertEqual(parsed[4500], [:])
    }

    func testWildcardBindIsReachableFromNetwork() {
        XCTAssertTrue(BindInfo.from(lsofName: "*:4321").ipv4Hosts.contains("*"))
        XCTAssertEqual(BindInfo.from(lsofName: "[::]:4321").ipv6Hosts, ["::"])
        XCTAssertFalse(BindInfo.from(lsofName: "[::1]:4321").ipv6Hosts.contains("::"))
    }
}
