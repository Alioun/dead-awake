import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI
import UniformTypeIdentifiers

/// `--render-window <folder>`: draws the menu bar window in Off, Automatic and On, with made-up
/// sessions waiting, working and finished, more sessions than lanes, Off with the update banner, Automatic with the automatic logout
/// warning, Off in a window limited to 600 points, Automatic with both banners, On paused on
/// battery, also with the timer on, without touching the helper, the login item, the display,
/// the network or the saved settings. It also draws each pane of the Settings window, title bar
/// and toolbar included, the Agents pane with made-up apps, the Protections and General panes on a
/// Mac without a battery and with Wake at on battery, the run report window from made-up runs,
/// with the runs file left alone, What's new with and without made-up missed versions,
/// and How to use Dead Awake, the last two in their own window.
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
            for shot in ReportShot.all {
                let file = folder.appendingPathComponent(shot.fileName)
                try render(shot).write(to: file)
                print(file.path)
            }
            for shot in SettingsShot.all {
                let file = folder.appendingPathComponent(shot.fileName)
                try render(shot).write(to: file)
                print(file.path)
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
        let isDark: Bool
        var showsUpdate = false
        var showsAutoLogout = false
        var chargingOnly = false
        /// The helper answers that the session is paused on battery.
        var paused = false
        /// Made-up sessions; working ones make Automatic hold the Mac awake.
        var sessions: [ShotSession] = []
        var timerOn = false
        /// Stands in for the power source, so the shots do not depend on this Mac.
        var power = PowerReading(battery: .percent(82), source: .ac)
        var maxHeight: CGFloat?
        var name: String?

        static let all = [
            Shot(mode: .off, isDark: false),
            Shot(mode: .off, isDark: true),
            Shot(mode: .automatic, isDark: false),
            Shot(mode: .automatic, isDark: true),
            Shot(mode: .automatic, isDark: false, sessions: ShotSession.lastFinished, name: "automatic-empty-light.png"),
            Shot(mode: .automatic, isDark: true, sessions: ShotSession.lastFinished, name: "automatic-empty-dark.png"),
            Shot(mode: .automatic, isDark: false, sessions: ShotSession.examples, power: Shot.onBattery, name: "automatic-working-light.png"),
            Shot(mode: .automatic, isDark: true, sessions: ShotSession.examples, power: Shot.onBattery, name: "automatic-working-dark.png"),
            Shot(mode: .automatic, isDark: true, sessions: ShotSession.many, name: "automatic-many-dark.png"),
            Shot(mode: .automatic, isDark: false, sessions: ShotSession.agentsWorking, name: "automatic-agents-light.png"),
            Shot(mode: .on, isDark: false),
            Shot(mode: .on, isDark: true, sessions: ShotSession.agentsWorking, name: "on-working-dark.png"),
            Shot(mode: .off, isDark: true, sessions: ShotSession.agentsWorking, name: "off-working-dark.png"),
            Shot(mode: .off, isDark: false, showsUpdate: true),
            Shot(mode: .automatic, isDark: false, showsAutoLogout: true),
            Shot(mode: .off, isDark: false, maxHeight: 480, name: "off-short-light.png"),
            Shot(mode: .automatic, isDark: false, showsUpdate: true, showsAutoLogout: true, name: "automatic-full-light.png"),
            Shot(mode: .on, isDark: false, chargingOnly: true, paused: true, name: "on-paused-light.png"),
            Shot(mode: .on, isDark: true, chargingOnly: true, paused: true, name: "on-paused-dark.png"),
            Shot(mode: .on, isDark: false, chargingOnly: true, paused: true, timerOn: true, name: "on-paused-timer-light.png"),
        ]

        static let onBattery = PowerReading(battery: .percent(64), source: .battery)
        /// The time the shots are drawn at, so the axis reads the same each time.
        static let now = ReportShot.time(day: 17, hour: 23, minute: 10)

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
            return "\(mode.rawValue)-\(isDark ? "dark" : "light").png"
        }

        var appearance: NSAppearance {
            NSAppearance(named: isDark ? .darkAqua : .aqua)!
        }
    }

    /// A made-up session for the shots, with its times in minutes before `Shot.now`.
    private struct ShotSession {
        let kind: WorkSession.Kind
        let name: String
        var folder: String?
        var subject: String?
        let started: Int
        /// When it began to wait; nil while it works.
        var waiting: Int?
        /// When it finished; nil while it runs.
        var finished: Int?

        /// One waiting, one working and one build, as in docs/design/popover-dark.png.
        static let examples = [
            ShotSession(kind: .agent, name: "Claude Code", folder: "/Users/example/projects/dead-awake", started: 42),
            ShotSession(kind: .agent, name: "Codex", folder: "/Users/example/projects/infra", started: 66, waiting: 3),
            ShotSession(kind: .build, name: "Build running: swift-frontend", subject: "swift-frontend", started: 12),
        ]

        static let agentsWorking = [
            ShotSession(kind: .agent, name: "Claude Code", folder: "/Users/example/projects/dead-awake", started: 25),
            ShotSession(kind: .agent, name: "Codex", folder: "/Users/example/projects/infra", started: 8),
        ]

        /// More sessions than lanes.
        static let many = examples + [
            ShotSession(kind: .agent, name: "T3 Code", folder: "/Users/example/projects/website", started: 30),
            ShotSession(kind: .namedRun, name: "nightly-export", started: 20),
            ShotSession(kind: .sleepAssertion, name: "Time Machine", started: 5),
        ]

        /// Nothing runs; the last session finished 82 minutes ago, as in popover-empty-dark.png.
        static let lastFinished = [
            ShotSession(kind: .agent, name: "Claude Code", folder: "/Users/example/projects/atlas", started: 154, finished: 82),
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
            UpdateChecker.latestVersionKey: shot.showsUpdate ? "9.9.9" : "",
        ])
        // SafetyPreferences registers its own defaults over these, so the setting goes in the
        // argument domain, which is searched first and kept only in memory.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var shotArguments = arguments
        shotArguments[SafetyPreferences.Key.chargingOnlyEnabled] = shot.chargingOnly
        shotArguments[SafetyPreferences.Key.timerEnabled] = shot.timerOn
        shotArguments[SafetyPreferences.Key.timerSeconds] = 7200
        UserDefaults.standard.setVolatileDomain(shotArguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let inert = Inert(paused: shot.paused)
        let clock = ShotClock()
        let registry = SessionRegistry(now: { clock.time })
        let controller = ModeController(
            displayAssertion: inert,
            helper: inert,
            sessions: inert,
            preferences: SafetyPreferences(defaults: defaults),
            registry: registry,
            notifier: inert,
            activity: inert,
            powerSourceMonitor: inert,
            batteryTemperature: NoBatteryTemperature(),
            lidMonitor: inert
        )
        // Setting changes made below are written to the shots' own suite; it is removed afterwards.
        defer { UserDefaults.standard.removePersistentDomain(forName: snapshotSuite) }
        // The sessions start, wait and finish in time order on the shots' clock.
        var events: [(minutes: Int, apply: () -> Void)] = []
        for (index, session) in shot.sessions.enumerated() {
            let id = "shot-\(index)"
            events.append((session.started, {
                _ = registry.begin(id: id, kind: session.kind, name: session.name, projectFolder: session.folder, subject: session.subject)
            }))
            if let waiting = session.waiting {
                events.append((waiting, { _ = registry.update(id: id, state: .waiting) }))
            }
            if let finished = session.finished {
                events.append((finished, { _ = registry.finish(id: id) }))
            }
        }
        for event in events.sorted(by: { $0.minutes > $1.minutes }) {
            clock.time = Shot.now.addingTimeInterval(-TimeInterval(event.minutes * 60))
            event.apply()
        }
        clock.time = Shot.now
        // The display assertion and the helper are inert, so selecting a position keeps nothing awake.
        Task { try? await controller.select(shot.mode) }
        let deadline = Date(timeIntervalSinceNow: 2)
        let holds = shot.mode == .on || shot.sessions.contains { $0.waiting == nil && $0.finished == nil } && shot.mode == .automatic
        while controller.mode != shot.mode || controller.isHolding != holds, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        guard controller.mode == shot.mode else { throw CocoaError(.fileWriteUnknown) }
        let content = ContentView(
            controller: controller,
            registry: registry,
            preferences: controller.preferences,
            helperSetup: HelperSetup(helper: inert, selectMode: { _ in }),
            updates: UpdateChecker(defaults: defaults, source: ReleaseOnlyUpdateSource(inert)),
            // The other shots do not depend on the setting of this Mac.
            autoLogout: AutoLogoutMonitor(
                source: FixedAutoLogout(delay: shot.showsAutoLogout ? 3600 : nil),
                defaults: defaults
            ),
            lastRun: { nil },
            openRunReport: {},
            openSettings: {},
            // The offscreen window has no screen, so the limit is set here or not at all.
            heightLimit: .fixed(shot.maxHeight),
            sensors: ContentView.Sensors(
                lidClosed: { false },
                power: FixedPower(reading: shot.power),
                temperature: FixedTemperature(value: 36)
            ),
            now: { Shot.now }
        )
        .background(Color(nsColor: .windowBackgroundColor))

        let host = NSHostingView(rootView: content)
        let window = SnapshotWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: ContentView.width, height: 100),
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

    @MainActor
    private static func render(_ shot: ReportShot) throws -> Data {
        let content = RunReportContent(
            current: nil,
            runs: shot.runs,
            now: ReportShot.now,
            showsLog: shot.showsLog
        )
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        let window = SnapshotWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: RunReportWindowController.width, height: shot.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        RunReportWindowController.style(window)
        window.isReleasedWhenClosed = false
        window.appearance = shot.appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        defer { window.close() }
        // The frame view, so the window buttons on the sidebar are in the picture.
        guard let frame = host.superview else { throw CocoaError(.fileWriteUnknown) }
        frame.layoutSubtreeIfNeeded()
        return try png(of: frame, appearance: shot.appearance)
    }

    /// A pane of the Settings window, title bar and toolbar included.
    @MainActor
    private static func render(_ shot: SettingsShot) throws -> Data {
        let defaults = UserDefaults(suiteName: snapshotSuite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: snapshotSuite) }
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var shotArguments = arguments
        shotArguments[WakePreferences.Key.wakeEnabled] = shot.wakeOn
        shotArguments[WakePreferences.Key.wakeMinuteOfDay] = WakePreferences.defaultMinuteOfDay
        shotArguments[SafetyPreferences.Key.watchedAppPaths] = WatchedAppsShot.watched
        shotArguments[AlertPreferences.Key.pushesEnabled] = shot.pushesOn
        if shot.pushesOn {
            shotArguments[AlertPreferences.Key.topic] = "q7m2xk4bnd9vtw3hfz6rcp8yje5sga2l"
            shotArguments[AlertPreferences.Key.commandTopic] = "w4ne8tbk2cr7vmz5hxq3fjd6pya9lgs2"
        }
        UserDefaults.standard.setVolatileDomain(shotArguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let inert = Inert(paused: false)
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
        // The helper is never ready here, so the scheduler makes no call.
        let wake = WakeScheduler(
            preferences: WakePreferences(defaults: defaults),
            helper: inert,
            service: inert,
            mode: controller,
            log: inert,
            clockMonitor: inert
        )
        let models = SettingsModels(
            controller: controller,
            helperSetup: HelperSetup(helper: inert, selectMode: { _ in }),
            launchAtLogin: LaunchAtLogin(
                service: inert,
                store: inert,
                bundleURL: URL(fileURLWithPath: "/Applications/Dead Awake.app")
            ),
            updates: UpdateChecker(defaults: defaults, source: ReleaseOnlyUpdateSource(inert)),
            wake: wake,
            powerStatus: PowerStatus(source: FixedPower(reading: shot.power), monitor: inert),
            commandLineTool: CommandLineToolInstaller(linkDestination: { nil }, runAdminShell: { _ in .cancelled }),
            alerts: AlertCenter(
                preferences: AlertPreferences(defaults: defaults, makeTopic: { AlertTopic.make(bytes: Array(repeating: 0x5A, count: 20)) }),
                local: InertAlerts(),
                publisher: InertAlerts(),
                listener: InertAlerts(),
                tokens: InertAlerts()
            )
        )
        let settings = SettingsWindowController(
            models: models,
            defaults: defaults,
            apps: AgentsPaneState(
                monitor: WatchedAppsMonitor(fixed: WatchedAppsShot.running),
                hooks: AgentHooks(fixed: [.claudeCode: .connected, .codex: .notConnected])
            ),
            // The made-up apps have no icons of their own.
            appIcon: { _ in NSWorkspace.shared.icon(for: .applicationBundle) }
        )
        let appearance = NSAppearance(named: shot.isDark ? .darkAqua : .aqua)!
        let window = settings.offscreenWindow(pane: shot.pane, appearance: appearance)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        defer { window.close() }
        guard let frame = window.contentView?.superview else { throw CocoaError(.fileWriteUnknown) }
        frame.layoutSubtreeIfNeeded()
        return try png(of: frame, appearance: appearance)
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

/// The run report with three made-up runs, the first as in the mock, or with none. A shot with
/// the raw log open is taller, so the whole log is in it.
private struct ReportShot {
    let isDark: Bool
    var isEmpty = false
    var showsLog = false
    /// Thursday's run first, with a pause on battery the Mac slept through.
    var showsNap = false

    static let all = [
        ReportShot(isDark: true),
        ReportShot(isDark: false),
        ReportShot(isDark: true, showsLog: true),
        ReportShot(isDark: false, isEmpty: true),
        ReportShot(isDark: true, showsNap: true),
    ]

    var fileName: String {
        "run-report-\(isEmpty ? "empty-" : "")\(showsLog ? "log-" : "")\(showsNap ? "nap-" : "")\(isDark ? "dark" : "light").png"
    }

    var runs: [RunRecord] {
        if isEmpty { return [] }
        return showsNap ? [Self.thursday, Self.wednesday] : Self.runs
    }

    var height: CGFloat {
        showsLog ? 900 : RunReportWindowController.height
    }

    var appearance: NSAppearance {
        NSAppearance(named: isDark ? .darkAqua : .aqua)!
    }

    static let now = time(day: 17, hour: 9, minute: 40)

    static let runs: [RunRecord] = [lastNight, thursday, wednesday]

    /// Three sessions, a closed lid on battery and sleep once the work was done.
    private static let lastNight: RunRecord = {
        let start = time(day: 16, hour: 22, minute: 2)
        let end = time(day: 16, hour: 23, minute: 46)
        let samples = stride(from: 0, through: 104, by: 8).map { minute -> RunRecord.Sample in
            let at = start.addingTimeInterval(TimeInterval(minute * 60))
            let celsius = 33 + 8 * sin(Double(minute) / 104 * .pi * 0.85)
            return RunRecord.Sample(time: at, batteryPercent: 95 - minute * 31 / 104, celsius: celsius, onBattery: minute >= 13)
        }
        return RunRecord(
            mode: .automatic,
            startedAt: start,
            endedAt: end,
            stop: RunStop(mode: .automatic, reason: .workDone(minutes: 5), time: end),
            lid: [RunRecord.LidChange(time: time(day: 16, hour: 22, minute: 15), closed: true)],
            lanes: [
                RunRecord.Lane(id: "codex", kind: .agent, name: "Codex", project: "infra", segments: [
                    RunRecord.Segment(state: .working, start: time(day: 16, hour: 22, minute: 6), end: time(day: 16, hour: 23, minute: 0)),
                    RunRecord.Segment(state: .waiting, start: time(day: 16, hour: 23, minute: 0), end: time(day: 16, hour: 23, minute: 8)),
                    RunRecord.Segment(state: .working, start: time(day: 16, hour: 23, minute: 8), end: time(day: 16, hour: 23, minute: 29)),
                ]),
                RunRecord.Lane(id: "claude", kind: .agent, name: "Claude Code", project: "dead-awake", segments: [
                    RunRecord.Segment(state: .working, start: time(day: 16, hour: 22, minute: 26), end: time(day: 16, hour: 23, minute: 39)),
                ]),
                RunRecord.Lane(id: "build", kind: .build, name: "Build · swift-frontend", project: nil, segments: [
                    RunRecord.Segment(state: .working, start: time(day: 16, hour: 22, minute: 52), end: time(day: 16, hour: 23, minute: 6)),
                ]),
            ],
            samples: samples,
            peak: RunRecord.Peak(time: time(day: 16, hour: 23, minute: 20), celsius: 41.2),
            events: [
                ActivityEntry(time: start, event: .modeOn(.automatic)),
                ActivityEntry(time: time(day: 16, hour: 23, minute: 41), event: .idleStarted(minutes: 5)),
                ActivityEntry(time: end, event: .modeOff(.automatic, .workDone(minutes: 5))),
            ]
        )
    }()

    private static let thursday = RunRecord(
        mode: .automatic,
        startedAt: time(day: 15, hour: 14, minute: 10),
        endedAt: time(day: 15, hour: 17, minute: 55),
        stop: RunStop(mode: .automatic, reason: .workDone(minutes: 5), time: time(day: 15, hour: 17, minute: 55)),
        lid: [RunRecord.LidChange(time: time(day: 15, hour: 14, minute: 12), closed: true)],
        lanes: [
            RunRecord.Lane(id: "claude", kind: .agent, name: "Claude Code", project: "atlas", segments: [
                RunRecord.Segment(state: .working, start: time(day: 15, hour: 14, minute: 10), end: time(day: 15, hour: 15, minute: 0)),
                RunRecord.Segment(state: .working, start: time(day: 15, hour: 15, minute: 40), end: time(day: 15, hour: 17, minute: 50)),
            ]),
        ],
        samples: [
            RunRecord.Sample(time: time(day: 15, hour: 14, minute: 10), batteryPercent: 88, celsius: 34, onBattery: false),
            RunRecord.Sample(time: time(day: 15, hour: 15, minute: 0), batteryPercent: 86, celsius: 36, onBattery: true),
            RunRecord.Sample(time: time(day: 15, hour: 15, minute: 40), batteryPercent: 86, celsius: 33, onBattery: false),
            RunRecord.Sample(time: time(day: 15, hour: 17, minute: 55), batteryPercent: 100, celsius: 37, onBattery: false),
        ],
        peak: RunRecord.Peak(time: time(day: 15, hour: 17, minute: 55), celsius: 37),
        // The charger came out for 40 minutes: the session paused and the Mac slept.
        events: [
            ActivityEntry(time: time(day: 15, hour: 14, minute: 10), event: .modeOn(.automatic)),
            ActivityEntry(time: time(day: 15, hour: 15, minute: 0), event: .paused),
            ActivityEntry(time: time(day: 15, hour: 15, minute: 0), event: .sleep),
            ActivityEntry(time: time(day: 15, hour: 15, minute: 40), event: .wake),
            ActivityEntry(time: time(day: 15, hour: 15, minute: 40), event: .resumed),
            ActivityEntry(time: time(day: 15, hour: 17, minute: 55), event: .modeOff(.automatic, .workDone(minutes: 5))),
        ]
    )

    private static let wednesday = RunRecord(
        mode: .on,
        startedAt: time(day: 14, hour: 20, minute: 30),
        endedAt: time(day: 14, hour: 23, minute: 5),
        stop: RunStop(mode: .on, reason: .stopped(.battery, batteryPercent: 20), time: time(day: 14, hour: 23, minute: 5)),
        lid: [RunRecord.LidChange(time: time(day: 14, hour: 20, minute: 31), closed: true)]
    )

    /// October 2026 in the time zone of this Mac, so the times read the same everywhere.
    static func time(day: Int, hour: Int, minute: Int) -> Date {
        Calendar.autoupdatingCurrent.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }
}

/// Made-up apps: two watched and open, a background agent that is left out, and one
/// watched app that is not open.
/// A pane of the Settings window, in both appearances, and the lines under settings that do
/// nothing now.
private struct SettingsShot {
    let pane: SettingsPane
    let isDark: Bool
    var wakeOn = false
    var pushesOn = false
    var power = PowerReading(battery: .percent(82), source: .ac)
    var name: String?

    var fileName: String { name ?? "settings-\(pane.rawValue)-\(isDark ? "dark" : "light").png" }

    static let all: [SettingsShot] = SettingsPane.allCases.flatMap { pane in
        [false, true].map { SettingsShot(pane: pane, isDark: $0) }
    } + [
        SettingsShot(
            pane: .general,
            isDark: false,
            wakeOn: true,
            power: PowerReading(battery: .percent(82), source: .battery),
            name: "settings-general-wake-battery-light.png"
        ),
        SettingsShot(
            pane: .protections,
            isDark: false,
            power: PowerReading(battery: .none, source: .ac),
            name: "settings-protections-no-battery-light.png"
        ),
        SettingsShot(pane: .alerts, isDark: false, pushesOn: true, name: "settings-alerts-phone-light.png"),
        SettingsShot(pane: .alerts, isDark: true, pushesOn: true, name: "settings-alerts-phone-dark.png"),
    ]
}

private enum WatchedAppsShot {
    static let watched = ["/Applications/Example Editor.app", "/Applications/Example Shell.app", "/Applications/Example Studio.app"]

    static let running = [
        RunningApp(path: "/Applications/Example Shell.app", name: "Example Shell", bundleIdentifier: "example.shell", isRegular: true),
        RunningApp(path: "/Applications/Example Editor.app", name: "Example Editor", bundleIdentifier: "example.editor", isRegular: true),
        RunningApp(path: "/Applications/Example Notes.app", name: "Example Notes", bundleIdentifier: "example.notes", isRegular: true),
        RunningApp(path: "/Applications/Example Browser.app", name: "Example Browser", bundleIdentifier: "example.browser", isRegular: true),
        RunningApp(path: "/Applications/Example Agent.app", name: "Example Agent", bundleIdentifier: "example.agent", isRegular: false),
    ]

}

private struct FixedAutoLogout: AutoLogoutSource {
    let delay: Int?

    func delaySeconds() -> Int? { delay }
}

private final class ActiveLookingApplication: NSApplication {
    override var isActive: Bool { true }
}

/// The clock the shots' sessions start and change by.
private final class ShotClock {
    var time = Date()
}

private struct FixedTemperature: BatteryTemperatureReading {
    let value: Double?

    func celsius() -> Double? { value }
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

/// Stands in for notifications, ntfy and the Keychain, so drawing the Alerts pane sends nothing.
@MainActor
private final class InertAlerts: LocalNotifying, NtfyPublishing, NtfyCommandListening, TokenStoring {
    var onCommand: ((AlertCommand) -> Void)?
    func requestAuthorization() {}
    func post(title: String, body: String, offersChoices: Bool) {}
    nonisolated func publish(_ push: NtfyPush, to server: URL, token: String?) async throws {}
    func start(server: URL, topic: String, token: String?, onCommand: @escaping (AlertCommand) -> Void) {}
    func stop() {}
    func read() -> String? { nil }
    func write(_ token: String?) {}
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
        WhatsNewRelease(version: "1.2", features: [.settings]),
        WhatsNewRelease(version: "1.1", features: [.commandLine]),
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
                accent: Palette.accent,
                close: close
            )
        case .howToUse:
            HelpContent(
                accent: Palette.accent,
                onAccent: Palette.onAccent,
                version: AppVersion.installedText,
                close: close
            )
        }
    }
}
