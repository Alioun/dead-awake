import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI
import UniformTypeIdentifiers

/// What the Agents pane keeps while the Settings window is open.
@MainActor
final class AgentsPaneState {
    let monitor: WatchedAppsMonitor
    let hooks: AgentHooks
    let keyboard = WatchedAppsKeyboard()
    let turnedOff = WatchedAppsTurnedOffRows()

    init(monitor: WatchedAppsMonitor? = nil, hooks: AgentHooks? = nil) {
        self.monitor = monitor ?? WatchedAppsMonitor()
        self.hooks = hooks ?? AgentHooks(installer: AgentHookInstaller(
            tool: CommandLineToolLink.bundledURL(inBundle: Bundle.main.bundleURL).path
        ))
    }

    /// Takes the keys off the list, as when the pane is left.
    func resetKeys() {
        keyboard.hasKeys = false
        keyboard.cursor.reset()
    }
}

/// The running apps, kept current while the Settings window is open.
@MainActor
final class WatchedAppsMonitor: ObservableObject {
    @Published private(set) var running: [RunningApp] = []

    private var observers: [NSObjectProtocol] = []
    /// Made-up apps shown instead of the running ones, for `--render-window`.
    private let fixed: [RunningApp]?

    init(fixed: [RunningApp]? = nil) {
        self.fixed = fixed
    }

    func start() {
        if let fixed {
            running = fixed
            return
        }
        guard observers.isEmpty else { return }
        refreshApps()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshApps() }
            })
        }
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
    }

    private func refreshApps() {
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard let url = app.bundleURL else { return nil }
            return RunningApp(
                path: url.path,
                name: app.localizedName ?? "",
                bundleIdentifier: app.bundleIdentifier,
                isRegular: app.activationPolicy == .regular
            )
        }
        if apps != running {
            running = apps
        }
    }
}

enum AppDisplayName {
    /// The name Finder shows, without `.app`.
    static func of(_ path: String) -> String {
        let shown = FileManager.default.displayName(atPath: path)
        let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        return name.isEmpty ? WatchedApps.name(ofAppAt: path) : name
    }

    static func icon(_ path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: path)
    }
}

/// The Agents pane: the agents' hooks, and apps that count as work while they are open.
struct AgentsSettingsPane: View {
    @ObservedObject var preferences: SafetyPreferences
    let state: AgentsPaneState
    var icon: (String) -> NSImage = AppDisplayName.icon
    let addOtherApp: () -> Void

    var body: some View {
        AgentsPaneList(
            preferences: preferences,
            icon: icon,
            monitor: state.monitor,
            hooks: state.hooks,
            keyboard: state.keyboard,
            turnedOff: state.turnedOff,
            addOtherApp: addOtherApp
        )
    }
}

private struct AgentsPaneList: View {
    @ObservedObject var preferences: SafetyPreferences
    let icon: (String) -> NSImage
    @ObservedObject var monitor: WatchedAppsMonitor
    let hooks: AgentHooks
    let keyboard: WatchedAppsKeyboard
    @ObservedObject var turnedOff: WatchedAppsTurnedOffRows
    let addOtherApp: () -> Void

    var body: some View {
        let list = WatchedAppList.make(
            running: monitor.running,
            watched: preferences.watchedAppPaths,
            turnedOff: turnedOff.rows.paths,
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            ownPath: Bundle.main.bundleURL.path,
            name: AppDisplayName.of
        )
        WatchedAppsContent(
            hooks: hooks,
            list: list,
            canAdd: WatchedAppSelection.canAdd(to: preferences.watchedAppPaths),
            icon: icon,
            keyboard: keyboard,
            setWatched: { path, isOn in
                preferences.watchedAppPaths = turnedOff.rows.setting(path, isOn: isOn, in: preferences.watchedAppPaths, list: list)
            },
            toggle: { path in
                preferences.watchedAppPaths = turnedOff.rows.toggling(path, in: preferences.watchedAppPaths, list: list)
            },
            addOtherApp: addOtherApp
        )
    }
}

/// Kept while the Settings window is open, like the keyboard.
@MainActor
final class WatchedAppsTurnedOffRows: ObservableObject {
    @Published var rows = WatchedAppsTurnedOff()
}

/// The row the keys are on, and whether the list has the keys. Kept while the Settings window is open.
@MainActor
final class WatchedAppsKeyboard: ObservableObject {
    @Published var cursor: WatchedAppCursor
    @Published var hasKeys: Bool

    init(cursor: WatchedAppCursor = WatchedAppCursor(), hasKeys: Bool = false) {
        self.cursor = cursor
        self.hasKeys = hasKeys
    }

