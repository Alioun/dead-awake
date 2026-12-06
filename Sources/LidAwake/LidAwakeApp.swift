import AppKit
import LidAwakeCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let helperClient: HelperClient
    let modeController: ModeController
    let helperSetup: HelperSetup
    let launchAtLogin = LaunchAtLogin()
    let updates = UpdateChecker()
    let autoLogout = AutoLogoutMonitor()
    let runRecorder: RunRecorder
    let powerStatus = PowerStatus()
    let whatsNewChoice = WhatsNewChoice()
    let sleepRecorder: SystemSleepRecorder
    let wakeScheduler: WakeScheduler
    let workDetector: WorkDetector
    let alerts: AlertCenter
    private(set) lazy var runReportWindow = RunReportWindowController(recorder: runRecorder)
    private(set) lazy var settingsWindow = SettingsWindowController(models: SettingsModels(
        controller: modeController,
        helperSetup: helperSetup,
        launchAtLogin: launchAtLogin,
        updates: updates,
        wake: wakeScheduler,
        powerStatus: powerStatus,
        commandLineTool: commandLineTool,
        alerts: alerts
    ))
    private(set) lazy var whatsNewWindow = InfoWindowController.whatsNew(choice: whatsNewChoice)
    private(set) lazy var helpWindow = InfoWindowController.help()
    let commandLineTool = CommandLineToolInstaller()
    private var commandLineServer: CommandLineServer?

    override init() {
        helperClient = HelperClient()
        let alerts = AlertCenter(preferences: AlertPreferences(), local: UserNotificationNotifier())
        self.alerts = alerts
        let registry = SessionRegistry()
        let recorder = RunRecorder(registry: registry)
        runRecorder = recorder
        let controller = ModeController(
            helper: helperClient,
            sessions: XPCHelperConnection(),
            preferences: SafetyPreferences(),
            registry: registry,
            notifier: alerts,
            activityLog: recorder,
            idleEvents: XPCHelperConnection()
        )
        let scheduler = WakeScheduler(
            preferences: WakePreferences(),
            helper: helperClient,
            service: XPCHelperConnection(),
            mode: controller,
            log: recorder
        )
        wakeScheduler = scheduler
        sleepRecorder = SystemSleepRecorder(log: recorder, wakeHandler: scheduler)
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
        runRecorder.start()
        sleepRecorder.start()
        alerts.attach(modeController)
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
        let selectMode = modeSelector()
        AppAutomation.register(Automation(
            controller: modeController,
            selectMode: selectMode,
            waitUntilReady: { await restore.value }
        ))
        startCommandLineServer(selectMode: selectMode, after: restore)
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

    /// Moves the switch for the command line tool, the links and Shortcuts, and returns why it did
    /// not move, nil when it did.
    private func modeSelector() -> (MainSwitch) async -> String? {
        let controller = modeController
        let setup = helperSetup
        return { mode in
            await setup.select(mode)
            guard controller.mode != mode else { return nil }
            if let prompt = setup.prompt {
                return "\(prompt.title) \(prompt.text)"
            }
            return controller.message?.text ?? String(localized: "Open Dead Awake to finish the change.")
        }
    }

    /// Answers the dead-awake tool once `restore` has set the switch. A `run --notify` that ends is
    /// announced through the alerts.
    private func startCommandLineServer(selectMode: @escaping (MainSwitch) async -> String?, after restore: Task<Void, Never>) {
        let controller = modeController
        let alerts = self.alerts
        let service = CommandLineService(
            registry: controller.registry,
            snapshot: { controller.statusSnapshot() },
            selectMode: selectMode,
            runFinished: { alerts.runFinished($0) },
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

    /// A `deadawake://` link. An unknown one is ignored, and a mode the switch cannot take opens
    /// the window, which says what stands in the way.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let link = DeadAwakeLink(url: url) else {
                NSLog("Dead Awake: ignored the link %@", url.absoluteString)
                continue
            }
            switch link {
            case .mode(let mode):
                Task {
                    do {
                        try await AppAutomation.shared().setMode(mode)
                    } catch {
                        MenuBarWindow.open()
                    }
                }
            case .openWindow:
                MenuBarWindow.open()
            case .openRunReport:
                runReportWindow.show()
            }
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
        alerts.stop()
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
                updates: appDelegate.updates,
                autoLogout: appDelegate.autoLogout,
                openRunReport: {
                    // The row is in the menu bar window, which is key while it is open.
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.runReportWindow.show()
                },
                openSettings: {
                    if let window = NSApp.keyWindow {
                        MenuBarWindow.close(window)
                    }
                    appDelegate.settingsWindow.show()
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
