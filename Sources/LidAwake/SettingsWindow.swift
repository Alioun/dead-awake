import AppKit
import LidAwakeCore
import SwiftUI

/// What the Settings panes read and change.
@MainActor
struct SettingsModels {
    let controller: ModeController
    let helperSetup: HelperSetup
    let launchAtLogin: LaunchAtLogin
    let updates: UpdateChecker
    let wake: WakeScheduler
    let powerStatus: PowerStatus
    let commandLineTool: CommandLineToolInstaller
    let alerts: AlertCenter
    /// Open the What's new and How to use Dead Awake windows, from the General pane.
    var openWhatsNew: () -> Void = {}
    var openHowToUse: () -> Void = {}

    var preferences: SafetyPreferences { controller.preferences }
    var wakePreferences: WakePreferences { wake.preferences }
}

/// Owns the one Settings window: a standard macOS Settings window with a pane per toolbar item.
/// It is made on first use and kept, and it opens on the pane it showed last.
@MainActor
final class SettingsWindowController {
    nonisolated static let width: CGFloat = 540

    private let models: SettingsModels
    private let defaults: UserDefaults
    private let apps: AgentsPaneState
    private let appIcon: (String) -> NSImage
    private var window: NSWindow?
    private var tabs: SettingsTabViewController?
    private var activation: NSObjectProtocol?
    private var closing: NSObjectProtocol?
    private var becomingKey: NSObjectProtocol?

    init(
        models: SettingsModels,
        defaults: UserDefaults = .standard,
        apps: AgentsPaneState? = nil,
        appIcon: @escaping (String) -> NSImage = AppDisplayName.icon
    ) {
        self.models = models
        self.defaults = defaults
        self.apps = apps ?? AgentsPaneState()
        self.appIcon = appIcon
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        apps.monitor.start()
        refresh()
        // The app has no Dock icon, and the row is often pressed while the app is not active.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            window.orderFrontRegardless()
            makeKeyOnActivation(window)
        }
        // With keyboard navigation on, the window would put a control in focus, and Space would
        // change it right away. Tab moves into the pane.
        window.makeFirstResponder(nil)
    }

    /// Reads again what can change outside the app: Launch at login approved in System Settings,
    /// the power source, the command line tool installed or removed in Terminal, an agent's hooks
    /// changed in its settings file.
    private func refresh() {
        models.launchAtLogin.refresh()
        models.powerStatus.refresh()
        models.commandLineTool.refresh()
        apps.hooks.refresh()
    }

    /// The window offscreen on `pane`, for `--render-window`.
    func offscreenWindow(pane: SettingsPane, appearance: NSAppearance) -> NSWindow {
        let window = self.window ?? makeWindow()
        self.window = window
        window.appearance = appearance
        apps.monitor.start()
        apps.hooks.refresh()
        tabs?.select(pane)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(nil)
        return window
    }

    private func makeKeyOnActivation(_ window: NSWindow) {
        stopWaitingForActivation()
        activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                self?.stopWaitingForActivation()
                guard let window, window.isVisible else { return }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func stopWaitingForActivation() {
        if let activation {
            NotificationCenter.default.removeObserver(activation)
        }
        activation = nil
    }

    private func makeWindow() -> NSWindow {
        let tabs = SettingsTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        // The window's title follows the pane.
        tabs.canPropagateSelectedChildViewControllerTitle = true
        for pane in SettingsPane.allCases {
            let host = NSHostingController(rootView: paneView(pane))
            // The window takes each pane's size from `SettingsPane.height`, not from SwiftUI.
            host.sizingOptions = []
            host.preferredContentSize = NSSize(width: Self.width, height: pane.height)
            host.title = pane.title
            let item = NSTabViewItem(viewController: host)
            item.identifier = pane.rawValue
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        let defaults = self.defaults
        let apps = self.apps
        tabs.selected = { pane in
            pane.store(in: defaults)
            if pane != .agents {
                apps.resetKeys()
            }
        }
        self.tabs = tabs

        let window = SettingsNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: SettingsPane.general.height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.contentViewController = tabs
        let pane = SettingsPane.stored(in: defaults)
        tabs.select(pane)
        // Selecting the pane that is already selected changes nothing, so it is shown here.
        tabs.show(pane)
        window.center()
        // The window stays open while someone approves Launch at login in System Settings.
        becomingKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // The running apps are read only while the window is open.
        closing = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                // Ends editing, so a field that saves when it loses focus saves what was typed.
                (notification.object as? NSWindow)?.makeFirstResponder(nil)
                self?.apps.monitor.stop()
                self?.apps.resetKeys()
                self?.apps.turnedOff.rows.reset()
            }
        }
        return window
    }

    private func paneView(_ pane: SettingsPane) -> AnyView {
        let view: AnyView
        switch pane {
        case .general:
            view = AnyView(GeneralSettingsPane(
                preferences: models.preferences,
                wakePreferences: models.wakePreferences,
                wake: models.wake,
                launchAtLogin: models.launchAtLogin,
                updates: models.updates,
                powerStatus: models.powerStatus,
                commandLineTool: models.commandLineTool,
                helperSetup: models.helperSetup,
                openWhatsNew: models.openWhatsNew,
                openHowToUse: models.openHowToUse
            ))
        case .protections:
            view = AnyView(ProtectionsSettingsPane(
                controller: models.controller,
                preferences: models.preferences,
                powerStatus: models.powerStatus
            ))
        case .agents:
            view = AnyView(AgentsSettingsPane(
                preferences: models.preferences,
                state: apps,
                icon: appIcon,
                addOtherApp: { [weak self] in self?.addOtherApp() }
            ))
        case .alerts:
            view = AnyView(AlertsSettingsPane(preferences: models.alerts.preferences, alerts: models.alerts))
        }
        return AnyView(view.frame(width: Self.width, height: pane.height).tint(Palette.accent))
    }

    private func addOtherApp() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        let preferences = models.preferences
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, url.pathExtension == "app" else { return }
                preferences.watchedAppPaths = WatchedAppSelection.setting(url.path, isOn: true, in: preferences.watchedAppPaths)
            }
        }
    }
}

