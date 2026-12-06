import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI

struct ContentView: View {
    @ObservedObject var controller: ModeController
    @ObservedObject var preferences: SafetyPreferences
    @ObservedObject var helperSetup: HelperSetup
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var autoLogout: AutoLogoutMonitor
    let openActivityLog: () -> Void
    let openSettings: () -> Void
    let openWhatsNew: () -> Void
    let openHowToUse: () -> Void
    var heightLimit: HeightLimit = .screen
    /// Switches modes without animation, as with Reduce motion on.
    var reducesMotion = false
    /// Told the height of each mode card each time it changes, for `--measure-mode-switch`.
    var reportCardHeight: ((MainSwitch, CGFloat) -> Void)?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var screenLimit: CGFloat?
    @State private var fixedHeight: CGFloat = 0
    @State private var scrollingContentHeight: CGFloat = 0
    @FocusState private var focusedCard: MainSwitch?
    /// The card focus as it was before a mode switch: the cards are disabled while one runs,
    /// which takes the focus off them.
    @State private var cardFocus: MainSwitch?
    /// The selected mode the card focus last followed.
    @State private var followedMode: MainSwitch = .off
    @State private var isWindowKey = false

    private let power = IOKitPowerSource()
    private let isSystem26OrLater = WindowLook.isSystem26OrLater

    /// How tall the window may get.
    enum HeightLimit {
        /// The visible area of the screen the window is on, measured from the window's real frame.
        case screen
        /// A set height, or none.
        case fixed(CGFloat?)
    }

    var body: some View {
        WindowColumn(maxHeight: maxHeight, isScrolling: scrollHeight != nil, contentHeight: scrollingContentHeight) {
            VStack(alignment: .leading, spacing: 12) {
                header
                modeCards
            }
            .padding(.top, 14)
            .padding(.bottom, 12)
            .padding(.horizontal, 14)
            .background(HeightReader(height: $fixedHeight, waitsForRest: true))
            if scrollHeight != nil {
                // No background of its own, so Glass and Solid look the same as without scrolling.
                ScrollView(.vertical) {
                    scrollingContent
                }
            } else {
                scrollingContent
            }
        }
        .frame(width: 320, alignment: .leading)
        .clipped()
        .background(WindowGeometryReader(limit: $screenLimit, isScrolling: scrollHeight != nil))
        .background(WindowKeyReader(isKey: $isWindowKey))
        .tint(Palette.accent)
        // The cards fold and unfold together, and the window follows them.
        .animation(reduceMotion || reducesMotion ? nil : .easeInOut(duration: 0.2), value: controller.shownMode)
        .onAppear {
            autoLogout.refresh()
            followedMode = controller.mode
        }
        // Only this window: the activity log window becoming key leaves the cards alone.
        .onChange(of: isWindowKey) { isKey in
            guard isKey else { return }
            autoLogout.refresh()
            // After AppKit has given focus to the first card as the window opens.
            DispatchQueue.main.async {
                followedMode = controller.mode
                cardFocus = OpeningFocus.card(selected: controller.mode)
                focusedCard = cardFocus
            }
        }
        .onChange(of: controller.mode) { _ in
            autoLogout.refresh()
            followSelection()
        }
        .onChange(of: controller.isBusy) { _ in followSelection() }
        .onChange(of: focusedCard) { focus in
            if !controller.isBusy {
                cardFocus = focus
            }
        }
    }

    /// Once a switch is over, gives a focused card's focus to the selected card, or back to the
    /// card it was taken from. When the selection changed, the focus is taken off first and given
    /// on the next turn, after the cards have their new sizes: the system focus ring keeps the
    /// bounds the card had when it got the focus.
    private func followSelection() {
        guard !controller.isBusy else { return }
        let previous = followedMode
        followedMode = controller.mode
        guard let target = OpeningFocus.card(focused: cardFocus, previous: previous, selected: controller.mode) else {
            return
        }
        let selectionChanged = previous != controller.mode
        guard selectionChanged || focusedCard != target else { return }
        cardFocus = target
        if selectionChanged {
            focusedCard = nil
        }
        DispatchQueue.main.async {
            focusedCard = target
        }
    }

