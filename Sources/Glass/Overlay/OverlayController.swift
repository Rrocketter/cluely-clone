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
    var capturing = false
    var moreExpanded = false
    /// Bumped to ask the view to focus the question field.
    var focusToken = 0
    /// Natural height of the expanded area's content, reported by the view.
    var contentHeight: CGFloat = 0
    /// Mirrors `Settings.autoMode` (the "Auto" chip).
    var autoMode = false

    @ObservationIgnored var onSubmit: ((String) -> Void)?
    @ObservationIgnored var onCancel: (() -> Void)?
    @ObservationIgnored var onNewSession: (() -> Void)?
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    @ObservationIgnored var onToggleListen: (() -> Void)?
    @ObservationIgnored var onSay: (() -> Void)?
    @ObservationIgnored var onToggleAuto: (() -> Void)?
}

@MainActor
final class OverlayController {
    static let compactSize = NSSize(width: 520, height: 56)
    static let maxHeight: CGFloat = 600
    static let nudgeStep: CGFloat = 40
    /// Layout passes within this window after an expand/collapse transition are animated.
    private static let transitionWindow: TimeInterval = 0.3

    var onSubmitQuestion: ((String) -> Void)?
    var onSay: (() -> Void)? {
        get { model.onSay }
        set { model.onSay = newValue }
    }
    /// Auto mode was switched from the overlay chip (already saved).
    var onAutoModeChanged: (() -> Void)?
    var onOpenSettings: (() -> Void)? {
        didSet { model.onOpenSettings = onOpenSettings }
    }

    private let settingsStore: SettingsStore
    private let coordinator: AskCoordinator
    private let listen: ListenController
    private let model = OverlayModel()
    private let panel: OverlayPanel
    /// Top-anchored compact frame (x, top edge, width); the panel grows downward from it.
    private var anchor: NSRect
    private var saveTask: Task<Void, Never>?
    private var wasStreaming = false
    private var observers: [NSObjectProtocol] = []

    // Programmatic-move tracking: moves while a frame change of ours is in flight
    // (or landing exactly on the frame we set) are not user drags.
    private var pendingFrameChanges = 0
    private var lastSetFrame: NSRect = .zero

    // Expand/collapse transition tracking (animate only those, not streaming growth).
    private var lastShape: (expanded: Bool, more: Bool, card: Bool) = (false, false, false)
    private var animateUntil: Date = .distantPast

    init(settingsStore: SettingsStore, coordinator: AskCoordinator, listen: ListenController) {
        self.settingsStore = settingsStore
        self.coordinator = coordinator
        self.listen = listen
        let settings = settingsStore.load()
        anchor = Self.restoredAnchor(settings.overlayFrame)
        panel = OverlayPanel(contentRect: anchor)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = CGFloat(settings.overlayOpacity)
        lastSetFrame = panel.frame

        let host = NSHostingView(rootView: OverlayRootView(model: model, coordinator: coordinator, listen: listen))
        // The controller sizes the panel; the hosting view must not impose its own size on it.
        host.sizingOptions = []
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(host)

        model.onSubmit = { [weak self] text in self?.submit(text) }
        model.onCancel = { [weak self] in self?.hide() }
        model.onNewSession = { [weak self] in self?.newSession() }
        model.onToggleListen = { [weak listen] in listen?.toggle() }
        model.autoMode = settings.autoMode
        model.onToggleAuto = { [weak self] in
            guard let self else { return }
            var s = self.settingsStore.load()
            s.autoMode.toggle()
            self.settingsStore.save(s)
            self.model.autoMode = s.autoMode
            self.onAutoModeChanged?()
        }
        panel.onCancel = { [weak self] in self?.hide() }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panelDidMove() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
        observeLayout()
    }

    // MARK: Public API

    func toggle() {
        if !panel.isVisible { show(focus: true) } else if panel.isKeyWindow { hide() } else { focusPanel() }
    }

    /// Menu-bar toggle: opening the menu can take key from the panel, so ignore key state here.
    func toggleVisibility() {
        if panel.isVisible { hide() } else { show(focus: true) }
    }

    private func focusPanel() {
        panel.makeKeyAndOrderFront(nil)
        model.focusToken += 1
    }

    /// `focus: true` (user-triggered only) makes the panel key without activating Glass;
    /// background shows must never steal typing.
    func show(focus: Bool = false) {
        panel.alphaValue = CGFloat(settingsStore.load().overlayOpacity)
        applyLayout(animate: false)
        if focus { focusPanel() } else { panel.orderFrontRegardless() }
        Log.overlay.info("overlay shown")
    }