extension SettingsPane {
    /// The height of the pane's content: its rows in English with room for one notice line. A
    /// longer translation or several notices scroll inside the form.
    var height: CGFloat {
        switch self {
        case .general: return 330
        case .protections: return 374
        case .agents: return 600
        case .alerts: return 520
        }
    }
}

/// Selects a pane by its `SettingsPane` and reports each selection.
private final class SettingsTabViewController: NSTabViewController {
    var selected: (SettingsPane) -> Void = { _ in }

    func select(_ pane: SettingsPane) {
        guard let index = tabViewItems.firstIndex(where: { ($0.identifier as? String) == pane.rawValue }) else { return }
        selectedTabViewItemIndex = index
    }

    /// Fits the window to `pane` and names it after the pane, as Settings windows do.
    func show(_ pane: SettingsPane) {
        fitWindow(to: pane)
        view.window?.title = pane.title
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let id = tabViewItem?.identifier as? String, let pane = SettingsPane(rawValue: id) else { return }
        show(pane)
        selected(pane)
    }

    /// Keeps the window's top edge in place, as Settings windows do when the pane changes.
    private func fitWindow(to pane: SettingsPane) {
        guard let window = view.window else { return }
        let content = NSSize(width: SettingsWindowController.width, height: pane.height)
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        var origin = window.frame.origin
        origin.y += window.frame.height - frame.height
        window.setFrame(NSRect(origin: origin, size: frame.size), display: true, animate: window.isVisible)
    }
}

/// An app without a main menu gets no Close item, so the window answers ⌘W and Esc itself.
private final class SettingsNSWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }
}
