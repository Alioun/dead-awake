import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class ActivityRowTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ event: ActivityEvent) -> ActivityRow {
        ActivityRow(ActivityEntry(time: time, event: event))
    }

    private func offDetail(_ reason: ModeOffReason) -> String? {
        row(.modeOff(.automatic, reason)).detail
    }

    // MARK: Events

    func testModeOn() {
        XCTAssertEqual(
            row(.modeOn(.automatic)),
            ActivityRow(title: "Kept awake for running work", detail: "A session started working")
        )
        XCTAssertEqual(
            row(.modeOn(.on)),
            ActivityRow(title: "Kept awake by the switch", detail: "By you")
        )
    }

    func testModeOff() {
        XCTAssertEqual(
            row(.modeOff(.automatic, .user)),
            ActivityRow(title: "Normal sleep restored", detail: "By you")
        )
        XCTAssertEqual(
            row(.modeOff(.on, .user)),
            ActivityRow(title: "Normal sleep restored", detail: "By you")
        )
    }

    func testWorkDoneAndBatteryHot() {
        XCTAssertEqual(offDetail(.workDone(minutes: 5)), "No session worked for 5 min, so the Mac may sleep.")
        XCTAssertEqual(offDetail(.batteryHot(celsius: 46)), "The battery reached 46 °C.")
    }

    func testPausedAndResumed() {
        XCTAssertEqual(row(.paused), ActivityRow(title: "Paused", detail: "Running on battery"))
        XCTAssertEqual(row(.resumed), ActivityRow(title: "Resumed", detail: "Power connected"))
    }

    func testKeptAwakeByApp() {
        XCTAssertEqual(
            row(.keptAwakeByApp("Example App")),
            ActivityRow(title: "Kept awake by Example App", detail: "The app asked macOS not to sleep.")
        )
    }

    func testKeptAwakeByWatchedApp() {
        XCTAssertEqual(
            row(.keptAwakeByWatchedApp("Editor")),
            ActivityRow(title: "Kept awake by Editor", detail: "Started programs are working")
        )
    }

    func testKeptAwakeByLoadWithTheBusiestProcess() {
        XCTAssertEqual(
            row(.keptAwakeByLoad(busiest: "example-tool")),
            ActivityRow(title: "Kept awake by CPU load", detail: "Busiest app: example-tool")
        )
    }

    func testKeptAwakeByLoadWithoutAName() {
        let expected = ActivityRow(title: "Kept awake by CPU load", detail: nil)
        XCTAssertEqual(row(.keptAwakeByLoad(busiest: nil)), expected)
        XCTAssertEqual(row(.keptAwakeByLoad(busiest: " ")), expected)
    }

    func testKeptAwakeByInput() {
        XCTAssertEqual(
            row(.keptAwakeByInput),
            ActivityRow(title: "Kept awake by keyboard or mouse", detail: nil)
        )
    }

    func testIdleStarted() {
        XCTAssertEqual(
            row(.idleStarted(minutes: 20)),
            ActivityRow(title: "Idle", detail: "No work detected, counting 20 minutes")
        )
    }

    func testSleepAndWake() {
        XCTAssertEqual(row(.sleep), ActivityRow(title: "Mac went to sleep", detail: nil))
        XCTAssertEqual(row(.wake), ActivityRow(title: "Mac woke up", detail: nil))
    }

    // MARK: Why a mode turned off

    func testTimerWithItsLength() {
        XCTAssertEqual(offDetail(.stopped(.timer, timerSeconds: 14_400)), "The timer ended after 4 hours.")
        XCTAssertEqual(offDetail(.stopped(.timer, timerSeconds: 4800)), "The timer ended after 1 h 20 min.")
        XCTAssertEqual(
            row(.modeOff(.on, .stopped(.timer, timerSeconds: 1800))).detail,
            "The timer ended after 30 min."
        )
    }

    func testTimerWithoutItsLength() {
        XCTAssertEqual(offDetail(.stopped(.timer)), "The timer ran out.")
    }

    func testStopsUseTheNotificationText() {
        let reasons: [ModeOffReason] = [
            .stopped(.battery, batteryPercent: 18),
            .stopped(.battery),
            .stopped(.batteryUnreadable),
            .stopped(.thermal),
            .stopped(.thermalUnreadable),
            .stopped(.powerUnreadable),
            .stopped(.leaseExpired),
            .stopped(.idle, idleMinutes: 20),
            .stopped(.idle),
        ]
        let expected = [
            "The battery dropped to 18%.",
            "The battery dropped below the limit.",
            "The battery level could not be read.",
            "The Mac got too hot.",
            "The thermal state could not be read.",
            "The power source could not be read.",
            "Dead Awake closed unexpectedly, so normal sleep was restored.",
            "Nothing was working for 20 minutes.",
            "Nothing was working for a while.",
        ]
        XCTAssertEqual(reasons.map(offDetail), expected)
        for case .stopped(let stop, let battery, let idle, _) in reasons {
            let record = StopRecord(reason: stop, time: time, batteryPercent: battery, idleMinutes: idle)
            XCTAssertEqual(offDetail(.stopped(stop, batteryPercent: battery, idleMinutes: idle)), StopNotice.body(for: record))
        }
    }

    func testErrorWithText() {
        XCTAssertEqual(offDetail(.error("The helper did not respond.")), "The helper did not respond.")
    }

    func testErrorWithoutText() {
        XCTAssertEqual(offDetail(.error("")), "Something went wrong")
        XCTAssertEqual(offDetail(.error("  \n")), "Something went wrong")
    }

    func testPreviousSession() {
        XCTAssertEqual(offDetail(.previousSession), "Dead Awake was restarted.")
    }

    func testScheduleEvents() {
        XCTAssertEqual(
            row(.scheduledWake),
            ActivityRow(title: "Mac woke up", detail: "On schedule")
        )
        XCTAssertEqual(
            row(.modeOnBySchedule(.on)),
            ActivityRow(title: "Kept awake by the switch", detail: "On schedule")
        )
        XCTAssertEqual(
            row(.modeSkipped(.automatic, .notOnPower)),
            ActivityRow(title: "Wake at did not keep the Mac awake", detail: "Not on power")
        )
        XCTAssertEqual(
            row(.modeSkipped(.automatic, .error(" The helper did not respond.\n"))),
            ActivityRow(title: "Wake at did not keep the Mac awake", detail: "The helper did not respond.")
        )
        XCTAssertEqual(row(.modeSkipped(.automatic, .error(""))).detail, "Something went wrong")
    }

    func testMissedWake() {
        XCTAssertEqual(
            row(.modeSkipped(.automatic, .missed)),
            ActivityRow(title: "Wake at did not keep the Mac awake", detail: "Mac was on battery or turned off")
        )
    }
}
