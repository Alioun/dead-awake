import XCTest
@testable import LidAwakeCore

final class WindowBlockTests: XCTestCase {
    func testSettingsRowOpensTheWindowAndNoSettingIsInline() {
        XCTAssertEqual(WindowBlock.list, [.activityLog, .settings, .closingDivider, .whatsNew, .howToUse, .quit])
    }

    func testEveryBlockIsShown() {
        XCTAssertEqual(Set(WindowBlock.list), Set(WindowBlock.allCases))
    }

    func testQuitComesLast() {
        XCTAssertEqual(WindowBlock.list.last, .quit)
    }
}

final class SettingsPaneTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "SettingsPaneTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testToolbarOrder() {
        XCTAssertEqual(SettingsPane.allCases, [.general, .protections, .agents, .alerts])
    }

    func testGeneralWithoutStoredPane() {
        XCTAssertEqual(SettingsPane.stored(in: defaults), .general)
    }

    func testStoredPaneIsRead() {
        SettingsPane.agents.store(in: defaults)
        XCTAssertEqual(SettingsPane.stored(in: defaults), .agents)
        SettingsPane.protections.store(in: defaults)
        XCTAssertEqual(SettingsPane.stored(in: defaults), .protections)
    }

    func testUnknownPaneReadsAsGeneral() {
        defaults.set("appearance", forKey: SettingsPane.storedKey)
        XCTAssertEqual(SettingsPane.stored(in: defaults), .general)
        defaults.set(2, forKey: SettingsPane.storedKey)
        XCTAssertEqual(SettingsPane.stored(in: defaults), .general)
    }

    func testEveryPaneHasATitleAndASymbol() {
        for pane in SettingsPane.allCases {
            XCTAssertFalse(pane.title.isEmpty)
            XCTAssertFalse(pane.symbol.isEmpty)
        }
    }
}
