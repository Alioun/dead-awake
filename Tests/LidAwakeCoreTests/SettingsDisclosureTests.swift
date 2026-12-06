import Combine
import XCTest
@testable import LidAwakeCore

@MainActor
final class SettingsDisclosurePreferenceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "SettingsDisclosureTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testCollapsedWithoutStoredValue() {
        XCTAssertFalse(SettingsDisclosurePreference(defaults: defaults).isExpanded)
    }

    func testStoredValueIsRead() {
        defaults.set(true, forKey: "settingsExpanded")
        XCTAssertTrue(SettingsDisclosurePreference(defaults: defaults).isExpanded)
        defaults.set(false, forKey: "settingsExpanded")
        XCTAssertFalse(SettingsDisclosurePreference(defaults: defaults).isExpanded)
    }

    func testChoiceIsStored() {
        let preference = SettingsDisclosurePreference(defaults: defaults)
        preference.isExpanded = true
        XCTAssertEqual(defaults.object(forKey: "settingsExpanded") as? Bool, true)
        XCTAssertTrue(SettingsDisclosurePreference(defaults: defaults).isExpanded)
        preference.isExpanded = false
        XCTAssertEqual(defaults.object(forKey: "settingsExpanded") as? Bool, false)
        XCTAssertFalse(SettingsDisclosurePreference(defaults: defaults).isExpanded)
    }

    func testSectionsExpandedWithoutStoredValue() {
        let preference = SettingsDisclosurePreference(defaults: defaults)
        XCTAssertTrue(preference.isSleepAndWakeExpanded)
        XCTAssertTrue(preference.isGeneralExpanded)
    }

    func testSectionChoicesAreStoredApart() {
        let preference = SettingsDisclosurePreference(defaults: defaults)
        preference.isSleepAndWakeExpanded = false
        XCTAssertEqual(defaults.object(forKey: "sleepAndWakeExpanded") as? Bool, false)
        XCTAssertNil(defaults.object(forKey: "generalExpanded"))
        XCTAssertNil(defaults.object(forKey: "settingsExpanded"))
        var reread = SettingsDisclosurePreference(defaults: defaults)
        XCTAssertFalse(reread.isSleepAndWakeExpanded)
        XCTAssertTrue(reread.isGeneralExpanded)
        XCTAssertFalse(reread.isExpanded)

        preference.isGeneralExpanded = false
        preference.isSleepAndWakeExpanded = true
        XCTAssertEqual(defaults.object(forKey: "generalExpanded") as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: "sleepAndWakeExpanded") as? Bool, true)
        reread = SettingsDisclosurePreference(defaults: defaults)
        XCTAssertTrue(reread.isSleepAndWakeExpanded)
        XCTAssertFalse(reread.isGeneralExpanded)
    }

    func testSettingsChoiceLeavesTheSectionsAlone() {
        let preference = SettingsDisclosurePreference(defaults: defaults)
        preference.isGeneralExpanded = false
        preference.isExpanded = true
        preference.isExpanded = false
        let reread = SettingsDisclosurePreference(defaults: defaults)
        XCTAssertTrue(reread.isSleepAndWakeExpanded)
        XCTAssertFalse(reread.isGeneralExpanded)
    }

    func testChoiceDoesNotTouchSafetySettings() {
        let safety = SafetyPreferences(defaults: defaults)
        let before = safety.helperSettings
        var fired = false
        let subscription = safety.changes.sink { fired = true }
        let preference = SettingsDisclosurePreference(defaults: defaults)
        preference.isExpanded = true
        preference.isExpanded = false
        preference.isSleepAndWakeExpanded = false
        preference.isGeneralExpanded = false
        XCTAssertFalse(fired)
        XCTAssertEqual(SafetyPreferences(defaults: defaults).helperSettings, before)
        subscription.cancel()
    }
}

final class WindowBlockTests: XCTestCase {
    private let bottom: [WindowBlock] = [.closingDivider, .whatsNew, .howToUse, .quit]

    func testCollapsed() {
        for appearance in [false, true] {
            XCTAssertEqual(
                WindowBlock.list(isExpanded: false, showsAppearance: appearance),
                [.settingsToggle] + bottom
            )
        }
    }

