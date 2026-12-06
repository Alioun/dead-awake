import AppKit
import SwiftUI

extension View {
    /// The view draws its own focus mark, so the system ring is left out.
    @ViewBuilder
    func withoutSystemFocusRing() -> some View {
        if #available(macOS 14, *) {
            focusEffectDisabled()
        } else {
            background(SystemFocusRingHider())
        }
    }
}


/// macOS 13 has no way to turn off the focus ring of a SwiftUI control. SwiftUI draws the ring
/// as a view of its own over the hosting view, as large as the control, and makes such views
/// anew as the window changes. The ones that lie on the view this one is behind are hidden when
/// the window opens, when the focus moves and each time one of them gets its place.
private struct SystemFocusRingHider: NSViewRepresentable {
    func makeNSView(context: Context) -> SystemFocusRingHiderView {
        SystemFocusRingHiderView()
    }

    func updateNSView(_ nsView: SystemFocusRingHiderView, context: Context) {}
}

private final class SystemFocusRingHiderView: NSView {
    private var observer: NSObjectProtocol?
    private var responderObservation: NSKeyValueObservation?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        responderObservation = nil
        guard let window else { return }
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let ring = note.object as? NSView else { return }
            MainActor.assumeIsolated { self?.hideIfOnCard(ring) }
        }
        // The ring views are made after the responder changes and after the window is laid out.
        responderObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            DispatchQueue.main.async { self?.hideRings() }
        }
        DispatchQueue.main.async { [weak self] in self?.hideRings() }
    }

    private func hideRings() {
        guard let window else { return }
        var views: [NSView] = window.contentView.map { [$0] } ?? []
        while let view = views.popLast() {
            hideIfOnCard(view)
            views += view.subviews
        }
    }

    private func hideIfOnCard(_ ring: NSView) {
        guard !ring.isHidden, ring.window === window, let parent = ring.superview,
              String(describing: type(of: ring)).hasSuffix("_FocusRingView")
        else { return }
        let card = convert(bounds, to: parent)
        // The card's button may be only its upper part. The timer choice inside a card has a ring
        // of its own, much narrower; it stays.
        if card.insetBy(dx: -6, dy: -6).contains(ring.frame), ring.frame.width > card.width - 12 {
            ring.isHidden = true
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
