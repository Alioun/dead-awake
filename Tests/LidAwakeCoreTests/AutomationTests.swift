import LidAwakeShared
import XCTest
@testable import LidAwakeCore

@MainActor
final class AutomationTests: XCTestCase {
    private var mode: MainSwitch = .off
    private var selected: [MainSwitch] = []
    private var selectRefusal: String?
    private var keptMinutes: [Int] = []
    private var keepRefusal: String?
    private var ready = false
    private var automation: Automation!

    override func setUp() async throws {
        mode = .off
        selected = []
        selectRefusal = nil
        keptMinutes = []
        keepRefusal = nil
        ready = false
        automation = Automation(
            snapshot: { [unowned self] in
                StatusSnapshot(
                    mode: mode.position,
                    keepingAwake: true,
                    paused: false,
                    sleepsAt: Date(timeIntervalSince1970: 1_795_996_800),
                    sessions: []
                )
            },
            mode: { [unowned self] in mode },
            selectMode: { [unowned self] newMode in
                XCTAssertTrue(ready, "a change waits for the launch restore")
                selected.append(newMode)
                if selectRefusal == nil {
                    mode = newMode
                }
                return selectRefusal
            },
            keepAwake: { [unowned self] minutes in
                keptMinutes.append(minutes)
                return keepRefusal
            },
            waitUntilReady: { [unowned self] in ready = true }
        )
    }

    func testStatusIsTheCommandLineToolsJSON() async throws {
        mode = .automatic
        let json = await automation.statusJSON()
        let expected = try CommandLineJSON.statusText(StatusSnapshot(
            mode: .automatic,
            keepingAwake: true,
            paused: false,
            sleepsAt: Date(timeIntervalSince1970: 1_795_996_800),
            sessions: []
        ))
        XCTAssertEqual(json, expected)
        XCTAssertTrue(ready)
        let decoded = try CommandLineJSON.decoder().decode(StatusSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.mode, .automatic)
    }

    func testSetModeMovesTheSwitch() async throws {
        try await automation.setMode(.on)
        XCTAssertEqual(selected, [.on])
    }

    func testARefusedModeThrowsTheReason() async {
        selectRefusal = "Approval needed."
        do {
            try await automation.setMode(.automatic)
            XCTFail("the refusal should throw")
        } catch {
            XCTAssertEqual(error as? Automation.Refusal, Automation.Refusal("Approval needed."))
            XCTAssertEqual(error.localizedDescription, "Approval needed.")
        }
    }

    func testKeepAwakeWhileOffMovesTheSwitchToAutomaticFirst() async throws {
        try await automation.keepAwake(minutes: 45)
        XCTAssertEqual(selected, [.automatic])
        XCTAssertEqual(keptMinutes, [45])
    }

    func testKeepAwakeLeavesAutomaticAndOnAsTheyAre() async throws {
        for position in [MainSwitch.automatic, .on] {
            mode = position
            try await automation.keepAwake(minutes: 10)
            XCTAssertEqual(mode, position)
        }
        XCTAssertEqual(selected, [])
        XCTAssertEqual(keptMinutes, [10], "On already holds, so Keep Awake sets no deadline there")
    }

    func testKeepAwakeStopsWhenTheSwitchCannotLeaveOff() async {
        selectRefusal = "Approval needed."
        do {
            try await automation.keepAwake(minutes: 45)
            XCTFail("the refusal should throw")
        } catch {
            XCTAssertEqual(error as? Automation.Refusal, Automation.Refusal("Approval needed."))
        }
        XCTAssertEqual(keptMinutes, [])
    }

    func testARefusedKeepAwakeThrowsTheReason() async {
        mode = .automatic
        keepRefusal = "The battery reached 50 °C."
        do {
            try await automation.keepAwake(minutes: 30)
            XCTFail("the refusal should throw")
        } catch {
            XCTAssertEqual(error as? Automation.Refusal, Automation.Refusal("The battery reached 50 °C."))
        }
    }

    func testKeepAwakeTakesOneMinuteToOneDay() async throws {
        mode = .automatic
        XCTAssertEqual(Automation.keepAwakeMinutes, 1...1440)
        for minutes in [0, -5, 1441] {
            do {
                try await automation.keepAwake(minutes: minutes)
                XCTFail("\(minutes) minutes should be refused")
            } catch {
                XCTAssertTrue(error is Automation.Refusal)
            }
        }
        try await automation.keepAwake(minutes: 1)
        try await automation.keepAwake(minutes: 1440)
        XCTAssertEqual(keptMinutes, [1, 1440])
    }
}
