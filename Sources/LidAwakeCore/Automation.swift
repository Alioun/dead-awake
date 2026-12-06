import Foundation
import LidAwakeShared

/// What the `deadawake://` links and the Shortcuts actions do. They move the switch the way the
/// command line tool does, and read the same status as `dead-awake status --json`.
@MainActor
public final class Automation {
    /// Dead Awake did not do what was asked; the text says why.
    public struct Refusal: LocalizedError, Equatable {
        public let text: String

        public init(_ text: String) {
            self.text = text
        }

        public var errorDescription: String? { text }
    }

    /// The minutes Keep Awake accepts, up to the longest timer cap.
    public static let keepAwakeMinutes = 1...(SafetySettings.timerRange.upperBound / 60)

    private let snapshot: () -> StatusSnapshot
    private let mode: () -> MainSwitch
    private let selectMode: (MainSwitch) async -> String?
    private let keepAwake: (Int) async -> String?
    private let waitUntilReady: () async -> Void

    /// `selectMode` moves the switch and returns why it did not move, nil when it did. `keepAwake`
    /// holds the Mac for the minutes and returns why it does not, nil when it does. Every call waits
    /// for `waitUntilReady`, so a change made at launch is not undone by the restore.
    public init(
        snapshot: @escaping () -> StatusSnapshot,
        mode: @escaping () -> MainSwitch,
        selectMode: @escaping (MainSwitch) async -> String?,
        keepAwake: @escaping (Int) async -> String?,
        waitUntilReady: @escaping () async -> Void = {}
    ) {
        self.snapshot = snapshot
        self.mode = mode
        self.selectMode = selectMode
        self.keepAwake = keepAwake
        self.waitUntilReady = waitUntilReady
    }

    public func status() async -> StatusSnapshot {
        await waitUntilReady()
        return snapshot()
    }

    /// The status as `dead-awake status --json` prints it.
    public func statusJSON() async -> String {
        (try? CommandLineJSON.statusText(await status())) ?? "{}"
    }

    public func setMode(_ newMode: MainSwitch) async throws {
        await waitUntilReady()
        if let refusal = await selectMode(newMode) {
            throw Refusal(refusal)
        }
    }

    /// Holds the Mac for `minutes` from now, even when no work runs; the timer cap and the
    /// protections still end the hold. While the switch is Off, it moves to Automatic first. On
    /// already holds the Mac, so it changes nothing there. A deadline set in On would otherwise
    /// keep holding after a later switch to Automatic.
    public func keepAwake(minutes: Int) async throws {
        await waitUntilReady()
        guard Self.keepAwakeMinutes.contains(minutes) else {
            throw Refusal(String(localized: "Choose between 1 and 1440 minutes."))
        }
        if mode() == .on { return }
        if mode() == .off, let refusal = await selectMode(.automatic) {
            throw Refusal(refusal)
        }
        if let refusal = await keepAwake(minutes) {
            throw Refusal(refusal)
        }
    }
}

extension Automation {
    /// Acts on `controller`. `selectMode` is the command line tool's, so the links and Shortcuts
    /// refuse a change with the same words.
    public convenience init(
        controller: ModeController,
        selectMode: @escaping (MainSwitch) async -> String?,
        waitUntilReady: @escaping () async -> Void
    ) {
        self.init(
            snapshot: { controller.statusSnapshot() },
            mode: { controller.mode },
            selectMode: selectMode,
            keepAwake: { minutes in
                if await controller.keepAwake(minutes: minutes) { return nil }
                if let message = controller.message { return message.text }
                return String(localized: "A protection, the timer cap or an error stopped the last hold. Dead Awake holds the Mac again once no session works.")
            },
            waitUntilReady: waitUntilReady
        )
    }
}
