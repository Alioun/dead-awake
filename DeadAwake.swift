import AppKit
import IOKit
import IOKit.ps
import ServiceManagement
import os

// The user's intent ("armed") is one stored flag. The real switch is pmset's
// SleepDisabled. Every change runs reconcile(), which makes SleepDisabled equal
// armed && on AC power, so the Mac never stays awake in a bag on battery.

let pmset = "/usr/bin/pmset"
let log = Logger(subsystem: "io.github.alioun.dead-awake", category: "lid")

@discardableResult
func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func sleepDisabled() -> Bool {
    let line = run(pmset, ["-g"]).output
        .split(separator: "\n")
        .first { $0.contains("SleepDisabled") }
    return line?.split(whereSeparator: \.isWhitespace).last == "1"
}

func onACPower() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
    else { return false } // Unknown power counts as battery, so the Mac may sleep.
    return (type as String) == kIOPMACPowerKey
}

func lidClosed() -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { IOObjectRelease(root) }
    let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
    return (state?.takeRetainedValue() as? Bool) == true
}

/// With an external display attached, a closed lid is macOS's own clamshell mode,
/// and the user works on that display.
func externalDisplayConnected() -> Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &count)
    return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
}

func builtInDisplayAwake() -> Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &count)
    return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
}

func screenLocked() -> Bool {
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
}

/// macOS's own lock (Control-Command-Q), from the private login framework.
let lockScreen: (@convention(c) () -> Int32)? = {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
          let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
    return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
}()

/// kIOPMMessageClamshellStateChange, which Swift does not import.
let clamshellStateChange: UInt32 = 0xE003_4100

/// True when this user may run the pmset commands through `sudo -n`, whoever installed the rule.
/// It re-applies the current value, which changes nothing. `sudo -l` would not do: it
/// reports commands an admin may run with a password too.
func ruleWorks() -> Bool { setSleepDisabled(sleepDisabled()) }

func setSleepDisabled(_ on: Bool) -> Bool {
    run("/usr/bin/sudo", ["-n", pmset, "-a", "disablesleep", on ? "1" : "0"]).status == 0
}

