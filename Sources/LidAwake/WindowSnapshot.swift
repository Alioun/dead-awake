import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI
import UniformTypeIdentifiers

/// `--render-window <folder>`: draws the window in Off, Automatic and On, with the settings
/// collapsed and expanded, Automatic with made-up working sessions, Off with the update banner,
/// Automatic with the automatic logout warning, Off expanded in a window limited to 600 points,
/// Automatic expanded with both banners, On expanded with Only while charging on, On collapsed
/// and paused on battery, On expanded with made-up watched apps, On expanded with SLEEP AND WAKE
/// or GENERAL collapsed, and the lines under settings that do nothing now:
/// Wake at on battery, a Mac without a battery and the pause banner with the timer on, without
/// touching the helper, the login item, the display, the network or the saved settings.
/// It also draws the content of the wake time popover, the activity log window from made-up
/// entries, with the log file left alone, the Watched Apps window with made-up apps, also with
/// the list in focus and one row chosen, What's new with and without made-up missed versions,
/// its pictures on their last frame, and How to use Dead Awake, the last two in their own window.
enum WindowSnapshot {
    static let flag = "--render-window"

    /// nil when the flag is absent; `.failure` when it has no folder after it.
    static func folder(from arguments: [String]) -> Result<URL, UsageError>? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let next = arguments.index(after: index)
        guard next < arguments.endIndex, !arguments[next].isEmpty, !arguments[next].hasPrefix("-") else {
            return .failure(UsageError())
        }
        return .success(URL(fileURLWithPath: arguments[next], isDirectory: true))
    }

    struct UsageError: Error {
        let message = "usage: DeadAwake --render-window <folder>"
    }

    @MainActor
    static func run(folder: URL) -> Int32 {
        // Switches and segmented controls draw their colored look only in the key window of
        // the active app. The app is not activated, so the focus stays where it is; it only
        // reports itself active, which lets the offscreen window become key.
        _ = ActiveLookingApplication.shared
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for shot in Shot.all {
                let file = folder.appendingPathComponent(shot.fileName)
                try render(shot).write(to: file)
                print(file.path)
            }
            for isDark in [false, true] {
                let file = folder.appendingPathComponent("wake-time-picker-\(isDark ? "dark" : "light").png")
                try renderWakeTimePicker(isDark: isDark).write(to: file)
                print(file.path)
            }
            for shot in LogShot.all {
                let file = folder.appendingPathComponent(shot.fileName)
                try render(shot).write(to: file)
                print(file.path)
            }
            for isChosen in [false, true] {
                for isDark in [false, true] {
                    let name = "watched-apps-\(isChosen ? "chosen-" : "")\(isDark ? "dark" : "light").png"
                    let file = folder.appendingPathComponent(name)
                    try renderWatchedApps(isDark: isDark, isChosen: isChosen).write(to: file)
                    print(file.path)
                }
            }
            for shot in InfoShot.all {
                let file = folder.appendingPathComponent(shot.fileName)
                try renderPage(isDark: shot.isDark, visibleHeight: shot.visibleHeight) { close in
                    shot.content(close: close)
                }.write(to: file)
                print(file.path)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("render-window: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private struct Shot {
        let mode: MainSwitch
        let isExpanded: Bool
        let isDark: Bool
        var showsUpdate = false
        var showsAutoLogout = false
        var chargingOnly = false
        /// The helper answers that the session is paused on battery.
        var paused = false
        var wakeOn = false
        var watched: [String] = []
        /// Made-up sessions; working ones make Automatic hold the Mac awake.
        var sessions: [ShotSession] = []
        var timerOn = false
        /// Stands in for the power source, so the shots do not depend on this Mac.
        var power = PowerReading(battery: .percent(82), source: .ac)
        var maxHeight: CGFloat?
        var sleepAndWakeExpanded = true
        var generalExpanded = true
        var name: String?

        static let all = [
            Shot(mode: .off, isExpanded: false, isDark: false),
            Shot(mode: .off, isExpanded: false, isDark: true),
            Shot(mode: .off, isExpanded: true, isDark: false),
            Shot(mode: .off, isExpanded: true, isDark: true),
            Shot(mode: .automatic, isExpanded: false, isDark: false),
            Shot(mode: .automatic, isExpanded: false, isDark: true),
            Shot(mode: .automatic, isExpanded: true, isDark: false),
            Shot(mode: .automatic, isExpanded: false, isDark: false, sessions: ShotSession.examples, name: "automatic-working-light.png"),
            Shot(mode: .automatic, isExpanded: false, isDark: true, sessions: ShotSession.examples, name: "automatic-working-dark.png"),
            Shot(mode: .on, isExpanded: false, isDark: false),
            Shot(mode: .on, isExpanded: false, isDark: true),
            Shot(mode: .off, isExpanded: false, isDark: false, showsUpdate: true),
            Shot(mode: .automatic, isExpanded: false, isDark: false, showsAutoLogout: true),
            Shot(mode: .off, isExpanded: true, isDark: false, maxHeight: 600, name: "off-expanded-short-light.png"),
            Shot(
                mode: .automatic,
                isExpanded: true,
                isDark: false,
                showsUpdate: true,
                showsAutoLogout: true,
                name: "automatic-expanded-full-light.png"
            ),
            Shot(mode: .on, isExpanded: true, isDark: false, chargingOnly: true, name: "on-expanded-charging-light.png"),
            Shot(mode: .on, isExpanded: false, isDark: false, chargingOnly: true, paused: true, name: "on-paused-light.png"),
            Shot(mode: .on, isExpanded: false, isDark: true, chargingOnly: true, paused: true, name: "on-paused-dark.png"),
            Shot(mode: .on, isExpanded: true, isDark: false, watched: WatchedAppsShot.watched, name: "on-expanded-watched-light.png"),
            Shot(mode: .on, isExpanded: true, isDark: true, watched: WatchedAppsShot.watched, name: "on-expanded-watched-dark.png"),
            Shot(
                mode: .off,
                isExpanded: true,
                isDark: false,
                wakeOn: true,
                power: PowerReading(battery: .percent(82), source: .battery),
                name: "off-expanded-wake-battery-light.png"
            ),
            Shot(
                mode: .off,
                isExpanded: true,
                isDark: false,
                power: PowerReading(battery: .none, source: .ac),
                name: "off-expanded-no-battery-light.png"
            ),
            Shot(
                mode: .off,
                isExpanded: true,
                isDark: true,
                power: PowerReading(battery: .none, source: .ac),
                name: "off-expanded-no-battery-dark.png"
            ),
            Shot(
                mode: .on,
                isExpanded: false,
                isDark: false,
                chargingOnly: true,
                paused: true,
                timerOn: true,
                name: "on-paused-timer-light.png"
            ),
        ] + [false, true].flatMap { isDark -> [Shot] in
            let look = isDark ? "dark" : "light"
            return [
                Shot(mode: .on, isExpanded: true, isDark: isDark, name: "on-expanded-\(look).png"),
                Shot(
                    mode: .on,
                    isExpanded: true,
                    isDark: isDark,
                    sleepAndWakeExpanded: false,
                    name: "on-expanded-sleep-collapsed-\(look).png"
                ),
                Shot(
                    mode: .on,
                    isExpanded: true,
                    isDark: isDark,
                    generalExpanded: false,
                    name: "on-expanded-general-collapsed-\(look).png"
                ),
            ]
        }

        var fileName: String {
            if let name {
                return name
            }
            if showsUpdate {
                return "off-update-\(isDark ? "dark" : "light").png"
            }
            if showsAutoLogout {
                return "automatic-autologout-\(isDark ? "dark" : "light").png"
            }
            return "\(mode.rawValue)-\(isExpanded ? "expanded" : "collapsed")-\(isDark ? "dark" : "light").png"
        }

        var appearance: NSAppearance {
            NSAppearance(named: isDark ? .darkAqua : .aqua)!
        }
    }

    /// A made-up session for the shots.
    private struct ShotSession {
        let kind: WorkSession.Kind
        let name: String
        let folder: String?
        let state: WorkSession.State

        static let examples = [
            ShotSession(kind: .agent, name: "Claude Code", folder: "/Users/example/projects/dead-awake", state: .working),
            ShotSession(kind: .agent, name: "Codex", folder: "/Users/example/projects/website", state: .waiting),
            ShotSession(kind: .build, name: "make release", folder: nil, state: .working),
        ]
    }

    private static let snapshotSuite = "io.github.alioun.dead-awake.window-snapshot"

    @MainActor
    private static func render(_ shot: Shot) throws -> Data {
        let appearance = shot.appearance
        // Only read: register(defaults:) stays in memory, so nothing is saved.
        let defaults = UserDefaults(suiteName: snapshotSuite)!
        // An empty string is not a version, so the other shots have no update banner.
        defaults.register(defaults: [
            SettingsDisclosurePreference.key: shot.isExpanded,
            SettingsDisclosurePreference.sleepAndWakeKey: shot.sleepAndWakeExpanded,
            SettingsDisclosurePreference.generalKey: shot.generalExpanded,
            UpdateChecker.latestVersionKey: shot.showsUpdate ? "9.9.9" : "",
        ])
        // SafetyPreferences registers its own defaults over these, so the setting goes in the
        // argument domain, which is searched first and kept only in memory.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var shotArguments = arguments
        shotArguments[SafetyPreferences.Key.chargingOnlyEnabled] = shot.chargingOnly
        shotArguments[WakePreferences.Key.wakeEnabled] = shot.wakeOn
        shotArguments[SafetyPreferences.Key.watchedAppPaths] = shot.watched
        shotArguments[SafetyPreferences.Key.timerEnabled] = shot.timerOn
        shotArguments[SafetyPreferences.Key.timerSeconds] = 7200
        shotArguments[WakePreferences.Key.wakeMinuteOfDay] = WakePreferences.defaultMinuteOfDay
        UserDefaults.standard.setVolatileDomain(shotArguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let inert = Inert(paused: shot.paused)
        let controller = ModeController(
            displayAssertion: inert,
            helper: inert,
            sessions: inert,
            preferences: SafetyPreferences(defaults: defaults),
            notifier: inert,
            activity: inert,
            powerSourceMonitor: inert,
            batteryTemperature: NoBatteryTemperature(),
            lidMonitor: inert
        )
        // Setting changes made below are written to the shots' own suite; it is removed afterwards.
        defer { UserDefaults.standard.removePersistentDomain(forName: snapshotSuite) }
        for session in shot.sessions {
            controller.registry.begin(kind: session.kind, name: session.name, projectFolder: session.folder, state: session.state)
        }
        // The display assertion and the helper are inert, so selecting a position keeps nothing awake.
        Task { try? await controller.select(shot.mode) }
        let deadline = Date(timeIntervalSinceNow: 2)
        let holds = shot.mode == .on || shot.sessions.contains { $0.state == .working } && shot.mode == .automatic
        while controller.mode != shot.mode || controller.isHolding != holds, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        guard controller.mode == shot.mode else { throw CocoaError(.fileWriteUnknown) }
        // The helper is never ready here, so the scheduler makes no call.
        let wake = WakeScheduler(
            preferences: WakePreferences(defaults: defaults),
            helper: inert,
            service: inert,
            mode: controller,
            log: inert,
            clockMonitor: inert
        )
        let content = ContentView(
            controller: controller,
            preferences: controller.preferences,
            helperSetup: HelperSetup(helper: inert, selectMode: { _ in }),
            launchAtLogin: LaunchAtLogin(
                service: inert,
                store: inert,
                bundleURL: URL(fileURLWithPath: "/Applications/Dead Awake.app")
            ),
            accent: AccentPreference(defaults: defaults),
            windowStyle: WindowAppearancePreference(defaults: defaults),
            disclosure: SettingsDisclosurePreference(defaults: defaults),
            updates: UpdateChecker(defaults: defaults, source: ReleaseOnlyUpdateSource(inert)),
            // The other shots do not depend on the setting of this Mac.
            autoLogout: AutoLogoutMonitor(
                source: FixedAutoLogout(delay: shot.showsAutoLogout ? 3600 : nil),
                defaults: defaults
            ),
            wake: wake,
            wakePreferences: wake.preferences,
            powerStatus: PowerStatus(source: FixedPower(reading: shot.power), monitor: inert),
            commandLineTool: CommandLineToolInstaller(linkDestination: { nil }, runAdminShell: { _ in .cancelled }),
            openActivityLog: {},
            openWatchedApps: {},
            openWhatsNew: {},
            openHowToUse: {},
            // The offscreen window has no screen, so the limit is set here or not at all.
            heightLimit: .fixed(shot.maxHeight)
        )
        .background(Color(nsColor: .windowBackgroundColor))

        let host = NSHostingView(rootView: content)
        let window = SnapshotWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 320, height: 100),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        // The measured heights decide whether the lower part scrolls, so fit the window again.
        window.setContentSize(host.fittingSize)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        return try png(of: host, appearance: appearance)
    }

    /// The window's content with everything outside it inert, as the shots draw it, for
    /// `--measure-mode-switch`. Starting a session takes as long as it does with the helper, so a
    /// switch between two modes goes through Off as it really does.
    @MainActor
    static func inertWindow(
        isExpanded: Bool,
        reducesMotion: Bool,
        reportCardHeight: @escaping (MainSwitch, CGFloat) -> Void
    ) -> (controller: ModeController, content: AnyView) {
        let defaults = UserDefaults(suiteName: snapshotSuite)!
        defaults.register(defaults: [
            SettingsDisclosurePreference.key: isExpanded,
            UpdateChecker.latestVersionKey: "",
        ])
        let inert = Inert(startDelay: 150_000_000)
        let controller = ModeController(
            displayAssertion: inert,
            helper: inert,
            sessions: inert,
            preferences: SafetyPreferences(defaults: defaults),
            notifier: inert,
            activity: inert,
            powerSourceMonitor: inert,
            batteryTemperature: NoBatteryTemperature(),
            lidMonitor: inert
        )
        let wake = WakeScheduler(
            preferences: WakePreferences(defaults: defaults),
            helper: inert,
            service: inert,
            mode: controller,
            log: inert,
            clockMonitor: inert
        )
        let content = ContentView(
            controller: controller,
            preferences: controller.preferences,
            helperSetup: HelperSetup(helper: inert, selectMode: { _ in }),
            launchAtLogin: LaunchAtLogin(
                service: inert,
                store: inert,
                bundleURL: URL(fileURLWithPath: "/Applications/Dead Awake.app")
            ),
            accent: AccentPreference(defaults: defaults),
            windowStyle: WindowAppearancePreference(defaults: defaults),
            disclosure: SettingsDisclosurePreference(defaults: defaults),
            updates: UpdateChecker(defaults: defaults, source: ReleaseOnlyUpdateSource(inert)),
            autoLogout: AutoLogoutMonitor(source: FixedAutoLogout(delay: nil), defaults: defaults),
            wake: wake,
            wakePreferences: wake.preferences,
            powerStatus: PowerStatus(source: FixedPower(reading: PowerReading(battery: .percent(82), source: .ac)), monitor: inert),
            commandLineTool: CommandLineToolInstaller(linkDestination: { nil }, runAdminShell: { _ in .cancelled }),
            openActivityLog: {},
            openWatchedApps: {},
            openWhatsNew: {},
            openHowToUse: {},
            reducesMotion: reducesMotion,
            reportCardHeight: reportCardHeight
        )
        return (controller, AnyView(content))
    }

    /// Removes the settings `inertWindow` changed.
    static func removeInertSettings() {
        UserDefaults.standard.removePersistentDomain(forName: snapshotSuite)
    }

    /// The popover's own frame is drawn by the system and is not in the picture.
    @MainActor
    private static func renderWakeTimePicker(isDark: Bool) throws -> Data {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        let host = NSHostingView(rootView: WakeTimePicker(minuteOfDay: .constant(WakePreferences.defaultMinuteOfDay)))
        let window = SnapshotWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 100, height: 40),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        return try png(of: host, appearance: appearance)
    }

    @MainActor
    private static func render(_ shot: LogShot) throws -> Data {
        let content = ActivityLogContent(
            entries: shot.isEmpty ? [] : LogShot.entries,
            now: LogShot.now,
            accent: Palette.accent(.blue),
            clear: {}
        )
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        let window = SnapshotWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: ActivityLogWindowController.width, height: shot.height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = shot.appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        return try png(of: host, appearance: shot.appearance)
    }

    @MainActor
    private static func renderWatchedApps(isDark: Bool, isChosen: Bool) throws -> Data {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        let list = WatchedAppList.make(
            running: WatchedAppsShot.running,
            watched: WatchedAppsShot.watched,
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            ownPath: Bundle.main.bundleURL.path,
            name: AppDisplayName.of
        )
        let keyboard = WatchedAppsKeyboard(
            cursor: WatchedAppCursor(rows: list.rowPaths, selected: isChosen ? WatchedAppsShot.chosen : nil),
            hasKeys: isChosen
        )
        let content = WatchedAppsContent(
            list: list,
            canAdd: true,
            accent: Palette.accent(.blue),
            // The made-up apps have no icons of their own.
            icon: { _ in NSWorkspace.shared.icon(for: .applicationBundle) },
            keyboard: keyboard,
            setWatched: { _, _ in },
            toggle: { _ in },
            addOtherApp: {},
            done: {}
        )
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        let window = SnapshotWindow(
            contentRect: NSRect(
                x: -10_000,
                y: -10_000,
                width: WatchedAppsWindowController.width,
                height: WatchedAppsWindowController.initialHeight
            ),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        return try png(of: host, appearance: appearance)
    }

    /// What's new and How to use Dead Awake in their own window, title bar and window buttons
    /// included, as tall as the window opens on a screen whose visible area is `visibleHeight`.
    @MainActor
    private static func renderPage<Content: View>(
        isDark: Bool,
        visibleHeight: CGFloat,
        @ViewBuilder content: @escaping (_ close: @escaping () -> Void) -> Content
    ) throws -> Data {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        let controller = InfoWindowController(title: "", content: content)
        let window = controller.offscreenWindow(appearance: appearance, visibleHeight: visibleHeight)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        defer { window.close() }
        guard let frame = window.contentView?.superview else { throw CocoaError(.fileWriteUnknown) }
        frame.layoutSubtreeIfNeeded()
        return try png(of: frame, appearance: appearance)
    }

    @MainActor
    private static func png(of host: NSView, appearance: NSAppearance) throws -> Data {
        let size = host.bounds.size
        let scale: CGFloat = 2
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.size = size
        // Filled first, so the PNG is opaque even where the window itself would show through.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        appearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
    }
}

/// The log window with entries of every kind over three days, or with none. The shots are drawn
/// in the window's content only, without the title bar.
private struct LogShot {
    let isDark: Bool
    let isEmpty: Bool

    static let all = [
        LogShot(isDark: false, isEmpty: false),
        LogShot(isDark: true, isEmpty: false),
        LogShot(isDark: false, isEmpty: true),
    ]

    var fileName: String {
        "log-\(isEmpty ? "empty-" : "")\(isDark ? "dark" : "light").png"
    }

    /// Taller than the window opens, so every entry is in the picture; the empty log keeps the
    /// opening height.
    var height: CGFloat {
        isEmpty ? ActivityLogWindowController.initialHeight : 780
    }

    var appearance: NSAppearance {
        NSAppearance(named: isDark ? .darkAqua : .aqua)!
    }

    static let now = time(day: 12, hour: 15, minute: 40)

    static let entries: [ActivityEntry] = [
        ActivityEntry(time: time(day: 10, hour: 9, minute: 12), event: .modeOn(.on)),
        ActivityEntry(
            time: time(day: 10, hour: 10, minute: 12),
            event: .modeOff(.on, .stopped(.timer, timerSeconds: 3600))
        ),
        ActivityEntry(time: time(day: 10, hour: 21, minute: 30), event: .modeOn(.automatic)),
        ActivityEntry(time: time(day: 10, hour: 22, minute: 5), event: .paused),
        ActivityEntry(time: time(day: 10, hour: 22, minute: 20), event: .resumed),
        ActivityEntry(
            time: time(day: 11, hour: 10, minute: 23),
            event: .modeOff(.automatic, .workDone(minutes: 5))
        ),
        ActivityEntry(time: time(day: 11, hour: 10, minute: 24), event: .sleep),
        ActivityEntry(time: time(day: 12, hour: 7, minute: 58), event: .wake),
        ActivityEntry(time: time(day: 12, hour: 8, minute: 5), event: .modeOn(.automatic)),
        ActivityEntry(time: time(day: 12, hour: 9, minute: 40), event: .modeOff(.automatic, .batteryHot(celsius: 46))),
    ]

    /// October 2026 in the time zone of this Mac, so the times read the same everywhere.
    private static func time(day: Int, hour: Int, minute: Int) -> Date {
        Calendar.autoupdatingCurrent.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }
}

/// Made-up apps: two watched and open, a background agent that is left out, and one
/// watched app that is not open.
private enum WatchedAppsShot {
    static let watched = ["/Applications/Example Editor.app", "/Applications/Example Shell.app", "/Applications/Example Studio.app"]

    static let running = [
        RunningApp(path: "/Applications/Example Shell.app", name: "Example Shell", bundleIdentifier: "example.shell", isRegular: true),
        RunningApp(path: "/Applications/Example Editor.app", name: "Example Editor", bundleIdentifier: "example.editor", isRegular: true),
        RunningApp(path: "/Applications/Example Notes.app", name: "Example Notes", bundleIdentifier: "example.notes", isRegular: true),
        RunningApp(path: "/Applications/Example Browser.app", name: "Example Browser", bundleIdentifier: "example.browser", isRegular: true),
        RunningApp(path: "/Applications/Example Agent.app", name: "Example Agent", bundleIdentifier: "example.agent", isRegular: false),
    ]

    /// The row chosen with the keys in the shots with the list in focus.
    static let chosen = "/Applications/Example Editor.app"
}

private struct FixedAutoLogout: AutoLogoutSource {
    let delay: Int?

    func delaySeconds() -> Int? { delay }
}

private final class ActiveLookingApplication: NSApplication {
    override var isActive: Bool { true }
}

private struct FixedPower: PowerSourceReading {
    let reading: PowerReading

    func read() -> PowerReading { reading }
}

/// A borderless window cannot become key by default.
private final class SnapshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Stands in for everything outside the window, so drawing it has no effect.
@MainActor
private final class Inert: PowerAssertion, HelperPreparing, HelperInstalling, LidSessionService, StopNotifying,
    ActivityHolding, PowerSourceMonitoring, LidMonitoring, LoginItemService, LaunchAtLoginStore, ReleaseSource,
    ScheduledWakeService, ActivityLogging, ClockChangeMonitoring {
    nonisolated let paused: Bool
    /// How long starting a session takes, in nanoseconds.
    nonisolated let startDelay: UInt64

    init(paused: Bool = false, startDelay: UInt64 = 0) {
        self.paused = paused
        self.startDelay = startDelay
    }

    nonisolated var isHeld: Bool { false }
    nonisolated func acquire() throws {}
    nonisolated func release() {}

    func prepareForSession() async throws {}
    func isReady() async -> Bool { false }

    var state: HelperState { .ready }
    var isInApplications: Bool { true }
    func refresh() async {}
    func install() async {}
    func approve() async -> ToolApprovalResult { .cancelled }

    nonisolated func startSession(leaseSeconds: Int, safety: SafetySettings) async throws {
        if startDelay > 0 {
            try await Task.sleep(nanoseconds: startDelay)
        }
    }
    nonisolated func renewSession(leaseSeconds: Int, safety: SafetySettings) async throws {}
    nonisolated func endSession() async throws {}
    nonisolated func clearLeftover() async throws {}
    nonisolated func sessionStatus() async throws -> HelperSessionStatus {
        guard paused else { throw CancellationError() }
        return HelperSessionStatus(
            flag: .off,
            session: .ours,
            timerRemaining: nil,
            power: PowerReading(battery: .percent(82), source: .battery),
            thermal: .nominal,
            paused: true
        )
    }
    nonisolated func lastStopReason() async throws -> StopRecord? { nil }
    nonisolated func clearStopReason() async throws {}

    func requestAuthorization() {}
    func post(title: String, body: String) {}

    nonisolated func begin() {}
    nonisolated func end() {}

    nonisolated func start(_ handler: @escaping () -> Void) {}
    nonisolated func start(_ handler: @escaping (_ closed: Bool) -> Void) {}

    nonisolated var status: LoginItemStatus { .enabled }
    nonisolated func register() throws {}
    nonisolated func unregister() throws {}

    nonisolated func setScheduledWake(minuteOfDay: Int) async throws {}
    nonisolated func scheduledWakes() async throws -> [Date] { [] }

    func record(_ event: ActivityEvent, at time: Date?) {}

    nonisolated func latestRelease() async throws -> ReleaseLookup { throw CancellationError() }

    nonisolated var isInitialized: Bool {
        get { true }
        set {}
    }
}

/// What's new and How to use Dead Awake. The screen is as tall as a 14-inch MacBook Pro's, or
/// short enough for What's new to scroll.
private struct InfoShot {
    enum Page {
        case whatsNew(releases: [WhatsNewRelease], earlierCount: Int)
        case howToUse
    }

    let name: String
    let page: Page
    let isDark: Bool
    var visibleHeight: CGFloat = 1000

    var fileName: String { "\(name)-\(isDark ? "dark" : "light").png" }

    static let current = WhatsNewRelease.history
    /// Made-up versions with features of their own, as after three missed updates and two more.
    static let missed = [
        WhatsNewRelease(version: "1.4.0", features: [.languages]),
        WhatsNewRelease(version: "1.3.0", features: [.languages]),
    ] + WhatsNewRelease.history

    static let all: [InfoShot] = [false, true].flatMap { isDark in
        [
            InfoShot(name: "whats-new", page: .whatsNew(releases: current, earlierCount: 0), isDark: isDark),
            InfoShot(name: "whats-new-three", page: .whatsNew(releases: missed, earlierCount: 2), isDark: isDark),
            InfoShot(name: "how-to-use", page: .howToUse, isDark: isDark),
        ]
    } + [
        InfoShot(
            name: "whats-new-three-short",
            page: .whatsNew(releases: missed, earlierCount: 2),
            isDark: false,
            visibleHeight: 700
        ),
    ]

    @MainActor @ViewBuilder
    func content(close: @escaping () -> Void) -> some View {
        switch page {
        case let .whatsNew(releases, earlierCount):
            WhatsNewContent(
                releases: releases,
                earlierCount: earlierCount,
                accent: Palette.accent(.blue),
                isStill: true,
                close: close
            )
        case .howToUse:
            HelpContent(
                accent: Palette.accent(.blue),
                onAccent: Palette.onAccent(.blue),
                version: AppVersion.installedText,
                close: close
            )
        }
    }
}
