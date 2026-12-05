import AppKit
import LidAwakeCore
import SwiftUI

/// A feature the What's new window shows, with its moving picture.
enum WhatsNewFeature: Hashable {
    case languages

    var title: Text {
        switch self {
        case .languages: return Text("Six new languages")
        }
    }

    var detail: Text {
        switch self {
        // Each language under its own name.
        case .languages: return Text(verbatim: "日本語, Français, Español, Português (Brasil), 한국어, Italiano.")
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
    static let history: [WhatsNewRelease] = [
        WhatsNewRelease(version: "1.2.0", features: [.languages]),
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
    @ObservedObject var accent: AccentPreference
    @ObservedObject var choice: WhatsNewChoice
    let close: () -> Void

    var body: some View {
        WhatsNewContent(
            releases: WhatsNewChoice.releases(choice.selection),
            earlierCount: choice.selection.earlierCount,
            accent: Palette.accent(accent.theme),
            close: close
        )
    }
}

struct WhatsNewContent: View {
    /// Newest first.
    let releases: [WhatsNewRelease]
    var earlierCount = 0
    let accent: Color
    /// Every picture on its last frame, as with Reduce motion.
    var isStill = false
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
                        WhatsNewRow(feature: feature, accent: accent, isStill: isStill)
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
    let isStill: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            FeaturePicture(feature: feature, accent: accent, isStill: isStill)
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

/// The moving picture of a feature, looping for ever. With Reduce motion on it stands still on
/// its last frame.
struct FeaturePicture: View {
    let feature: WhatsNewFeature
    let accent: Color
    var isStill = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = isStill || reduceMotion
        let loop = FeatureLoop(feature)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            let time = still
                ? loop.stillTime
                : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: loop.period)
            picture(at: time)
                .opacity(loop.fade(at: time))
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(at time: Double) -> some View {
        switch feature {
        case .languages: GreetingPicture(time: time)
        }
    }
}

/// How long one round of a picture lasts, and where it stands when it does not move.
private struct FeatureLoop {
    let period: Double
    let stillTime: Double
    /// The words fade out and in themselves; the other pictures fade out at the end of a round
    /// and in at the start of the next, so they do not jump back.
    let fadesAround: Bool

    init(_ feature: WhatsNewFeature) {
        switch feature {
        case .languages:
            period = Double(GreetingPicture.words.count)
            stillTime = period - 0.5
            fadesAround = false
        }
    }

    func fade(at time: Double) -> Double {
        guard fadesAround else { return 1 }
        return Ease.step(time, from: 0, to: 0.3) * (1 - Ease.step(time, from: period - 0.4, to: period))
    }
}

private enum Ease {
    /// 0 before `from`, 1 after `to`, smooth in between.
    static func step(_ time: Double, from: Double, to: Double) -> Double {
        let x = min(max((time - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }
}

/// One word a second: each fades out before the next fades in, so two are never seen at once.
private struct GreetingPicture: View {
    static let words = ["Hello", "こんにちは", "Bonjour", "Hola", "Olá", "안녕하세요", "Ciao"]

    let time: Double

    var body: some View {
        let index = Int(time) % Self.words.count
        let part = time - floor(time)
        word(Self.words[index])
            .opacity(Ease.step(part, from: 0, to: 0.15) * (1 - Ease.step(part, from: 0.85, to: 1)))
    }

    private func word(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 6)
    }
}

/// A laptop seen from the front; the screen shrinks down to the hinge as the lid closes.
private struct LaptopShape: View {
    /// 1 open, 0 shut.
    let open: Double
    var width: CGFloat = 46

    var body: some View {
        let screenHeight = width * 0.56
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .strokeBorder(Color.primary, lineWidth: 1.5)
                .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Palette.deviceScreen))
                .frame(width: width * 0.82, height: screenHeight)
                .scaleEffect(x: 1, y: max(open, 0.07), anchor: .bottom)
                .frame(height: screenHeight, alignment: .bottom)
            Capsule()
                .fill(Color.primary)
                .frame(width: width, height: 3)
        }
    }
}
