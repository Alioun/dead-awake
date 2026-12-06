import AppKit
import LidAwakeCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let helperClient: HelperClient
    let modeController: ModeController
    let helperSetup: HelperSetup
    let launchAtLogin = LaunchAtLogin()
    let accent = AccentPreference(systemColorsChanged: NSColor.systemColorsDidChangeNotification)
    let windowStyle = WindowAppearancePreference()
    let settingsDisclosure = SettingsDisclosurePreference()
    let updates = UpdateChecker()
    let autoLogout = AutoLogoutMonitor()
    let activityLog = ActivityLog()
    let powerStatus = PowerStatus()
    let whatsNewChoice = WhatsNewChoice()
    let sleepRecorder: SystemSleepRecorder
    let wakeScheduler: WakeScheduler
    let workDetector: WorkDetector
    private(set) lazy var activityLogWindow = ActivityLogWindowController(log: activityLog, accent: accent)
    private(set) lazy var watchedAppsWindow = WatchedAppsWindowController(
        preferences: modeController.preferences,
        accent: accent
    )
    private(set) lazy var whatsNewWindow = InfoWindowController.whatsNew(accent: accent, choice: whatsNewChoice)
    private(set) lazy var helpWindow = InfoWindowController.help(accent: accent)
    let commandLineTool = CommandLineToolInstaller()
    private var commandLineServer: CommandLineServer?

    override init() {
        helperClient = HelperClient()
        let controller = ModeController(
            helper: helperClient,
            sessions: XPCHelperConnection(),
            preferences: SafetyPreferences(),
            notifier: UserNotificationNotifier(),
            activityLog: activityLog,
            idleEvents: XPCHelperConnection()
        )
        let scheduler = WakeScheduler(
            preferences: WakePreferences(),
            helper: helperClient,
            service: XPCHelperConnection(),
            mode: controller,
            log: activityLog
        )
        wakeScheduler = scheduler
        sleepRecorder = SystemSleepRecorder(log: activityLog, wakeHandler: scheduler)
        modeController = controller
        let preferences = controller.preferences
        workDetector = WorkDetector(
            registry: controller.registry,
            watchedAppPaths: { preferences.watchedAppPaths }
        )
        helperSetup = HelperSetup(
            helper: helperClient,
            dismissModeMessage: { controller.dismissMessage() },
            selectMode: { try await controller.select($0) },
            syncWake: { await scheduler.sync() }
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchAtLogin.enableOnFirstLaunch()
        sleepRecorder.start()
        wakeScheduler.start()
        workDetector.start()
        updates.start()
        openWhatsNewOnFirstLaunch()
        let restore = Task {
            await helperClient.updateIfOutdated()
            await modeController.clearLeftover()
            // A fresh install starts in Automatic; On is never restored.
            await helperSetup.select(modeController.preferences.mainSwitch.atLaunch)
        }
        startCommandLineServer(after: restore)
        Task {
            await restore.value
            await wakeScheduler.appDidLaunch()
        }
    }

    /// On the first launch of a build with new news, with every version missed since the window
    /// last opened; a moment after launch, so the menu bar icon is in place first.
    private func openWhatsNewOnFirstLaunch() {
        let launch = WhatsNewLaunch()
        guard launch.opensByItself(version: WhatsNewRelease.current) else { return }
        let lastShown = launch.lastShownVersion
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            launch.markShown(version: WhatsNewRelease.current)
            self?.whatsNewChoice.sinceLastShown(lastShown)
            self?.whatsNewWindow.show()
        }
    }

    /// Answers the dead-awake tool once `restore` has set the switch. Alerts for `run --notify`
    /// arrive with ticket 07 through `runFinished`.
    private func startCommandLineServer(after restore: Task<Void, Never>) {
        let controller = modeController
        let setup = helperSetup
        let service = CommandLineService(
            registry: controller.registry,
            snapshot: { controller.statusSnapshot() },
            selectMode: { mode in
                await setup.select(mode)
                guard controller.mode != mode else { return nil }
                if let prompt = setup.prompt {
                    return "\(prompt.title) \(prompt.text)"
                }
                return controller.message?.text ?? String(localized: "Open Dead Awake to finish the change.")
            },
            waitUntilReady: { await restore.value }
        )
        let server = CommandLineServer(
            handle: { request, connection in await service.handle(request, connection: connection) },
            closed: { connection in service.connectionClosed(connection) }
        )
        do {
            try server.start()
            commandLineServer = server
        } catch {
            NSLog("Dead Awake: the socket for the command line tool did not start: %@", String(describing: error))
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard modeController.isHolding else { return .terminateNow }
        Task {
            await modeController.endForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        commandLineServer?.stop()
        wakeScheduler.appWillTerminate()
    }
}

struct LidAwakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            ContentView(
                controller: appDelegate.modeController,
                preferences: appDelegate.modeController.preferences,
                helperSetup: appDelegate.helperSetup,
                launchAtLogin: appDelegate.launchAtLogin,
                accent: appDelegate.accent,
                windowStyle: appDelegate.windowStyle,
                disclosure: appDelegate.settingsDisclosure,
                updates: appDelegate.updates,
                autoLogout: appDelegate.autoLogout,
                wake: appDelegate.wakeScheduler,
                wakePreferences: appDelegate.wakeScheduler.preferences,
                powerStatus: appDelegate.powerStatus,
                commandLineTool: appDelegate.commandLineTool,
                openActivityLog: {
                    // The row is in the menu bar window, which is key while it is open.
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.activityLogWindow.show()
                },
                openWatchedApps: {
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.watchedAppsWindow.show()
                },
                openWhatsNew: {
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.whatsNewChoice.recent()
                    appDelegate.whatsNewWindow.show()
                },
                openHowToUse: {
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.helpWindow.show()
                }
            )
        } label: {
            MenuBarIcon(controller: appDelegate.modeController)
        }
        .menuBarExtraStyle(.window)
    }
}
