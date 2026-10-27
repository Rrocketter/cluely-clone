import AppKit

/// Invisible-to-capture, non-activating floating panel. See spec "Overlay panel".
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Called when Escape reaches the panel (not consumed by a focused control).
    var onCancel: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Must be set before the window is ever ordered front.
        sharingType = .none
        // If this doesn't sit over fullscreen apps, fall back to .screenSaver.
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        // Clicks on buttons (mic, copy, dismiss, ...) don't make the panel key, so they never take
        // typing from the app in front. Text fields still do (needsPanelToBecomeKey), and
        // makeKeyAndOrderFront (Cmd-Shift-Space, menu Show) is unaffected.
        becomesKeyOnlyIfNeeded = true
        canHide = false // survives NSApp.hide when Settings closes
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true

        let effect = NSVisualEffectView(frame: contentRect)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        contentView = effect
    }

    override func becomeKey() {
        super.becomeKey()
        Log.overlay.info("panel became key")
    }

    override func resignKey() {
        super.resignKey()
        Log.overlay.info("panel resigned key")
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
