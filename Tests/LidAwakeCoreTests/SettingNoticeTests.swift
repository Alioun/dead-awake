import LidAwakeShared
import XCTest
@testable import LidAwakeCore

@MainActor
final class SettingNoticeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "SettingNoticeTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: Wake at

    func testWakeOnBatteryOnlyWhenWakeIsOnAndTheMacRunsOnBattery() {
        XCTAssertTrue(SettingNotice.showsWakeOnBattery(wakeEnabled: true, power: .battery))
        XCTAssertFalse(SettingNotice.showsWakeOnBattery(wakeEnabled: true, power: .ac))
        XCTAssertFalse(SettingNotice.showsWakeOnBattery(wakeEnabled: true, power: .unknown))
        XCTAssertFalse(SettingNotice.showsWakeOnBattery(wakeEnabled: false, power: .battery))
    }

    func testPowerStatusFollowsTheSwitchToPower() async {
        let source = SwitchingPowerSource()
        source.reading = PowerReading(battery: .percent(60), source: .battery)
        let monitor = ManualPowerSourceMonitor()
        let status = PowerStatus(source: source, monitor: monitor)
        XCTAssertTrue(SettingNotice.showsWakeOnBattery(wakeEnabled: true, power: status.reading.source))

        source.reading = PowerReading(battery: .percent(60), source: .ac)
        monitor.change()
        for _ in 0..<100 where status.reading.source != .ac {
            await Task.yield()
        }
        XCTAssertFalse(SettingNotice.showsWakeOnBattery(wakeEnabled: true, power: status.reading.source))
    }

    func testPowerStatusRefreshReadsAgain() {
        let source = SwitchingPowerSource()
        let status = PowerStatus(source: source, monitor: ManualPowerSourceMonitor())
        source.reading = PowerReading(battery: .none, source: .ac)
        status.refresh()
        XCTAssertEqual(status.reading, PowerReading(battery: .none, source: .ac))
    }

    // MARK: No battery

    func testNoBatteryOnlyWithoutAnInternalBattery() {
        XCTAssertTrue(SettingNotice.hasNoBattery(.none))
        XCTAssertFalse(SettingNotice.hasNoBattery(.percent(0)))
        XCTAssertFalse(SettingNotice.hasNoBattery(.percent(80)))
        XCTAssertFalse(SettingNotice.hasNoBattery(.unknown))
    }

    // MARK: Pause banner

    func testPauseBannerSaysTheTimerKeepsCountingOnlyWithTheTimerOn() {
        let base = "Only while charging is on, so the Mac sleeps as usual until power is connected."
        let withTimer = WindowMessage.list(helper: nil, mode: nil, isPausedOnBattery: true, timerIsOn: true)
        XCTAssertEqual(withTimer.first?.text, base + " The timer keeps counting.")
        let withoutTimer = WindowMessage.list(helper: nil, mode: nil, isPausedOnBattery: true, timerIsOn: false)
        XCTAssertEqual(withoutTimer.first?.text, base)
        XCTAssertEqual(WindowMessage.list(helper: nil, mode: nil, isPausedOnBattery: false, timerIsOn: true), [])
    }

    func testTexts() {
        XCTAssertEqual(SettingNotice.watchedAppsUnused, "Not counted as work yet.")
        XCTAssertEqual(SettingNotice.wakeOnBattery, "The Mac is on battery, so the wake will not turn the mode on.")
        XCTAssertEqual(SettingNotice.noBattery, "This Mac has no battery.")
    }
}

private final class SwitchingPowerSource: PowerSourceReading {
    var reading = PowerReading(battery: .percent(80), source: .ac)

    func read() -> PowerReading { reading }
}

private final class ManualPowerSourceMonitor: PowerSourceMonitoring {
    private var handler: (() -> Void)?

    func start(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func change() {
        handler?()
    }
}
