import AppKit
import LidAwakeCore
import SwiftUI

/// Owns the one run report window: it is made on first use and kept, so the row brings the same
/// window to the front every time.
@MainActor
final class RunReportWindowController {
    nonisolated static let width: CGFloat = 720
    nonisolated static let height: CGFloat = 600
    nonisolated static let minimumHeight: CGFloat = 420

    private let recorder: RunRecorder
    private var window: NSWindow?
    private var activation: NSObjectProtocol?

    init(recorder: RunRecorder) {
        self.recorder = recorder
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        // The app has no Dock icon and stays without one; activating it only brings its window
        // in front of the other apps. The row is often pressed while the app is not active, and
        // the system may turn down the plain activate() of macOS 14; this call asks outright.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            // The activation lands a moment later, if at all, and a window ordered front by an
            // inactive app stays behind the active app's windows.
            window.orderFrontRegardless()
            makeKeyOnActivation(window)
        }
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
        let window = RunReportNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        Self.style(window)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RunReportScreen(recorder: recorder))
        // The window sets the size; the content only fills it.
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(NSSize(width: Self.width, height: Self.height))
        window.center()
        return window
    }

    /// The sidebar runs up under the title bar, as in the mock, so the window buttons sit on it.
    static func style(_ window: NSWindow) {
        window.title = String(localized: "Run Report")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentMinSize = NSSize(width: width, height: minimumHeight)
    }
}

/// An app without a main menu gets no Close item, so the window answers ⌘W itself.
private final class RunReportNSWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Follows the recorder, so a run that ends shows up in the open window. The minute timeline
/// moves the running run along and the day names past midnight.
struct RunReportScreen: View {
    @ObservedObject var recorder: RunRecorder

    var body: some View {
        TimelineView(.everyMinute) { context in
            RunReportContent(current: recorder.current, runs: recorder.runs, now: context.date)
        }
    }
}

struct RunReportContent: View {
    let current: RunRecord?
    let runs: [RunRecord]
    let now: Date
    var format = RunReportFormat()
    /// Opens the raw log at first, for the snapshots.
    var showsLog = false
    @State private var chosen: UUID?
    @FocusState private var sidebarFocused: Bool

    static let sidebarWidth: CGFloat = 200

    private var all: [RunRecord] {
        (current.map { [$0] } ?? []) + runs
    }

