import AppKit
import LidAwakeCore
import LidAwakeShared
import SwiftUI

/// The menu bar window, from docs/design/popover-dark.tsx: what runs and the power state, the
/// "Tonight" strip, the Off, Automatic and On switch, then rows that open the other windows.
struct ContentView: View {
    @ObservedObject var controller: ModeController
    @ObservedObject var registry: SessionRegistry
    @ObservedObject var preferences: SafetyPreferences
    @ObservedObject var helperSetup: HelperSetup
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var autoLogout: AutoLogoutMonitor
    /// The newest recorded run, for the last finished lane after a relaunch.
    let lastRun: () -> RunRecord?
    let openRunReport: () -> Void
    let openSettings: () -> Void
    var heightLimit: HeightLimit = .screen
    var sensors = Sensors()
    var now: () -> Date = Date.init

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var screenLimit: CGFloat?
    @State private var fixedHeight: CGFloat = 0
    @State private var scrollingContentHeight: CGFloat = 0
    @State private var isWindowKey = false

    /// How tall the window may get.
    enum HeightLimit {
        /// The visible area of the screen the window is on, measured from the window's real frame.
        case screen
        /// A set height, or none.
        case fixed(CGFloat?)
    }

    /// What the power line reads; the shots put fixed values in.
    struct Sensors {
        var lidClosed: () -> Bool? = ClamshellState.isClosed
        var power: PowerSourceReading = IOKitPowerSource()
        var temperature: BatteryTemperatureReading = IOKitBatteryTemperature()
    }

    static let width: CGFloat = 344

    var body: some View {
        WindowColumn(maxHeight: maxHeight, isScrolling: scrollHeight != nil, contentHeight: scrollingContentHeight) {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let time = now()
                VStack(alignment: .leading, spacing: 0) {
                    header
                    NightStripView(strip: strip(at: time), openRunReport: openRunReport)
                        .padding(.horizontal, 8)
                    switchSection
                }
            }
            .padding(.top, 14)
            .background(HeightReader(height: $fixedHeight, waitsForRest: true))
            if scrollHeight != nil {
                // No background of its own, so the window's material shows as without scrolling.
                ScrollView(.vertical) {
                    scrollingContent
                }
            } else {
                scrollingContent
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .clipped()
        .background(WindowGeometryReader(limit: $screenLimit, isScrolling: scrollHeight != nil))
        .background(WindowKeyReader(isKey: $isWindowKey))
        .tint(Palette.accent)
        .onAppear { autoLogout.refresh() }
        // Only this window: another window becoming key leaves it alone.
        .onChange(of: isWindowKey) { isKey in
            if isKey {
                autoLogout.refresh()
            }
        }
        .onChange(of: controller.mode) { _ in autoLogout.refresh() }
    }

    private func strip(at time: Date) -> NightStrip {
        NightStrip(
            sessions: registry.sessions,
            lastRun: lastRun(),
            mode: controller.shownMode,
            sleepsIn: controller.sleepsIn(),
            timerRemaining: controller.timerRemaining(),
            graceMinutes: preferences.workEndGraceMinutes,
            isPaused: controller.isPaused,
            isHolding: controller.isHolding,
            holdStarted: controller.holdStartedWall,
            now: time,
            format: RunReportFormat()
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(PopoverStatus.title(sessions: registry.sessions))
                .font(.system(size: 17, weight: .semibold))
                .kerning(-0.17)
                .accessibilityAddTraits(.isHeader)
            Text(PopoverStatus.power(
                lidClosed: sensors.lidClosed(),
                reading: sensors.power.read(),
                celsius: sensors.temperature.celsius(),
                isPaused: controller.isHolding && controller.isPaused
            ))
            .font(.system(size: 12.5))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var switchSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModeSwitchControl(
                selection: controller.shownMode,
                animates: !reduceMotion
            ) { mode in
                Task { await helperSetup.select(mode) }
            }
            .disabled(controller.isBusy)
            Text(controller.shownMode.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    /// The messages and the rows; they scroll when the window would not fit on the screen.
    private var scrollingContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !messages.isEmpty {
                messageBlock
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
            }
            Divider()
                .padding(.horizontal, 6)
            VStack(spacing: 0) {
                ForEach(WindowBlock.list, id: \.self) { block in
                    view(for: block)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 5)
        }
        .padding(.bottom, 8)
        .background(HeightReader(height: $scrollingContentHeight))
    }

    private var maxHeight: CGFloat? {
        switch heightLimit {
        case .screen: return screenLimit
        case .fixed(let height): return height
        }
    }

    /// Whether the part under the switch scrolls. It is decided from the upper part's height once
    /// it stops changing; `WindowColumn` gives the scrolling part its height in every frame.
    private var scrollHeight: CGFloat? {
        WindowHeightLimit.scrollHeight(
            fixedHeight: fixedHeight,
            contentHeight: scrollingContentHeight,
            maxHeight: maxHeight
        )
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
                    look: WindowLook(isSystem26OrLater: WindowLook.isSystem26OrLater, reduceTransparency: reduceTransparency),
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
        case .runReport:
            MenuRow(title: "Run report…", shortcut: "⌘R", action: openRunReport)
                .keyboardShortcut("r", modifiers: .command)
        case .settings:
            MenuRow(title: "Settings…", shortcut: "⌘,", action: openSettings)
                .keyboardShortcut(",", modifiers: .command)
        case .quit:
            MenuRow(title: "Quit Dead Awake", shortcut: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}

extension MainSwitch {
    var title: LocalizedStringKey {
        switch self {
        case .off: return "Off"
        case .automatic: return "Automatic"
        case .on: return "On"
        }
    }

    /// The one line under the switch.
    var summary: LocalizedStringKey {
        switch self {
        case .off: return "The Mac sleeps as usual."
        case .automatic: return "Stays awake with the lid closed while work runs."
        case .on: return "Stays awake with the lid closed until you turn it off."
        }
    }
}

/// The Off, Automatic and On switch as the mock draws it: a track with the chosen position as an
/// accent pill. VoiceOver gets a standard segmented picker in its place.
private struct ModeSwitchControl: View {
    let selection: MainSwitch
    let animates: Bool
    let select: (MainSwitch) -> Void

    @Namespace private var pill
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MainSwitch.allCases, id: \.self) { mode in
                let isSelected = mode == selection
                Button {
                    if !isSelected {
                        select(mode)
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Palette.onAccent : Color.primary.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Palette.accent)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.switchTrack))
        .opacity(isEnabled ? 1 : 0.6)
        .animation(animates ? .easeOut(duration: 0.2) : nil, value: selection)
        .accessibilityRepresentation {
            Picker(selection: Binding(get: { selection }, set: select)) {
                ForEach(MainSwitch.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                Text("Mode")
            }
            .pickerStyle(.segmented)
        }
    }
}

/// The "Tonight" strip on its recessed panel.
private struct NightStripView: View {
    let strip: NightStrip
    let openRunReport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: strip.isEmpty ? 8 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Tonight")
                    .font(.system(size: 11, weight: .semibold))
                    .kerning(0.22)
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let range = strip.range {
                    Text(range)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.stripFaint)
                }
            }
            .padding(.bottom, strip.isEmpty ? 0 : 2)
            ForEach(strip.lanes) { lane in
                LaneView(lane: lane)
            }
            if strip.moreCount > 0 {
                    Button(action: openRunReport) {
                        Text("+\(strip.moreCount) more")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.amethystText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Opens the run report"))
            }
            if let mac = strip.mac {
                MacLaneView(mac: mac, ticks: strip.ticks, sentence: strip.sentence)
                    .padding(.top, 10)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Palette.stripTrack).frame(height: 1)
                    }
            } else {
                Text(strip.sentence)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.stripPanel))
    }
}

