import Foundation
import LidAwakeCore

/// `--check-update`: checks right away, ignoring the setting and the daily limit,
/// and saves nothing.
enum UpdateCommand {
    static let flag = "--check-update"

    static func run() async -> Int32 {
        let current = AppVersion.installedText
        let answer = await WebFirstReleaseSource(appVersion: current).answer()
        let report = UpdateCheckReport.line(result: answer.result, current: current, origin: answer.origin)
        print(report.text)
        return report.exitCode
    }
}