    /// The row drawn as chosen.
    var highlighted: String? {
        hasKeys ? cursor.selected : nil
    }
}

struct WatchedAppsContent: View {
    let hooks: AgentHooks
    let list: WatchedAppList
    let canAdd: Bool
    let icon: (String) -> NSImage
    @ObservedObject var keyboard: WatchedAppsKeyboard
    let setWatched: (String, Bool) -> Void
    /// Space on the chosen row.
    let toggle: (String) -> Void
    let addOtherApp: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                Form {
                    AgentHooksSection(hooks: hooks)
                    Section {
                        ForEach(list.open) { entry in
                            row(entry, state: openState(entry))
                        }
                    } header: {
                        Text("Open now")
                    }
                    if !list.notOpen.isEmpty {
                        Section {
                            ForEach(list.notOpen) { entry in
                                row(entry, state: .notOpen)
                            }
                        } header: {
                            Text("Watched, not open")
                        }
                    }
                }
                .formStyle(.grouped)
                .background(WatchedAppsListKeys(
                    enter: {
                        keyboard.hasKeys = true
                        keyboard.cursor.enter()
                    },
                    leave: { keyboard.hasKeys = false },
                    move: { keyboard.cursor.move(by: $0) },
                    toggle: {
                        if let path = keyboard.highlighted {
                            toggle(path)
                        }
                    }
                )
                .accessibilityHidden(true))
                .onChange(of: keyboard.highlighted) { path in
                    if let path {
                        proxy.scrollTo(path)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("A chosen app counts as work while it is open.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Add Other App…", action: addOtherApp)
                    .disabled(!canAdd)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { keyboard.cursor.update(rows: list.rowPaths) }
        .onChange(of: list.rowPaths) { keyboard.cursor.update(rows: $0) }
    }

    private enum State {
        case working
        /// Open, but not chosen.
        case notChosen
        case notOpen
    }

    private func openState(_ entry: WatchedAppEntry) -> State {
        entry.isWatched ? .working : .notChosen
    }

    private func row(_ entry: WatchedAppEntry, state: State) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: icon(entry.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.tail)
                stateLine(state)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            Toggle(
                entry.name,
                isOn: Binding(get: { entry.isWatched }, set: { setWatched(entry.path, $0) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!entry.isWatched && !canAdd)
            // The list takes the keys for all its rows, so Tab does not stop at each switch.
            .focusable(false)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .opacity(state == .notOpen ? 0.6 : 1)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Palette.accent.opacity(0.18))
                .padding(.horizontal, -8)
                .opacity(keyboard.highlighted == entry.path ? 1 : 0)
        )
    }

    @ViewBuilder
    private func stateLine(_ state: State) -> some View {
        switch state {
        case .working:
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: 6, height: 6)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + 3 }
                    .accessibilityHidden(true)
                stateText("Counts as work now")
            }
        case .notOpen:
            stateText("Not open")
        case .notChosen:
            EmptyView()
        }
    }

    private func stateText(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Gives the list one place in the key view loop, before the bottom buttons, as in the activity log
/// window: the arrow keys move between the rows and Space flips the chosen one.
private struct WatchedAppsListKeys: NSViewRepresentable {
    let enter: () -> Void
    let leave: () -> Void
    let move: (Int) -> Void
    let toggle: () -> Void

    func makeNSView(context: Context) -> WatchedAppsListKeyView {
        let view = WatchedAppsListKeyView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: WatchedAppsListKeyView, context: Context) {
        nsView.enter = enter
        nsView.leave = leave
        nsView.move = move
        nsView.toggle = toggle
    }
}

final class WatchedAppsListKeyView: NSView {
    var enter: () -> Void = {}
    var leave: () -> Void = {}
    var move: (Int) -> Void = { _ in }
    var toggle: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        enter()
        return true
    }

    override func resignFirstResponder() -> Bool {
        leave()
        return true
    }

    override func keyDown(with event: NSEvent) {
        // Return and Enter go on to the window.
        if event.keyCode == 36 || event.keyCode == 76 {
            super.keyDown(with: event)
            return
        }
        interpretKeyEvents([event])
    }

    // Letters do nothing here.
    override func insertText(_ insertString: Any) {
        let text = (insertString as? String) ?? (insertString as? NSAttributedString)?.string
        if text == " " {
            toggle()
        }
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(moveUp(_:)):
            move(-1)
        case #selector(moveDown(_:)):
            move(1)
        // Read as key bindings, Tab would no longer reach the window's key view loop.
        case #selector(insertTab(_:)):
            window?.selectKeyView(following: self)
        case #selector(insertBacktab(_:)):
            window?.selectKeyView(preceding: self)
        default:
            super.doCommand(by: selector)
        }
    }
}
