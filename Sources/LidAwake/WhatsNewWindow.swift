import AppKit
import LidAwakeCore
import SwiftUI

/// A feature the What's new window shows, with its picture.
enum WhatsNewFeature: Hashable {
    case automatic
    case sessions
    case commandLine
    case settings
    case agentHooks

    var title: Text {
        switch self {
        case .automatic: return Text("Automatic keeps the Mac awake while work runs")
        case .sessions: return Text("Sees agents and builds")
        case .commandLine: return Text("A command line tool")
        case .settings: return Text("Settings in their own window")
        case .agentHooks: return Text("Hooks for Claude Code and Codex")
        }
    }

    var detail: Text {
        switch self {
        case .automatic:
            return Text("With the lid closed, the Mac stays awake while an agent or a build runs, then sleeps a few minutes after the work ends.")
        case .sessions:
            return Text("Claude Code, Codex and programs that hold a sleep assertion show in the menu with their project folder.")
        case .commandLine:
            return Text("Scripts and hooks can start a run, read the status and change the switch with dead-awake.")
        case .settings:
            return Text("General, Protections and Agents sit in a standard Settings window. The app follows the system appearance.")
        case .agentHooks:
            return Text("Connect them in Settings > Agents, and Dead Awake knows when an agent works, waits for you or is done.")
        }
    }

    /// The SF Symbol of the picture.
    var symbol: String {
        switch self {
        case .automatic: return "laptopcomputer"
        case .sessions: return "terminal"
        case .commandLine: return "chevron.left.forwardslash.chevron.right"
        case .settings: return "gearshape"
        case .agentHooks: return "point.3.connected.trianglepath.dotted"
        }
    }
}

/// The news of one version.
struct WhatsNewRelease {
    let version: String
    /// Top to bottom.
    let features: [WhatsNewFeature]

    /// The news of every version, newest first. When a version is added on top, the window opens
    /// by itself once, on the first launch of the new build, with every version missed since.
    /// Each ticket of Dead Awake 1.0 adds its own line here.
    static let history: [WhatsNewRelease] = [
        WhatsNewRelease(version: "1.0", features: [.automatic, .sessions, .commandLine, .settings, .agentHooks]),
    ]

    /// The news marked New in the list.
    static let newFeatures: Set<WhatsNewFeature> = []

    /// The version the What's new window describes first.
    static var current: String { history[0].version }
}

/// Which versions the What's new window shows; set before it opens.
@MainActor
final class WhatsNewChoice: ObservableObject {
    @Published var selection = WhatsNewSelection(versions: [WhatsNewRelease.current])

    /// The window opens by itself after an update: every version since `lastShown`.
    func sinceLastShown(_ lastShown: String?) {
        selection = .sinceLastShown(history: history, current: WhatsNewRelease.current, lastShown: lastShown)
    }

    /// Opened from the row.
    func recent() {
        selection = .recent(history: history, current: WhatsNewRelease.current)
    }

    private var history: [String] { WhatsNewRelease.history.map(\.version) }

    static func releases(_ selection: WhatsNewSelection) -> [WhatsNewRelease] {
        selection.versions.compactMap { version in
            WhatsNewRelease.history.first { $0.version == version }
        }
    }
}

/// The What's new window: the news of the versions chosen.
struct WhatsNewScreen: View {
    @ObservedObject var choice: WhatsNewChoice
    let close: () -> Void

    var body: some View {
        WhatsNewContent(
            releases: WhatsNewChoice.releases(choice.selection),
            earlierCount: choice.selection.earlierCount,
            accent: Palette.accent,
            close: close
        )
    }
}

struct WhatsNewContent: View {
    /// Newest first.
    let releases: [WhatsNewRelease]
    var earlierCount = 0
    let accent: Color
    let close: () -> Void

    var body: some View {
        InfoPage {
            // A single version is named under the title; several each get their own heading.
            InfoPageTitle(
                title: "What's new in \(AppName.text)",
                subtitle: releases.count == 1 ? Text("Version \(releases[0].version)") : nil
            )
        } middle: {
            ForEach(Array(releases.enumerated()), id: \.element.version) { index, release in
                if releases.count > 1 {
                    Text("Version \(release.version)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.readableSecondary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, index == 0 ? 0 : 22)
                        .padding(.bottom, 10)
                }
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(release.features, id: \.self) { feature in
                        WhatsNewRow(feature: feature, accent: accent)
                    }
                }
            }
            if earlierCount > 0 {
                Text("and \(earlierCount) earlier updates")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.readableSecondary)
                    .padding(.top, 16)
            }
        } footer: {
            HStack {
                Spacer()
                Button(action: close) {
                    Text("Continue")
                        .frame(minWidth: 72)
                }
                .keyboardShortcut(.defaultAction)
                .infoPageMark(.button)
            }
        }
        .tint(accent)
    }
}

private struct WhatsNewRow: View {
    let feature: WhatsNewFeature
    let accent: Color

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            FeaturePicture(feature: feature, accent: accent)
                .frame(width: 96, height: 64)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.pictureBackground))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    feature.title
                        .font(.system(size: 13, weight: .semibold))
                    if WhatsNewRelease.newFeatures.contains(feature) {
                        Text("New")
                            .font(.system(size: 11, weight: .semibold))
                            .textCase(.uppercase)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 5)
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(accent, lineWidth: 1))
                    }
                }
                feature.detail
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The picture of a feature: its symbol in the accent.
struct FeaturePicture: View {
    let feature: WhatsNewFeature
    let accent: Color

    var body: some View {
        Image(systemName: feature.symbol)
            .font(.system(size: 24, weight: .regular))
            .foregroundStyle(accent)
            .accessibilityHidden(true)
    }
}
