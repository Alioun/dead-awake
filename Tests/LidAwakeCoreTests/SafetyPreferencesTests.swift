import Combine
import LidAwakeShared
import XCTest
@testable import LidAwakeCore

@MainActor
final class SafetyPreferencesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "SafetyPreferencesTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaults() {
        let preferences = SafetyPreferences(defaults: defaults)
        XCTAssertEqual(preferences.mainSwitch, .automatic, "A fresh install starts in Automatic")
        XCTAssertEqual(preferences.workEndGraceMinutes, 5)
        XCTAssertEqual(preferences.workEndGraceSeconds, 300)
        XCTAssertFalse(preferences.timerEnabled)
        XCTAssertNil(preferences.timerLimit)
        XCTAssertEqual(preferences.timerSeconds, 7200)
        XCTAssertTrue(preferences.batteryLimitEnabled)
        XCTAssertEqual(preferences.batteryLimitPercent, 20)
        XCTAssertTrue(preferences.thermalProtectionEnabled)
        XCTAssertTrue(preferences.batteryTemperatureLimitEnabled)
        XCTAssertEqual(preferences.batteryTemperatureLimitCelsius, 45)
        XCTAssertEqual(preferences.batteryTemperatureLimit, 45)
        XCTAssertTrue(preferences.chargingOnlyEnabled)
        XCTAssertTrue(preferences.lockOnLidCloseEnabled)
        XCTAssertFalse(preferences.keepScreenOnEnabled)
        XCTAssertEqual(preferences.watchedAppPaths, [])
    }

    func testEverySettingIsStored() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.mainSwitch = .on
        preferences.workEndGraceMinutes = 15
        preferences.batteryTemperatureLimitEnabled = false
        preferences.batteryTemperatureLimitCelsius = 50
        preferences.keepScreenOnEnabled = true
        preferences.watchedAppPaths = ["/Applications/Editor.app"]

        let reloaded = SafetyPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.mainSwitch, .on)
        XCTAssertEqual(reloaded.workEndGraceMinutes, 15)
        XCTAssertFalse(reloaded.batteryTemperatureLimitEnabled)
        XCTAssertNil(reloaded.batteryTemperatureLimit)
        XCTAssertEqual(reloaded.batteryTemperatureLimitCelsius, 50)
        XCTAssertTrue(reloaded.keepScreenOnEnabled)
        XCTAssertEqual(reloaded.watchedAppPaths, ["/Applications/Editor.app"])
    }

    func testUnknownSwitchPositionReadsAsAutomatic() {
        defaults.set("lid-closed", forKey: SafetyPreferences.Key.mainSwitch)
        XCTAssertEqual(SafetyPreferences(defaults: defaults).mainSwitch, .automatic)
    }

    func testValuesBelowRangeReadAsLowest() {
        defaults.set(0, forKey: SafetyPreferences.Key.timerSeconds)
        defaults.set(-5, forKey: SafetyPreferences.Key.batteryLimitPercent)
        defaults.set(0, forKey: SafetyPreferences.Key.workEndGraceMinutes)
        defaults.set(10, forKey: SafetyPreferences.Key.batteryTemperatureLimitCelsius)
        let preferences = SafetyPreferences(defaults: defaults)
        XCTAssertEqual(preferences.timerSeconds, 60)
        XCTAssertEqual(preferences.batteryLimitPercent, 1)
        XCTAssertEqual(preferences.workEndGraceMinutes, 1)
        XCTAssertEqual(preferences.batteryTemperatureLimitCelsius, 30)
    }

    func testValuesAboveRangeReadAsHighest() {
        defaults.set(100_000, forKey: SafetyPreferences.Key.timerSeconds)
        defaults.set(150, forKey: SafetyPreferences.Key.batteryLimitPercent)
        defaults.set(1000, forKey: SafetyPreferences.Key.workEndGraceMinutes)
        defaults.set(90, forKey: SafetyPreferences.Key.batteryTemperatureLimitCelsius)
        let preferences = SafetyPreferences(defaults: defaults)
        XCTAssertEqual(preferences.timerSeconds, 86_400)
        XCTAssertEqual(preferences.batteryLimitPercent, 100)
        XCTAssertEqual(preferences.workEndGraceMinutes, 240)
        XCTAssertEqual(preferences.batteryTemperatureLimitCelsius, 60)
    }

    func testValuesInRangeAreKept() {
        defaults.set(5400, forKey: SafetyPreferences.Key.timerSeconds)
        defaults.set(35, forKey: SafetyPreferences.Key.batteryLimitPercent)
        defaults.set(12, forKey: SafetyPreferences.Key.workEndGraceMinutes)
        defaults.set(42, forKey: SafetyPreferences.Key.batteryTemperatureLimitCelsius)
        let preferences = SafetyPreferences(defaults: defaults)
        XCTAssertEqual(preferences.timerSeconds, 5400)
        XCTAssertEqual(preferences.batteryLimitPercent, 35)
        XCTAssertEqual(preferences.workEndGraceMinutes, 12)
        XCTAssertEqual(preferences.batteryTemperatureLimitCelsius, 42)
    }

    func testChoicesSitInTheirRanges() {
        for minutes in SafetyPreferences.workEndGraceChoices {
            XCTAssertTrue(SafetyPreferences.workEndGraceRange.contains(minutes), "\(minutes)")
        }
        for celsius in SafetyPreferences.batteryTemperatureChoices {
            XCTAssertTrue(SafetyPreferences.batteryTemperatureRange.contains(celsius), "\(celsius)")
        }
        XCTAssertTrue(SafetyPreferences.workEndGraceChoices.contains(5))
        XCTAssertTrue(SafetyPreferences.batteryTemperatureChoices.contains(45))
    }

    func testClampedValuesAreAcceptedByTheHelper() {
        defaults.set(0, forKey: SafetyPreferences.Key.timerSeconds)
        defaults.set(true, forKey: SafetyPreferences.Key.timerEnabled)
        defaults.set(0, forKey: SafetyPreferences.Key.batteryLimitPercent)
        defaults.set(true, forKey: SafetyPreferences.Key.batteryLimitEnabled)
        defaults.set(false, forKey: SafetyPreferences.Key.chargingOnlyEnabled)
        XCTAssertTrue(SafetyPreferences(defaults: defaults).helperSettings.isValid)
    }

    func testTheHelperNeverCountsIdleTimeOrWatchedApps() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.watchedAppPaths = ["/Applications/Editor.app"]
        preferences.workEndGraceMinutes = 30
        XCTAssertEqual(preferences.helperSettings.idleSleepMinutes, 0)
        XCTAssertEqual(preferences.helperSettings.watchedAppPaths, [])
    }

    func testTimerCapIsSentOnlyWhenOn() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.timerSeconds = 3600
        XCTAssertEqual(preferences.helperSettings.timerSeconds, 0)
        preferences.timerEnabled = true
        XCTAssertEqual(preferences.timerLimit, 3600)
        XCTAssertEqual(preferences.helperSettings.timerSeconds, 3600)
    }

    func testThermalStopAtFairIsNeverSent() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.thermalProtectionEnabled = true
        XCTAssertTrue(preferences.helperSettings.thermalProtection)
        XCTAssertFalse(preferences.helperSettings.thermalStopAtFair)
    }

    func testOnlyHelperSettingsFireChanges() {
        let preferences = SafetyPreferences(defaults: defaults)
        var fired = 0
        let subscription = preferences.changes.sink { fired += 1 }
        defer { subscription.cancel() }

        preferences.mainSwitch = .on
        preferences.workEndGraceMinutes = 10
        preferences.batteryTemperatureLimitEnabled = false
        preferences.batteryTemperatureLimitCelsius = 50
        preferences.lockOnLidCloseEnabled = false
        preferences.keepScreenOnEnabled = true
        preferences.watchedAppPaths = ["/Applications/Editor.app"]
        XCTAssertEqual(fired, 0)

        preferences.timerEnabled = true
        preferences.timerSeconds = 3600
        preferences.batteryLimitEnabled = false
        preferences.batteryLimitPercent = 30
        preferences.thermalProtectionEnabled = false
        preferences.chargingOnlyEnabled = false
        XCTAssertEqual(fired, 6)
    }

    func testOnlyWhileChargingSendsNoBatteryLimit() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.batteryLimitEnabled = true
        preferences.batteryLimitPercent = 30
        preferences.chargingOnlyEnabled = true
        XCTAssertFalse(preferences.batteryLimitApplies)
        XCTAssertEqual(preferences.helperSettings.batteryLimitPercent, 0)
        XCTAssertTrue(preferences.helperSettings.chargingOnly)
    }

    func testBatteryLimitIsSentWithoutOnlyWhileCharging() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.batteryLimitEnabled = true
        preferences.batteryLimitPercent = 30
        preferences.chargingOnlyEnabled = false
        XCTAssertTrue(preferences.batteryLimitApplies)
        XCTAssertEqual(preferences.helperSettings.batteryLimitPercent, 30)

        preferences.batteryLimitEnabled = false
        XCTAssertEqual(preferences.helperSettings.batteryLimitPercent, 0)
    }

    func testOnlyWhileChargingKeepsTheSavedBatteryLimit() {
        let preferences = SafetyPreferences(defaults: defaults)
        preferences.batteryLimitEnabled = true
        preferences.batteryLimitPercent = 40

        preferences.chargingOnlyEnabled = true
        XCTAssertTrue(preferences.batteryLimitEnabled)
        XCTAssertEqual(preferences.batteryLimitPercent, 40)
        XCTAssertTrue(defaults.bool(forKey: SafetyPreferences.Key.batteryLimitEnabled))
        XCTAssertEqual(defaults.integer(forKey: SafetyPreferences.Key.batteryLimitPercent), 40)

        preferences.chargingOnlyEnabled = false
        XCTAssertTrue(preferences.batteryLimitEnabled)
        XCTAssertEqual(preferences.batteryLimitPercent, 40)
        XCTAssertEqual(preferences.helperSettings.batteryLimitPercent, 40)

        let reloaded = SafetyPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.batteryLimitEnabled)
        XCTAssertEqual(reloaded.batteryLimitPercent, 40)
    }
}