/// A lane's heading over its track.
private struct LaneHeading: View {
    let name: String
    let detail: String?
    let status: String
    let isDone: Bool
    var statusColor: Color?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            title
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Text(status)
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(statusColor ?? (isDone ? Palette.stripFaint : Color.secondary))
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var title: Text {
        let name = Text(verbatim: name).foregroundColor(isDone ? .secondary : .primary)
        guard let detail else { return name }
        return name + Text(verbatim: " · \(detail)").foregroundColor(isDone ? Palette.stripFaint : .secondary)
    }
}

private struct LaneView: View {
    let lane: NightStrip.Lane

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LaneHeading(
                name: lane.name,
                detail: lane.detail,
                status: lane.status,
                isDone: lane.tone == .done,
                statusColor: lane.tone == .waiting ? Palette.amethystText : nil
            )
            Canvas { context, size in
                StripDrawing.lane(lane, in: &context, size: size)
            }
            .frame(height: StripDrawing.trackHeight)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MacLaneView: View {
    let mac: NightStrip.MacLane
    let ticks: [NightStrip.Tick]
    let sentence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LaneHeading(name: String(localized: "This Mac"), detail: nil, status: mac.status, isDone: false)
                .accessibilityElement(children: .combine)
            Canvas { context, size in
                StripDrawing.mac(mac, in: &context, size: size)
            }
            .frame(height: StripDrawing.trackHeight)
            .accessibilityHidden(true)
            AxisLabels(ticks: ticks)
                .accessibilityHidden(true)
            Text(sentence)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }
}

/// Clock times under the Mac's lane, and "now" centered on its mark.
private struct AxisLabels: View {
    let ticks: [NightStrip.Tick]

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                ForEach(ticks, id: \.position) { tick in
                    Text(tick.label)
                        .foregroundStyle(Palette.stripFaint)
                        .fixedSize()
                        .offset(x: tick.position * width)
                }
                Text("now")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.primary.opacity(0.85))
                    .fixedSize()
                    .frame(width: 60)
                    .offset(x: NightStrip.nowPosition * width - 30)
            }
            .font(.system(size: 10.5))
            .monospacedDigit()
        }
        .frame(height: 14)
    }
}