    private var selected: RunRecord? {
        all.first { $0.id == chosen } ?? all.first
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
            Divider()
            Group {
                if let run = selected {
                    RunDetailView(report: RunReport(run: run, now: now, format: format), showsLog: showsLog)
                        .id(run.id)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The content background, as in the mock: near black in dark, white in light.
            .background(Color(nsColor: .textBackgroundColor))
        }
        .ignoresSafeArea()
        .tint(Palette.amethyst)
    }

    private var sidebar: some View {
        let sections = RunListSection.list(current: current, runs: runs, now: now, format: format)
        let ids = sections.flatMap { $0.items.map(\.id) }
        let selectedID = selected?.id
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sections) { section in
                    Text(section.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, section.kind == sections.first?.kind ? 0 : 12)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(section.items) { item in
                        RunListRow(item: item, isSelected: item.id == selectedID) {
                            chosen = item.id
                            sidebarFocused = true
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            // Room for the window buttons, which sit on the sidebar.
            .padding(.top, 40)
            .padding(.bottom, 12)
            // Fills the column even without runs, so the material does too.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SidebarMaterial())
        .focusable()
        .focused($sidebarFocused)
        // The chosen row's wash already shows where the arrow keys act.
        .withoutSystemFocusRing()
        // The arrow keys move through the runs from the start and after a click.
        .onAppear { sidebarFocused = true }
        .onMoveCommand { direction in
            guard let current = selectedID, let index = ids.firstIndex(of: current) else { return }
            switch direction {
            case .up where index > 0: chosen = ids[index - 1]
            case .down where index < ids.count - 1: chosen = ids[index + 1]
            default: break
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "moon.zzz")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Text("No closed-lid runs yet")
                .font(.system(size: 15, weight: .semibold))
            Text("Each time the Mac stays awake with the lid closed, the run shows here: what kept it awake, the battery and how it ended.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
    }
}

private struct RunListRow: View {
    let item: RunListItem
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                Text(verbatim: item.subtitle)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(Palette.amethystText) : AnyShapeStyle(.secondary))
                    // A stop reason in a long language wraps rather than losing its end.
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Palette.amethystWash : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// The translucent material of a macOS sidebar.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Detail

struct RunDetailView: View {
    let report: RunReport
    @State private var showsLog: Bool

    init(report: RunReport, showsLog: Bool = false) {
        self.report = report
        _showsLog = State(initialValue: showsLog)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                heading
                facts
                lanes
                battery
                rawLog
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: report.title)
                .font(.system(size: 20, weight: .bold))
                .kerning(-0.4)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: report.sentence)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var facts: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(report.facts.indices, id: \.self) { index in
                let fact = report.facts[index]
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: fact.label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(verbatim: fact.value)
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .kerning(-0.17)
                        // Long endings in other languages wrap; every value keeps one size.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var lanes: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(report.lanes) { lane in
                VStack(alignment: .leading, spacing: 5) {
                    laneHeader(title: lane.title, detail: lane.detail)
                    LaneTrack(lane: lane)
                        .frame(height: 18)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(lane.title), \(lane.detail)"))
            }
            VStack(alignment: .leading, spacing: 5) {
                laneHeader(title: String(localized: "This Mac"), detail: report.mac.detail)
                MacTrack(lane: report.mac)
                    .frame(height: 18)
            }
            .padding(.top, 6)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(String(localized: "This Mac")), \(report.mac.detail)"))
            AxisLabels(ticks: report.ticks)
                .frame(height: 14)
                .accessibilityHidden(true)
        }
    }

    /// The title and detail share a line when both fit whole. A longer detail, as in German with a
    /// nap, moves under the title, so neither is cut short.
    private func laneHeader(title: String, detail: String) -> some View {
        let titleText = Text(verbatim: title)
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
        let detailText = Text(verbatim: detail)
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(.secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleText.fixedSize()
                Spacer(minLength: 8)
                detailText.lineLimit(1).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                titleText.truncationMode(.middle)
                detailText
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 6) {
            laneHeader(title: String(localized: "Battery"), detail: report.battery.summary)
            if !report.battery.points.isEmpty {
                BatteryLine(chart: report.battery)
                    .frame(height: 44)
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(String(localized: "Battery")), \(report.battery.summary)"))
    }

    private var rawLog: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showsLog.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(showsLog ? 90 : 0))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text("Raw log")
                        .font(.system(size: 12.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(showsLog ? "Expanded" : "Collapsed"))
            if showsLog {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(report.log.indices, id: \.self) { index in
                        let line = report.log[index]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: line.time)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, alignment: .leading)
                            Text(verbatim: line.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 11.5).monospacedDigit())
                    }
                }
                .textSelection(.enabled)
                .padding(.leading, 16)
            }
        }
        .padding(.top, 6)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - Charts

private struct LaneTrack: View {
    let lane: RunReport.LaneRow

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let color = lane.tone == .agent ? Palette.amethyst : Palette.neutralBar
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Palette.laneTrack)
                    .frame(width: width, height: 2)
                    .offset(y: 8)
                ForEach(lane.bars.indices, id: \.self) { index in
                    let bar = lane.bars[index]
                    let x = bar.start * width
                    // A bar stays wide enough to see, even for a minute's work.
                    let barWidth = max((bar.end - bar.start) * width, 4)
                    Group {
                        if bar.waiting {
                            Capsule().strokeBorder(color, lineWidth: 1.5)
                        } else {
                            Capsule().fill(color)
                        }
                    }
                    .frame(width: barWidth, height: 10)
                    .offset(x: min(x, width - barWidth), y: 4)
                }
            }
        }
    }
}

