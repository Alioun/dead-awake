import LidAwakeCore

/// Hands the running app's `Automation` to the Shortcuts actions. macOS can run an action while
/// the app is still launching; the action then waits until the app delegate has set it up.
@MainActor
enum AppAutomation {
    private static var automation: Automation?
    private static var waiting: [CheckedContinuation<Automation, Never>] = []

    static func register(_ automation: Automation) {
        self.automation = automation
        let waiting = self.waiting
        self.waiting = []
        for continuation in waiting {
            continuation.resume(returning: automation)
        }
    }

    static func shared() async -> Automation {
        if let automation {
            return automation
        }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