/// Installs a sudoers rule that lets this user run only the three pmset
/// commands without a password. Shows one macOS admin prompt.
func installRule() -> Bool {
    let user = NSUserName()
    guard !user.isEmpty, user.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else { return false }
    // sudo skips files in sudoers.d whose name contains a dot.
    let fileUser = user.replacingOccurrences(of: ".", with: "_")
    let sudoersPath = "/etc/sudoers.d/dead-awake-" + fileUser
    // Versions 1.0 and 1.1, named Lid Awake, installed the same rule under this name.
    let oldPath = "/etc/sudoers.d/lid-awake-" + fileUser
    let rule = "\(user) ALL=(root) NOPASSWD: \(pmset) -a disablesleep 0, \(pmset) -a disablesleep 1, \(pmset) sleepnow"
    // Root writes the rule into its own mktemp file, so no user process can swap it before install.
    let script = [
        "t=$(/usr/bin/mktemp /tmp/dead-awake.XXXXXX) || exit 1",
        "printf '%s\\n' '\(rule)' > $t",
        "/usr/sbin/visudo -cqf $t && /usr/bin/install -m 0440 -o root -g wheel $t \(sudoersPath) && /bin/rm -f \(oldPath); s=$?",
        "/bin/rm -f $t",
        "exit $s",
    ].joined(separator: "; ")
    let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    var error: NSDictionary?
    NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
    return error == nil
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let toggle = NSMenuItem(title: "Stay awake with lid closed", action: #selector(toggleArmed), keyEquivalent: "")
    let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let approve = NSMenuItem(title: "Approve once to turn it off on battery…", action: #selector(approveRule), keyEquivalent: "")
    let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
    var lastError: String?
    /// A failed sleepnow means the installed rule lacks it. Stays set until a new approval.
    var sleepFailed = false

    var armed: Bool {
        get { UserDefaults.standard.bool(forKey: "armed") }
        set { UserDefaults.standard.set(newValue, forKey: "armed") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // A setting made in a terminal counts as the user's intent.
        if sleepDisabled() { armed = true }
        for i in [toggle, approve, login] { i.target = self }
        status.isEnabled = false
        menu.items = [toggle, status, approve, .separator(), login, .separator(),
                      NSMenuItem(title: "Quit Dead Awake", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        menu.delegate = self
        item.menu = menu

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().reconcile()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        // Lid events lock the screen at once. Once locked, macOS itself blanks a
        // display that wakes within 30 s, even while an app holds it awake.
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        let port = IONotificationPortCreate(kIOMainPortDefault)
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        var notifier: io_object_t = 0
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { ctx, _, type, _ in
            if type == clamshellStateChange { Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().secureClosedLid() }
        }, context, &notifier)
        IOObjectRelease(root)
        reconcile()
        // Without the rule the app cannot undo the setting on battery or at quit.
        // Ask after the menu bar icon exists, so the prompt has a visible owner.
        DispatchQueue.main.async { [self] in
            if armed, !ruleWorks(), installRule() { reconcile() }
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        // Normal lid sleep comes back whenever the app is not running to watch the battery.
        if sleepDisabled() { _ = setSleepDisabled(false) }
    }

    /// While the setting keeps a closed Mac running, lock it and turn its display off,
    /// as sleep would have.
    func secureClosedLid() {
        guard lidClosed(), sleepDisabled(), !externalDisplayConnected() else { return }
        if !screenLocked() {
            let result = lockScreen?() ?? -1
            log.notice("lid closed: lock returned \(result)")
        }
        if builtInDisplayAwake() {
            run(pmset, ["displaysleepnow"])
            log.notice("lid closed: display sleep")
        }
    }

    func reconcile() {
        let ac = onACPower()
        let want = armed && ac
        lastError = nil
        if sleepDisabled() != want {
            if !setSleepDisabled(want) {
                lastError = "Could not change the setting"
            } else if !ac, lidClosed() {
                // macOS decided about lid sleep at the unplug, while sleep was
                // still disabled, and does not decide again. Sleep now instead.
                sleepFailed = run("/usr/bin/sudo", ["-n", pmset, "sleepnow"]).status != 0
            }
        }
        // Covers a launch, or the setting turning on, with the lid already closed.
        secureClosedLid()
        refresh()
    }

    func refresh() {
        let awake = sleepDisabled()
        let name = awake ? "sun.max.fill" : "moon.zzz"
        item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: awake ? "Stays awake with lid closed" : "Sleeps with lid closed")
        toggle.state = armed ? .on : .off
        let approved = ruleWorks()
        approve.isHidden = (approved && !sleepFailed) || !armed
        status.title = lastError
            ?? (sleepFailed ? "Could not sleep at unplug: approve again" : nil)
            ?? (awake && !approved ? "Not approved: stays awake on battery and after quit"
                : awake ? "On: closing the lid keeps the Mac running"
                : armed && !onACPower() ? "Paused on battery: closing the lid sleeps"
                : "Off: closing the lid sleeps")
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.state = .mixed
        default: login.state = .off
        }
    }

    // While running, the app owns the setting, so opening the menu also repairs drift.
    func menuWillOpen(_ menu: NSMenu) { reconcile() }

    @objc func toggleArmed() {
        if !ruleWorks(), !installRule() { return refresh() }
        armed.toggle()
        reconcile()
        if lastError != nil { armed = sleepDisabled(); refresh() }
    }

    @objc func approveRule() {
        if installRule() { sleepFailed = false; reconcile() }
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            lastError = "Open at login failed: \(error.localizedDescription)"
        }
        refresh()
    }
}

let app = NSApplication.shared
let delegate = App()
// A kill (pkill, a reinstall) quits through applicationWillTerminate like the menu's Quit.
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { app.terminate(nil) }
sigterm.resume()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