    func testExpanded() {
        XCTAssertEqual(
            WindowBlock.list(isExpanded: true, showsAppearance: true),
            [.settingsToggle, .safety, .sleepAndWake, .settingsDivider, .generalHeader, .lockScreen, .keepScreenOn, .launchAtLogin, .checkForUpdates, .appearance, .accent, .commandLineTool, .activityLog] + bottom
        )
        XCTAssertEqual(
            WindowBlock.list(isExpanded: true, showsAppearance: false),
            [.settingsToggle, .safety, .sleepAndWake, .settingsDivider, .generalHeader, .lockScreen, .keepScreenOn, .launchAtLogin, .checkForUpdates, .accent, .commandLineTool, .activityLog] + bottom
        )
    }

    func testActivityLogIsTheLastGeneralRow() {
        for appearance in [false, true] {
            let blocks = WindowBlock.list(isExpanded: true, showsAppearance: appearance)
            XCTAssertEqual(Array(blocks.suffix(7)), [.accent, .commandLineTool, .activityLog] + bottom)
            XCTAssertEqual(blocks.filter(\.isGeneralSettingRow).last, .activityLog)
        }
    }

    func testWhatsNewHowToUseAndQuitEndTheWindow() {
        for expanded in [false, true] {
            for appearance in [false, true] {
                let blocks = WindowBlock.list(isExpanded: expanded, showsAppearance: appearance)
                XCTAssertEqual(Array(blocks.suffix(4)), bottom, "\(expanded)")
                XCTAssertEqual(blocks.filter(bottom.contains), bottom, "each once, \(expanded)")
            }
        }
    }

    func testBottomRowsAreNotGeneralSettings() {
        for block in [WindowBlock.whatsNew, .howToUse, .quit] {
            XCTAssertFalse(block.isGeneralSettingRow, "\(block)")
            XCTAssertTrue(block.isCompactRow, "\(block)")
        }
    }

    func testKeepScreenOnIsAGeneralRowAfterTheLock() {
        XCTAssertTrue(WindowBlock.keepScreenOn.isGeneralSettingRow)
        let rows = WindowBlock.list(isExpanded: true, showsAppearance: true).filter(\.isGeneralSettingRow)
        XCTAssertEqual(Array(rows.prefix(2)), [.lockScreen, .keepScreenOn])
    }

    func testActivityLogCollapsesWithTheSettings() {
        XCTAssertFalse(WindowBlock.list(isExpanded: false, showsAppearance: true).contains(.activityLog))
    }

    func testSleepAndWakeSitsBetweenSafetyAndGeneral() {
        let blocks = WindowBlock.list(isExpanded: true, showsAppearance: true)
        let order: [WindowBlock] = [.safety, .sleepAndWake, .settingsDivider, .generalHeader]
        XCTAssertEqual(blocks.filter(order.contains), order)
        XCTAssertEqual(blocks.firstIndex(of: .generalHeader).map { $0 + 1 }, blocks.firstIndex(where: \.isGeneralSettingRow))
    }

    func testNewSectionsCollapseWithTheSettings() {
        let blocks = WindowBlock.list(isExpanded: false, showsAppearance: true)
        XCTAssertFalse(blocks.contains(.sleepAndWake))
        XCTAssertFalse(blocks.contains(.generalHeader))
    }

    func testCollapsedGeneralKeepsItsHeaderAndHidesItsRows() {
        let expanded = WindowBlock.list(isExpanded: true, showsAppearance: true)
        let collapsed = WindowBlock.list(isExpanded: true, showsAppearance: true, isGeneralExpanded: false)
        XCTAssertEqual(collapsed, expanded.filter { !$0.isGeneralSettingRow })
        XCTAssertFalse(collapsed.contains(where: \.isGeneralSettingRow))
        XCTAssertTrue(collapsed.contains(.generalHeader))
        XCTAssertTrue(collapsed.contains(.sleepAndWake))
        XCTAssertTrue(collapsed.contains(.safety))
        XCTAssertEqual(Array(collapsed.suffix(4)), bottom)
    }

    func testGeneralChoiceDoesNothingWhileTheSettingsAreCollapsed() {
        XCTAssertEqual(
            WindowBlock.list(isExpanded: false, showsAppearance: true, isGeneralExpanded: false),
            WindowBlock.list(isExpanded: false, showsAppearance: true)
        )
    }

    func testBlocksAreUnique() {
        for expanded in [false, true] {
            for general in [false, true] {
                let blocks = WindowBlock.list(isExpanded: expanded, showsAppearance: true, isGeneralExpanded: general)
                XCTAssertEqual(Set(blocks).count, blocks.count)
            }
        }
    }
}
