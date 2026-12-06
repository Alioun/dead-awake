import LidAwakeShared
import XCTest

final class CommandLineProtocolTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_795_996_800)

    private var snapshot: StatusSnapshot {
        StatusSnapshot(
            mode: .automatic,
            keepingAwake: true,
            paused: false,
            sleepsAt: nil,
            sessions: [
                StatusSnapshot.Session(
                    id: "report:deploy",
                    kind: .namedRun,
                    name: "deploy",
                    folder: nil,
                    state: .working,
                    startedAt: start,
                    changedAt: start.addingTimeInterval(90)
                ),
            ]
        )
    }

    /// The README documents this text; a change here is a change of the documented shape.
    func testStatusJSONMatchesTheDocumentedShape() throws {
        XCTAssertEqual(try CommandLineJSON.statusText(snapshot), """
        {
          "keepingAwake" : true,
          "mode" : "automatic",
          "paused" : false,
          "schema" : 1,
          "sessions" : [
            {
              "changedAt" : "2026-11-30T00:01:30Z",
              "folder" : null,
              "id" : "report:deploy",
              "kind" : "namedRun",
              "name" : "deploy",
              "startedAt" : "2026-11-30T00:00:00Z",
              "state" : "working"
            }
          ],
          "sleepsAt" : null
        }
        """)
    }

    func testStatusJSONWritesFolderAndSleepTime() throws {
        var value = snapshot
        value.sleepsAt = start.addingTimeInterval(600)
        value.sessions[0].folder = "/Users/me/projects/app"
        let text = try CommandLineJSON.statusText(value)
        XCTAssertTrue(text.contains(#""sleepsAt" : "2026-11-30T00:10:00Z""#), text)
        XCTAssertTrue(text.contains(#""folder" : "/Users/me/projects/app""#), text)
    }

    func testStatusJSONReadsBack() throws {
        let data = try CommandLineJSON.encoder(pretty: true).encode(snapshot)
        XCTAssertEqual(try CommandLineJSON.decoder().decode(StatusSnapshot.self, from: data), snapshot)
    }

    func testEveryKindStateAndModeHasItsDocumentedName() {
        XCTAssertEqual(StatusSnapshot.Kind.allCases.map(\.rawValue), ["agent", "build", "sleepAssertion", "namedRun"])
        XCTAssertEqual(StatusSnapshot.State.allCases.map(\.rawValue), ["working", "waiting", "finished"])
        XCTAssertEqual(SwitchPosition.allCases.map(\.rawValue), ["off", "automatic", "on"])
    }

    func testRequestsAndRepliesRoundTripOnOneLine() throws {
        let requests: [CommandLineRequest] = [
            .status,
            .setMode(.on),
            .beginRun(name: "make release", folder: "/tmp/x"),
            .beginRun(name: "line\nbreak", folder: nil),
            .finishRun(exitCode: 2, notify: true),
            .report(name: "nightly", state: .waiting, folder: nil),
            .hook(HookReport(agent: .claudeCode, session: "s1", state: .working, folder: "/tmp/x", pid: 42, startTime: 7)),
            .hook(HookReport(agent: .codex, session: "s2", state: .done, folder: nil)),
        ]
        for request in requests {
            let data = try CommandLineJSON.encoder().encode(request)
            XCTAssertFalse(data.contains(0x0A), "a request must fit on one line")
            XCTAssertEqual(try CommandLineJSON.decoder().decode(CommandLineRequest.self, from: data), request)
        }
        let replies: [CommandLineReply] = [.done, .refused("no"), .status(snapshot)]
        for reply in replies {
            let data = try CommandLineJSON.encoder().encode(reply)
            XCTAssertFalse(data.contains(0x0A))
            XCTAssertEqual(try CommandLineJSON.decoder().decode(CommandLineReply.self, from: data), reply)
        }
    }

    func testSocketPathSitsInTheAppSupportFolder() {
        XCTAssertEqual(
            CommandLineSocket.defaultPath(home: "/Users/me"),
            "/Users/me/Library/Application Support/io.github.alioun.dead-awake/cli.sock"
        )
    }

    func testConnectRejectsAPathTooLongForASocket() {
        let path = "/tmp/" + String(repeating: "x", count: 200)
        XCTAssertThrowsError(try CommandLineSocket.connect(to: path)) { error in
            XCTAssertEqual(error as? CommandLineSocket.Failure, .pathTooLong(path))
        }
    }
}
