import XCTest
@testable import LidAwakeCore

final class DeadAwakeLinkTests: XCTestCase {
    private func link(_ string: String) -> DeadAwakeLink? {
        DeadAwakeLink(url: URL(string: string)!)
    }

    func testModeLinksMoveTheSwitch() {
        XCTAssertEqual(link("deadawake://mode/off"), .mode(.off))
        XCTAssertEqual(link("deadawake://mode/auto"), .mode(.automatic))
        XCTAssertEqual(link("deadawake://mode/automatic"), .mode(.automatic))
        XCTAssertEqual(link("deadawake://mode/on"), .mode(.on))
    }

    func testWindowLinksOpenWindows() {
        XCTAssertEqual(link("deadawake://window"), .openWindow)
        XCTAssertEqual(link("deadawake://report"), .openRunReport)
    }

    func testCaseAndATrailingSlashDoNotMatter() {
        XCTAssertEqual(link("DeadAwake://Mode/ON"), .mode(.on))
        XCTAssertEqual(link("deadawake://mode/off/"), .mode(.off))
        XCTAssertEqual(link("deadawake://window/"), .openWindow)
        XCTAssertEqual(link("deadawake://REPORT"), .openRunReport)
    }

    func testAQueryOrFragmentIsIgnored() {
        XCTAssertEqual(link("deadawake://mode/on?from=web"), .mode(.on))
        XCTAssertEqual(link("deadawake://report#latest"), .openRunReport)
    }

    func testNoLinkPutsTheMacToSleep() {
        XCTAssertNil(link("deadawake://sleep"))
        XCTAssertNil(link("deadawake://sleep/now"))
        XCTAssertNil(link("deadawake://mode/sleep"))
    }

    func testUnknownLinksAreIgnored() {
        XCTAssertNil(link("deadawake://mode"))
        XCTAssertNil(link("deadawake://mode/"))
        XCTAssertNil(link("deadawake://mode/maybe"))
        XCTAssertNil(link("deadawake://mode/on/extra"))
        XCTAssertNil(link("deadawake://window/extra"))
        XCTAssertNil(link("deadawake://settings"))
        XCTAssertNil(link("deadawake:mode/on"))
        XCTAssertNil(link("deadawake:///mode/on"))
    }

    func testOtherSchemesAreIgnored() {
        XCTAssertNil(link("https://mode/on"))
        XCTAssertNil(link("lidawake://mode/on"))
        XCTAssertNil(link("deadawakex://mode/on"))
    }
}
