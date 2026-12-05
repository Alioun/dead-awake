import XCTest
@testable import LidAwakeShared

final class PrivilegedCommandTests: XCTestCase {
    private let wake = Date(timeIntervalSince1970: 1_800_000_000)

    func testAcceptedForms() {
        let accepted: [([String], PrivilegedCommand)] = [
            (["disable-sleep", "on"], .disableSleep(true)),
            (["disable-sleep", "off"], .disableSleep(false)),
            (["sleep-now"], .sleepNow),
            (["schedule-wake", "1800000000"], .scheduleWake(wake)),
            (["cancel-wake", "1800000000"], .cancelWake(wake)),
            (["version"], .version),
            (["schedule-wake", "978307200"], .scheduleWake(Date(timeIntervalSince1970: 978_307_200))),
            (["cancel-wake", "4102444800"], .cancelWake(Date(timeIntervalSince1970: 4_102_444_800))),
        ]
        for (arguments, command) in accepted {
            XCTAssertEqual(PrivilegedCommand(arguments: arguments), command, "\(arguments)")
        }
    }

    func testRejectedForms() {
        let rejected: [[String]] = [
            [],
            [""],
            ["disable-sleep"],
            ["disable-sleep", "1"],
            ["disable-sleep", "ON"],
            ["disable-sleep", "on", "off"],
            ["disable-sleep", " on"],
            ["disable-sleep", "on "],
            ["Disable-Sleep", "on"],
            ["--disable-sleep", "on"],
            ["sleep-now", "now"],
            ["sleepnow"],
            ["version", "extra"],
            ["--version"],
            ["-n", "version"],
            ["schedule-wake"],
            ["schedule-wake", ""],
            ["schedule-wake", "-1800000000"],
            ["schedule-wake", "+1800000000"],
            ["schedule-wake", "01800000000"],
            ["schedule-wake", "1800000000.5"],
            ["schedule-wake", "1.8e9"],
            ["schedule-wake", "0x6B49D200"],
            ["schedule-wake", " 1800000000"],
            ["schedule-wake", "1800000000\n"],
            ["schedule-wake", "١٨٠٠٠٠٠٠٠٠"],
            ["schedule-wake", "978307199"],
            ["schedule-wake", "4102444801"],
            ["schedule-wake", "99999999999999999999"],
            ["schedule-wake", "1800000000", "1800000001"],
            ["cancel-wake", "tomorrow"],
            ["cancel-wake"],
            ["pmset", "-a", "disablesleep", "1"],
            ["/bin/sh", "-c", "id"],
            ["disable-sleep", "on;id"],
        ]
        for arguments in rejected {
            XCTAssertNil(PrivilegedCommand(arguments: arguments), "\(arguments)")
        }
    }

    func testArgumentsReadBackAsTheSameCommand() {
        let commands: [PrivilegedCommand] = [
            .disableSleep(true), .disableSleep(false), .sleepNow, .scheduleWake(wake), .cancelWake(wake), .version,
        ]
        for command in commands {
            XCTAssertEqual(PrivilegedCommand(arguments: command.arguments), command, "\(command)")
        }
    }

    func testWakeTimesAreWholeSeconds() {
        XCTAssertEqual(
            PrivilegedCommand.scheduleWake(wake.addingTimeInterval(0.4)).arguments,
            ["schedule-wake", "1800000000"]
        )
        XCTAssertEqual(
            PrivilegedCommand.cancelWake(wake.addingTimeInterval(0.6)).arguments,
            ["cancel-wake", "1800000001"]
        )
    }

    func testOnlyVersionRunsWithoutRoot() {
        XCTAssertFalse(PrivilegedCommand.version.needsRoot)
        for command: PrivilegedCommand in [.disableSleep(true), .disableSleep(false), .sleepNow, .scheduleWake(wake), .cancelWake(wake)] {
            XCTAssertTrue(command.needsRoot, "\(command)")
        }
    }

    func testPaths() {
        XCTAssertEqual(PrivilegedTool.installedPath, "/Library/PrivilegedHelperTools/io.github.alioun.dead-awake.power")
        XCTAssertEqual(
            PrivilegedTool.bundledURL(inBundle: URL(fileURLWithPath: "/Applications/Dead Awake.app")).path,
            "/Applications/Dead Awake.app/Contents/MacOS/DeadAwakePower"
        )
    }
}