    /// Applies the saved opacity immediately (Settings slider).
    func applyOpacity() {
        panel.alphaValue = CGFloat(settingsStore.load().overlayOpacity)
    }

    /// Re-reads `autoMode` after Settings changed it, so the chip follows.
    func syncAutoMode() {
        model.autoMode = settingsStore.load().autoMode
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
        anchor = Self.clamped(anchor)
        applyLayout(animate: true)
        scheduleSave()
    }

    /// Center of the panel in screen coordinates.
    var panelCenter: CGPoint { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }

    /// True while the overlay panel is the key window (the user is typing in it).
    var isKey: Bool { panel.isKeyWindow }

    /// The trimmed field text if non-empty, else nil. The field keeps it until `consumeQuestion`.
    func pendingQuestion() -> String? {
        let q = model.question.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? nil : q
    }

    /// Clears the field once `question` is actually sent (unless the user has since typed something else).
    func consumeQuestion(_ question: String?) {
        guard let question, pendingQuestion() == question else { return }
        model.question = ""
    }

    func clearCard() { model.card = nil }

    /// Shows a lightweight "capturing" state (status dot) and clears any card while true.
    func setCapturing(_ on: Bool) {
        if on { model.card = nil }
        model.capturing = on
    }

    /// `reveal: false` leaves a hidden overlay hidden; the card shows when it is next shown.
    func showCard(_ card: StatusCard, focus: Bool = false, reveal: Bool = true) {
        model.card = card
        Log.overlay.info("card: \(card.title, privacy: .public)")
        if !panel.isVisible { if reveal { show(focus: focus) } } else if focus { focusPanel() }
    }

    /// Fresh session; also clears any card so the panel collapses to the bar. While listening,
    /// only the chat resets: the transcript is what the next "what should I say" needs.
    func newSession() {
        model.card = nil
        model.moreExpanded = false
        coordinator.newSession()
        if !listen.isActive { listen.clearTranscript() }
        Log.app.info("new session")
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
            _ = self.model.moreExpanded
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.resetMoreOnNewAnswer()
                self.applyLayout(animate: self.isTransition())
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

    /// True on expand/collapse, More toggle, or card show/hide — and for the layout passes
    /// shortly after (content height settles a pass later) unless streaming. Streaming growth
    /// is not animated.
    private func isTransition() -> Bool {
        let shape = (expanded: isExpanded, more: model.moreExpanded, card: model.card != nil)
        if shape != lastShape {
            lastShape = shape
            animateUntil = Date().addingTimeInterval(Self.transitionWindow)
            return true
        }
        if case .streaming = coordinator.state { return false }
        return Date() < animateUntil
    }

    private var isExpanded: Bool {
        coordinator.state != .idle || model.card != nil || listen.isActive || listen.hasTranscript
    }

    private func targetHeight() -> CGFloat {
        guard isExpanded else { return Self.compactSize.height }
        // Bar + divider + content (the view reports content incl. its padding).
        let h = Self.compactSize.height + 1 + max(model.contentHeight, 40)
        return min(Self.maxHeight, h.rounded(.up))
    }

    private func applyLayout(animate: Bool) {
        let h = targetHeight()
        let frame = Self.clamped(NSRect(x: anchor.minX, y: anchor.maxY - h, width: anchor.width, height: h))
        // Compare against our last target, not panel.frame (which is mid-animation while one runs).
        guard frame != lastSetFrame else { return }
        lastSetFrame = frame
        pendingFrameChanges += 1
        // Always go through the animator so a zero-duration change supersedes one in flight.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = (animate && panel.isVisible) ? 0.18 : 0
            ctx.allowsImplicitAnimation = animate
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.pendingFrameChanges -= 1 }
        }
    }

    // MARK: Moves and screens

    private func panelDidMove() {
        guard pendingFrameChanges == 0, panel.frame.origin != lastSetFrame.origin else { return }
        // A drag (grip or window background): take the new position as the anchor.
        let f = panel.frame
        anchor = Self.clamped(NSRect(x: f.minX, y: f.maxY - Self.compactSize.height,
                                     width: Self.compactSize.width, height: Self.compactSize.height))
        lastSetFrame = f
        scheduleSave()
    }

    private func screensChanged() {
        anchor = Self.clamped(anchor)
        applyLayout(animate: false)
    }

    private static func clamped(_ r: NSRect) -> NSRect {
        clampedFrame(r, visibleFrames: NSScreen.screens.map(\.visibleFrame))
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
        return clamped(rect)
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