/// The strip's marks, at the mock's sizes: a 2-point rule, 8-point bars, a ring 12 across.
private enum StripDrawing {
    static let trackHeight: CGFloat = 14
    static let barHeight: CGFloat = 8
    static let ringSize: CGFloat = 12

    static func lane(_ lane: NightStrip.Lane, in context: inout GraphicsContext, size: CGSize) {
        let mid = size.height / 2
        let nowX = (NightStrip.nowPosition * size.width).rounded()
        context.fill(Path(roundedRect: CGRect(x: 0, y: mid - 1, width: size.width, height: 2), cornerRadius: 1), with: .color(Palette.stripTrack))
        if lane.tone != .done {
            context.fill(Path(CGRect(x: nowX, y: 0, width: 1, height: size.height)), with: .color(Palette.stripNow))
        }
        let startX = lane.start * size.width
        // A session that just started still shows as a short bar.
        let endX = max(lane.end * size.width, startX + barHeight)
        let bar = CGRect(x: startX, y: mid - barHeight / 2, width: endX - startX, height: barHeight)
        context.fill(Path(roundedRect: bar, cornerRadius: barHeight / 2), with: .color(color(of: lane.tone)))
        if lane.tone == .waiting {
            let ring = CGRect(x: nowX + 4, y: mid - ringSize / 2, width: ringSize, height: ringSize).insetBy(dx: 1, dy: 1)
            context.stroke(Path(ellipseIn: ring), with: .color(Palette.amethystText), lineWidth: 2)
        }
    }

    static func mac(_ mac: NightStrip.MacLane, in context: inout GraphicsContext, size: CGSize) {
        let mid = size.height / 2
        let nowX = (NightStrip.nowPosition * size.width).rounded()
        let startX = mac.start * size.width
        switch mac.ending {
        case .asUsual:
            context.fill(Path(roundedRect: CGRect(x: startX, y: mid - 1, width: nowX - startX, height: 2), cornerRadius: 1), with: .color(Palette.accent))
        case .staysAwake:
            context.fill(Path(roundedRect: CGRect(x: startX, y: mid - 1, width: size.width - startX, height: 2), cornerRadius: 1), with: .color(Palette.accent))
        case .sleeps:
            context.fill(Path(roundedRect: CGRect(x: startX, y: mid - 1, width: nowX - startX, height: 2), cornerRadius: 1), with: .color(Palette.accent))
            var dash = Path()
            dash.move(to: CGPoint(x: nowX + 3, y: mid))
            dash.addLine(to: CGPoint(x: size.width - 16, y: mid))
            context.stroke(dash, with: .color(Palette.projection), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            context.stroke(
                crescent(in: CGRect(x: size.width - 13, y: mid - 6, width: 12, height: 12)),
                with: .color(Palette.amethystText),
                style: StrokeStyle(lineWidth: 1.3, lineJoin: .round)
            )
        }
    }

    /// The mock's crescent, "M8.5 1.2A5 5 0 1 0 10.8 8.6 4 4 0 0 1 8.5 1.2Z" on a 12-point box: the
    /// outer arc runs round the left of a circle of 5, the inner one back along a circle of 4.
    /// Angles grow clockwise on screen, where y points down; `clockwise` counts the other way.
    static func crescent(in rect: CGRect) -> Path {
        let scale = rect.width / 12
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        var path = Path()
        path.addArc(center: point(6.632, 5.838), radius: 5 * scale, startAngle: .degrees(-68.06), endAngle: .degrees(33.53), clockwise: true)
        path.addArc(center: point(10.599, 4.605), radius: 4 * scale, startAngle: .degrees(87.12), endAngle: .degrees(-121.65), clockwise: false)
        path.closeSubpath()
        return path
    }

    private static func color(of tone: NightStrip.Lane.Tone) -> Color {
        switch tone {
        case .working, .waiting: return Palette.accent
        case .neutral: return Palette.neutralBar
        case .done: return Palette.doneBar
        }
    }
}

/// A row at the bottom of the window, as in a menu: the title, its key equivalent on the right.
private struct MenuRow: View {
    let title: LocalizedStringKey
    let shortcut: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                Text(verbatim: shortcut)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .frame(minHeight: 24)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(Text(title))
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

/// The status, the strip and the switch on top, the rest under them, cut to the height that keeps the
/// whole within `maxHeight`. It is laid out anew in every frame, so the part under the switch
/// gives way to the upper part as it grows and the window never grows past the limit, even
/// before the part under the switch becomes a scroll view.
private struct WindowColumn: Layout {
    let maxHeight: CGFloat?
    /// Whether the part under the switch is a scroll view; its content is `contentHeight` tall.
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
    /// While the height keeps changing, as when a banner comes and goes, it is reported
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
