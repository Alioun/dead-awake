import Foundation
import IOKit.pwr_mgt
import LidAwakeShared

// The root tool. The helper agent runs it through `sudo -n`; the sudoers rule allows any
// arguments, so the command is parsed before anything touches the system.

private func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("\(PrivilegedTool.identifier): \(message)\n".utf8))
    exit(status)
}

/// Runs a system tool with an empty environment, its output passed through.
private func run(_ path: String, _ arguments: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = [:]
    do {
        try process.run()
    } catch {
        fail("could not run \(path): \(error.localizedDescription)", status: PrivilegedTool.Exit.failed)
    }
    process.waitUntilExit()
    return process.terminationStatus == 0 ? 0 : PrivilegedTool.Exit.failed
}

private func powerEvent(_ result: IOReturn, _ what: String) -> Int32 {
    guard result == kIOReturnSuccess else {
        fail("\(what) failed with IOReturn \(result)", status: PrivilegedTool.Exit.failed)
    }
    return 0
}

guard let command = PrivilegedCommand(arguments: Array(CommandLine.arguments.dropFirst())) else {
    fail(
        "usage: disable-sleep on|off | sleep-now | schedule-wake <seconds> | cancel-wake <seconds> | version",
        status: PrivilegedTool.Exit.usage
    )
}
if command.needsRoot && geteuid() != 0 {
    fail("must run as root", status: PrivilegedTool.Exit.notRoot)
}

let owner = HelperConstants.helperIdentifier as CFString
let wake = kIOPMAutoWake as CFString
switch command {
case .version:
    print(HelperBuild.identifier(ofImage: #dsohandle) ?? "unknown")
    exit(0)
case .disableSleep(let on):
    exit(run("/usr/bin/pmset", ["-a", "disablesleep", on ? "1" : "0"]))
case .sleepNow:
    exit(run("/usr/bin/pmset", ["sleepnow"]))
case .scheduleWake(let time):
    exit(powerEvent(IOPMSchedulePowerEvent(time as CFDate, owner, wake), "scheduling the wake"))
case .cancelWake(let time):
    exit(powerEvent(IOPMCancelScheduledPowerEvent(time as CFDate, owner, wake), "cancelling the wake"))
}
