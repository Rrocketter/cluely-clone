import AppKit
import SwiftUI
import Observation
import GlassCore

/// A user-visible problem or notice shown in the overlay.
struct StatusCard {
    var title: String
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
}

/// View state owned by the overlay (the answer itself lives in `AskCoordinator`).
@MainActor @Observable
final class OverlayModel {
    var question = ""
    var card: StatusCard?
    var moreExpanded = false
    /// Natural height of the expanded area's content, reported by the view.
    var contentHeight: CGFloat = 0

    @ObservationIgnored var onSubmit: ((String) -> Void)?
    @ObservationIgnored var onCancel: (() -> Void)?
    @ObservationIgnored var onDragEnded: (() -> Void)?
}

@MainActor
final class OverlayController {
    static let compactSize = NSSize(width: 520, height: 56)
    static let maxHeight: CGFloat = 600
    static let nudgeStep: CGFloat = 40

    var onSubmitQuestion: ((String) -> Void)?

    private let settingsStore: SettingsStore
    private let coordinator: AskCoordinator
    private let model = OverlayModel()
    private let panel: OverlayPanel
    /// Top-anchored compact frame (x, top edge, width); the panel grows downward from it.
    private var anchor: NSRect
    private var saveTask: Task<Void, Never>?
    private var wasStreaming = false

    init(settingsStore: SettingsStore, coordinator: AskCoordinator) {
        self.settingsStore = settingsStore
        self.coordinator = coordinator
        let settings = settingsStore.load()
        anchor = Self.restoredAnchor(settings.overlayFrame)
        panel = OverlayPanel(contentRect: anchor)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = CGFloat(settings.overlayOpacity)

        let host = NSHostingView(rootView: OverlayRootView(model: model, coordinator: coordinator))
        // The controller sizes the panel; the hosting view must not impose its own size on it.
        host.sizingOptions = []
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(host)

        model.onSubmit = { [weak self] text in self?.submit(text) }
        model.onCancel = { [weak self] in self?.hide() }
        model.onDragEnded = { [weak self] in self?.userMovedPanel() }
        panel.onCancel = { [weak self] in self?.hide() }
        observeLayout()
    }

    // MARK: Public API

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        panel.alphaValue = CGFloat(settingsStore.load().overlayOpacity)
        applyLayout(animate: false)
        panel.orderFrontRegardless()
        Log.overlay.info("overlay shown")
    }

    func hide() {
        panel.orderOut(nil)
        Log.overlay.info("overlay hidden")
    }

    /// Moves the overlay one step (40 pt) in the direction of `dx`/`dy` (only the signs count;
    /// positive dy is up, AppKit coordinates).
    func nudge(dx: CGFloat, dy: CGFloat) {
        func step(_ v: CGFloat) -> CGFloat { v == 0 ? 0 : (v > 0 ? Self.nudgeStep : -Self.nudgeStep) }
        anchor.origin.x += step(dx)
        anchor.origin.y += step(dy)
        anchor = clampedFrame(anchor, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        applyLayout(animate: true)
        scheduleSave()
    }

    func showCard(_ card: StatusCard) {
        model.card = card
        Log.overlay.info("card: \(card.title, privacy: .public)")
        if !panel.isVisible { show() }
    }

    // MARK: Submit

    private func submit(_ text: String) {
        model.card = nil
        model.moreExpanded = false
        onSubmitQuestion?(text)
    }

    // MARK: Layout

    /// Re-arms itself; any change to what drives the height re-lays out the panel.
    private func observeLayout() {
        withObservationTracking {
            _ = self.targetHeight()
            _ = self.coordinator.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.resetMoreOnNewAnswer()
                self.applyLayout(animate: true)
                self.observeLayout()
            }
        }
    }

    private func resetMoreOnNewAnswer() {
        let streaming: Bool
        if case .streaming = coordinator.state { streaming = true } else { streaming = false }
        if streaming && !wasStreaming { model.moreExpanded = false }
        wasStreaming = streaming
    }

    private var isExpanded: Bool {
        coordinator.state != .idle || model.card != nil
    }

    private func targetHeight() -> CGFloat {
        guard isExpanded else { return Self.compactSize.height }
        // Bar + divider + content (the view reports content incl. its padding).
        let h = Self.compactSize.height + 1 + max(model.contentHeight, 40)
        return min(Self.maxHeight, h.rounded(.up))
    }

    private func applyLayout(animate: Bool) {
        let h = targetHeight()
        var frame = NSRect(x: anchor.minX, y: anchor.maxY - h, width: anchor.width, height: h)
        frame = clampedFrame(frame, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        guard frame != panel.frame else { return }
        Log.overlay.debug("overlay frame -> \(NSStringFromRect(frame), privacy: .public)")
        if animate && panel.isVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: Frame persistence

    private static func restoredAnchor(_ saved: CGRect?) -> NSRect {
        let size = compactSize
        let rect: NSRect
        if let saved {
            rect = NSRect(x: saved.minX, y: saved.maxY - size.height, width: size.width, height: size.height)
        } else {
            let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            rect = NSRect(x: vf.midX - size.width / 2, y: vf.maxY - size.height - 12, width: size.width, height: size.height)
        }
        return clampedFrame(rect, visibleFrames: NSScreen.screens.map(\.visibleFrame))
    }

    private func userMovedPanel() {
        let f = panel.frame
        anchor = NSRect(x: f.minX, y: f.maxY - Self.compactSize.height, width: Self.compactSize.width, height: Self.compactSize.height)
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let frame = anchor
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            var s = self.settingsStore.load()
            s.overlayFrame = frame
            self.settingsStore.save(s)
            Log.overlay.info("overlay frame saved \(NSStringFromRect(frame), privacy: .public)")
        }
    }
}