    /// Everything below the mode cards; it scrolls when the window would not fit on the screen.
    private var scrollingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SessionList(registry: controller.registry)
            if !messages.isEmpty {
                messageBlock
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(WindowBlock.list, id: \.self) { block in
                    view(for: block)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .background(HeightReader(height: $scrollingContentHeight))
    }

    private var maxHeight: CGFloat? {
        switch heightLimit {
        case .screen: return screenLimit
        case .fixed(let height): return height
        }
    }

    /// Whether the part under the cards scrolls. It is decided from the cards' height once they
    /// stop changing; `WindowColumn` gives the scrolling part its height in every frame.
    private var scrollHeight: CGFloat? {
        WindowHeightLimit.scrollHeight(
            fixedHeight: fixedHeight,
            contentHeight: scrollingContentHeight,
            maxHeight: maxHeight
        )
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "Dead Awake")
                .font(.system(size: 13, weight: .semibold))
                .fixedSize()
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                if let status = statusLine {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var statusLine: String? {
        StatusLine.text(
            mode: controller.shownMode,
            isHolding: controller.isHolding,
            isPaused: controller.isPaused,
            sleepsIn: controller.sleepsIn(),
            timerRemaining: controller.timerRemaining(),
            battery: controller.isHolding ? power.read().battery : .none
        )
    }

    private var modeCards: some View {
        VStack(spacing: 8) {
            ForEach(MainSwitch.allCases, id: \.self) { mode in
                ModeCard(
                    mode: mode,
                    isSelected: controller.shownMode == mode,
                    showsFocusRing: CardFocusRing.isShown(card: mode, focused: focusedCard, selected: controller.shownMode),
                    accent: Palette.accent,
                    onAccent: Palette.onAccent,
                    look: look
                ) {
                    Task { await helperSetup.select(mode) }
                }
                .focused($focusedCard, equals: mode)
                .background {
                    if let reportCardHeight {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { reportCardHeight(mode, proxy.size.height) }
                                .onChange(of: proxy.size.height) { reportCardHeight(mode, $0) }
                        }
                    }
                }
            }
        }
        .disabled(controller.isBusy)
    }

    private var messages: [WindowMessage] {
        WindowMessage.list(
            helper: helperSetup.prompt,
            helperForWake: helperSetup.isPromptForWake,
            mode: controller.message,
            isPausedOnBattery: controller.isHolding && controller.isPaused,
            timerIsOn: preferences.timerEnabled,
            autoLogout: autoLogout.notice(
                mode: controller.shownMode,
                timerSeconds: preferences.timerEnabled ? preferences.timerSeconds : nil
            ),
            update: updates.notice
        )
    }

    private var messageBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(messages) { message in
                MessageBanner(
                    message: message,
                    look: look,
                    isActionDisabled: message.source == .helper && helperSetup.isWorking,
                    dismiss: message.isDismissible ? { autoLogout.dismiss() } : nil
                ) {
                    switch message.source {
                    case .update:
                        NSWorkspace.shared.open(UpdateLinks.downloadPage)
                    case .autoLogout:
                        openAutoLogoutSettings()
                    case .helper, .mode:
                        Task { await helperSetup.performPromptAction() }
                    }
                }
            }
        }
    }

    /// Tries the Advanced anchor first; if System Settings refuses it, opens the section.
    private func openAutoLogoutSettings() {
        NSWorkspace.shared.open(AutoLogoutLinks.advancedSettings, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                NSWorkspace.shared.open(AutoLogoutLinks.privacySettings)
            }
        }
    }

    @ViewBuilder
    private func view(for block: WindowBlock) -> some View {
        switch block {
        case .activityLog: WindowOpenRow(symbol: "list.bullet.rectangle", title: "Activity log", action: openActivityLog)
        case .settings:
            WindowOpenRow(symbol: "gearshape", title: "Settings…", shortcut: "⌘,", action: openSettings)
                .keyboardShortcut(",", modifiers: .command)
        case .closingDivider: Divider().padding(.vertical, 4)
        case .whatsNew: WindowOpenRow(symbol: "star", title: "What's new", action: openWhatsNew)
        case .howToUse: WindowOpenRow(symbol: "info.circle", title: "How to use Dead Awake", action: openHowToUse)
        case .quit: quitRow
        }
    }

    private var look: WindowLook {
        WindowLook(isSystem26OrLater: isSystem26OrLater, reduceTransparency: reduceTransparency)
    }

    private var quitRow: some View {
        Button {
            NSApplication.shared.terminate(nil)
        } label: {
            HStack {
                Text("Quit Dead Awake")
                    .font(.system(size: 13))
                Spacer()
                Text(verbatim: "⌘Q")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("q", modifiers: .command)
        .accessibilityLabel(Text("Quit Dead Awake"))
    }
}

private extension MainSwitch {
    var title: LocalizedStringKey {
        switch self {
        case .off: return "Off"
        case .automatic: return "Automatic"
        case .on: return "On"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .off: return "The Mac sleeps as usual."
        case .automatic: return "Stays awake with the lid closed while work runs, then sleeps."
        case .on: return "Stays awake with the lid closed until you turn it off."
        }
    }
}

/// The running sessions, plain until the popover is redrawn around them; nothing when none runs.
private struct SessionList: View {
    @ObservedObject var registry: SessionRegistry

    var body: some View {
        let sessions = registry.running
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader(title: "Running")
                ForEach(sessions) { session in
                    Text(SessionLine.text(for: session))
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
}

private struct ModeCard: View {
    let mode: MainSwitch
    let isSelected: Bool
    let showsFocusRing: Bool
    let accent: Color
    let onAccent: Color
    let look: WindowLook
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 12) {
                ModeIconView(mode: mode)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(isSelected ? accent : Color.primary)
                // As tall as the icon at least.
                TitleWithDetail(isShown: isSelected, minHeight: 22) {
                    Text(mode.title)
                        .font(.system(size: 13, weight: .semibold))
                } detail: {
                    // Only the chosen mode is described, to keep the window short; the others
                    // tell it on hover.
                    Text(mode.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .keepingWidthOfCheckmark(isShown: isSelected)
                        .padding(.top, 2)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(onAccent)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(accent))
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            // The border is drawn inside the card, so 13 matches the mockup's 12 padding plus a 1 border.
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Palette.cardBackground(look)))
            .overlay(shape.strokeBorder(isSelected ? accent : Palette.cardBorder(look), lineWidth: isSelected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .cardFocusRing(showsFocusRing, color: accent)
        .withoutSystemFocusRing()
        .opacity(isEnabled ? 1 : 0.6)
        .help(Text(mode.summary))
        .accessibilityLabel(Text(mode.title))
        .accessibilityHint(Text(mode.summary))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension MessageKind {
    var symbol: String {
        switch self {
        case .actionNeeded: return "exclamationmark.triangle.fill"
        case .error: return "exclamationmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .actionNeeded: return .orange
        case .error: return .red
        case .info: return .secondary
        }
    }

    func background(_ look: WindowLook) -> Color {
        switch self {
        case .actionNeeded: return Color.orange.opacity(0.14)
        case .error: return Color.red.opacity(0.12)
        case .info: return Palette.cardBackground(look)
        }
    }

    func border(_ look: WindowLook) -> Color {
        switch self {
        case .actionNeeded: return Color.orange.opacity(0.45)
        case .error: return Color.red.opacity(0.45)
        case .info: return Palette.cardBorder(look)
        }
    }
}

private struct MessageBanner: View {
    let message: WindowMessage
    let look: WindowLook
    let isActionDisabled: Bool
    var dismiss: (() -> Void)?
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: message.kind.symbol)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
                .foregroundStyle(message.kind.iconColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(message.text)
                        .font(.system(size: 12))
                    if let hint = message.hint {
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                }
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if let actionTitle = message.actionTitle {
                    Button(action: action) {
                        Text(actionTitle)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(message.source == .helper ? .defaultAction : nil)
                    .disabled(isActionDisabled)
                }
            }
            Spacer(minLength: 0)
        }
        // The border is drawn inside the banner, so 13 matches the mockup's 12 padding plus a 1 border.
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(message.kind.background(look)))
        .overlay(shape.strokeBorder(message.kind.border(look), lineWidth: 1))
        // The stack's spacing before the spacer keeps 10 points right of the text free, so the
        // button, 3 points in from the corner, never covers the title.
        .overlay(alignment: .topTrailing) {
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(3)
                .help(Text("Dismiss"))
                .accessibilityLabel(Text("Dismiss"))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A row at the bottom of the window that opens a window of its own.
private struct WindowOpenRow: View {
    let symbol: String
    let title: LocalizedStringKey
    /// The key equivalent shown on the right instead of the arrow.
    var shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                if let shortcut {
                    Text(verbatim: shortcut)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

private struct SectionHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.6)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The header and the mode cards on top, the rest under them, cut to the height that keeps the
/// whole within `maxHeight`. It is laid out anew in every frame of the cards' animation, so the
/// part under the cards gives way to them frame by frame and the window never grows past the
/// limit, even before the part under the cards becomes a scroll view.
private struct WindowColumn: Layout {
    let maxHeight: CGFloat?
    /// Whether the part under the cards is a scroll view; its content is `contentHeight` tall.
    let isScrolling: Bool
    let contentHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (fixed, lower) = heights(width: proposal.width, subviews: subviews)
        return CGSize(width: proposal.width ?? 320, height: fixed + lower)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let (fixed, lower) = heights(width: bounds.width, subviews: subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + fixed),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: isScrolling ? lower : nil)
        )
    }

    private func heights(width: CGFloat?, subviews: Subviews) -> (fixed: CGFloat, lower: CGFloat) {
        guard subviews.count == 2 else { return (0, 0) }
        let fixed = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let natural = isScrolling
            ? contentHeight
            : subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let lower = WindowHeightLimit.scrollHeight(fixedHeight: fixed, contentHeight: natural, maxHeight: maxHeight) ?? natural
        return (fixed, lower)
    }
}

/// Reports the height of the view it is the background of.
private struct HeightReader: View {
    @Binding var height: CGFloat
    /// While the height keeps changing, as when the mode cards fold and unfold, it is reported
    /// once it stops: each report redraws the whole window, which would slow the animation down.
    var waitsForRest = false

    @State private var rest = RestTimer()

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { update(proxy.size.height) }
                .onChange(of: proxy.size.height) { value in
                    if waitsForRest {
                        rest.restart { update(value) }
                    } else {
                        update(value)
                    }
                }
        }
    }

    private func update(_ value: CGFloat) {
        if value != height {
            height = value
        }
    }
}

private final class RestTimer {
    private var pending: DispatchWorkItem?

    func restart(_ action: @escaping () -> Void) {
        pending?.cancel()
        let item = DispatchWorkItem(block: action)
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }
}

/// Reports whether the window the view is in is the key window.
private struct WindowKeyReader: NSViewRepresentable {
    @Binding var isKey: Bool

    func makeNSView(context: Context) -> WindowKeyView {
        let view = WindowKeyView()
        view.onChange = { value in
            if value != isKey {
                isKey = value
            }
        }
        return view
    }

    func updateNSView(_ nsView: WindowKeyView, context: Context) {}
}

private final class WindowKeyView: NSView {
    var onChange: ((Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else {
            report(false)
            return
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                self?.report(window?.isKeyWindow ?? false)
            })
        }
        report(window.isKeyWindow)
    }

    private func report(_ isKey: Bool) {
        // Not during a view update: the value goes into SwiftUI state.
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(isKey)
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}

/// Watches the window's real frame and screen and reports how tall the content may be.
private struct WindowGeometryReader: NSViewRepresentable {
    @Binding var limit: CGFloat?
    let isScrolling: Bool

    func makeNSView(context: Context) -> WindowGeometryView {
        let view = WindowGeometryView()
        view.onChange = { value in
            if value != limit {
                limit = value
            }
        }
        return view
    }

    func updateNSView(_ nsView: WindowGeometryView, context: Context) {
        nsView.isScrolling = isScrolling
    }
}

private final class WindowGeometryView: NSView {
    var onChange: ((CGFloat?) -> Void)?
    var isScrolling = false
    private var fit = WindowFit()
    private var observers: [NSObjectProtocol] = []
    private var loggedHeight: CGFloat?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        fit.reset()
        guard let window else { return }
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, object: Any?, _ handler: @escaping (WindowGeometryView) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                guard let self else { return }
                handler(self)
            })
        }
        // The menu bar window can open on another screen each time, and the Dock can move.
        observe(NSWindow.didBecomeKeyNotification, object: window) { $0.measure(isOpening: true) }
        observe(NSWindow.didResizeNotification, object: window) { $0.measure(isOpening: false) }
        observe(NSWindow.didMoveNotification, object: window) { $0.measure(isOpening: false) }
        observe(NSWindow.didChangeScreenNotification, object: window) { view in
            view.fit.reset()
            view.measure(isOpening: false)
        }
        observe(NSApplication.didChangeScreenParametersNotification, object: nil) { view in
            view.fit.reset()
            view.measure(isOpening: false)
        }
        measure(isOpening: true)
    }

    private func measure(isOpening: Bool) {
        guard let window, let screen = window.screen, let content = window.contentView else { return }
        let geometry = WindowGeometry(
            visibleFrame: screen.visibleFrame,
            windowFrame: window.frame,
            contentHeight: content.frame.height
        )
        let limit = fit.update(geometry)
        if WindowGeometryLog.isEnabled, isOpening || loggedHeight != window.frame.height {
            loggedHeight = window.frame.height
            print(WindowGeometryReport.line(geometry, limit: limit, isScrolling: isScrolling))
            fflush(stdout)
        }
        // Not during a view update: the value goes into SwiftUI state.
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(limit)
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