private struct MacTrack: View {
    let lane: RunReport.MacLane

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let end = lane.awakeEnd * width
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Palette.amethyst)
                    .frame(width: max(end, 2), height: 2)
                    .offset(y: 8)
                ForEach(lane.naps.indices, id: \.self) { index in
                    let nap = lane.naps[index]
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Palette.amethystWash)
                        .frame(width: max((nap.end - nap.start) * width, 2), height: 4)
                        .offset(x: nap.start * width, y: 7)
                }
                if lane.sleeps {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Palette.amethystWash)
                        .frame(width: max(width - end, 0), height: 4)
                        .offset(x: end, y: 7)
                    Crescent()
                        .frame(width: 12, height: 12)
                        .offset(x: min(max(end - 6, 0), width - 12), y: 3)
                }
            }
        }
    }
}

/// The sleep point: a crescent outline, as in the mock's 12-point icon.
private struct Crescent: View {
    var body: some View {
        CrescentShape()
            .fill(Color(nsColor: .textBackgroundColor))
            .overlay(CrescentShape().stroke(Palette.amethystText, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round)))
    }
}

private struct CrescentShape: Shape {
    // The mock's path, M8.5 1.2 A5 5 0 1 0 10.8 8.6 A4 4 0 0 1 8.5 1.2 Z in a 12-point box: the
    // long way round a circle of 5 on the left, then back along a circle of 4 that bites into it.
    private static let outerCenter = CGPoint(x: 6.63, y: 5.84)
    private static let innerCenter = CGPoint(x: 10.6, y: 4.6)
    private static let top = CGPoint(x: 8.5, y: 1.2)
    private static let bottom = CGPoint(x: 10.8, y: 8.6)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 12
        func angle(_ point: CGPoint, around center: CGPoint) -> Double {
            atan2(Double(point.y - center.y), Double(point.x - center.x))
        }
        func arc(around center: CGPoint, radius: Double, from start: Double, to end: Double) -> [CGPoint] {
            (0...24).map { step in
                let a = start + (end - start) * Double(step) / 24
                return CGPoint(
                    x: rect.minX + (center.x + radius * cos(a)) * scale,
                    y: rect.minY + (center.y + radius * sin(a)) * scale
                )
            }
        }
        let outerStart = angle(Self.top, around: Self.outerCenter)
        let outerEnd = angle(Self.bottom, around: Self.outerCenter) - 2 * .pi
        var innerStart = angle(Self.bottom, around: Self.innerCenter)
        var innerEnd = angle(Self.top, around: Self.innerCenter)
        if innerEnd < innerStart { innerEnd += 2 * .pi }
        if innerEnd - innerStart > .pi { swap(&innerStart, &innerEnd) }
        var path = Path()
        path.addLines(arc(around: Self.outerCenter, radius: 5, from: outerStart, to: outerEnd)
            + arc(around: Self.innerCenter, radius: 4, from: innerStart, to: innerEnd))
        path.closeSubpath()
        return path
    }
}

private struct AxisLabels: View {
    let ticks: [RunReport.Tick]

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(ticks.indices, id: \.self) { index in
                    Text(verbatim: ticks[index].label)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: ticks[index].position * proxy.size.width)
                }
            }
        }
    }
}

private struct BatteryLine: View {
    let chart: RunReport.BatteryChart

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // The line keeps 4 points clear of the top and the bottom.
            let point = { (p: RunReport.BatteryChart.Point) in
                CGPoint(x: p.position * size.width, y: 4 + (1 - p.level) * (size.height - 8))
            }
            ZStack(alignment: .topLeading) {
                Path { path in
                    for (index, p) in chart.points.enumerated() {
                        index == 0 ? path.move(to: point(p)) : path.addLine(to: point(p))
                    }
                }
                .stroke(Palette.batteryLine, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                if let peak = chart.peak {
                    let center = point(peak)
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .overlay(Circle().stroke(Palette.batteryLine, lineWidth: 1.5))
                        .frame(width: 6, height: 6)
                        .position(center)
                }
            }
        }
    }
}
