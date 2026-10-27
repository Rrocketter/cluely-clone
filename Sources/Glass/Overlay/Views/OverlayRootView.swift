import AppKit
import SwiftUI
import GlassCore

struct OverlayRootView: View {
    @Bindable var model: OverlayModel
    var coordinator: AskCoordinator
    var listen: ListenController
    @FocusState private var fieldFocused: Bool

    private static let topID = "overlay-top"
    private static let bottomID = "overlay-bottom"

    /// While an answer (or its error) shows, it sits above a 2-line transcript and the view stays
    /// on its top, so live speech can't push it out of view.
    private var answerShowing: Bool { coordinator.state != .idle }

    private var isExpanded: Bool {
        coordinator.state != .idle || model.card != nil || listen.isActive || listen.hasTranscript
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if isExpanded {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id(Self.topID)
                            content
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.contentHeight = $0 }
                            Color.clear.frame(height: 0).id(Self.bottomID)
                        }
                    }
                    .scrollIndicators(.automatic)
                    // Jump to the answer's top when one appears or a new one starts; never follow its end.
                    .onChange(of: coordinator.state) { old, state in
                        let starting = if case .streaming(let text, _) = state { text.isEmpty } else { false }
                        if state != .idle, old == .idle || starting { proxy.scrollTo(Self.topID, anchor: .top) }
                    }
                    // Follow the live transcript while no answer is showing.
                    .onChange(of: listen.transcript.lines.last) { _, _ in
                        if coordinator.state == .idle { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 10) {
            DragHandle()
                .frame(width: 14, height: 28)
                .help("Drag to move")
            TextField("Ask about your screen…", text: $model.question)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($fieldFocused)
                .onChange(of: model.focusToken) { _, _ in fieldFocused = true }
                .onSubmit {
                    // The field is cleared only once the ask is sent (failure cards keep the text).
                    model.onSubmit?(model.question)
                }
                .onExitCommand { model.onCancel?() }
            Button { model.onSay?() } label: {
                Image(systemName: "text.bubble")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help("What should I say (⌘⇧Return)")
            Button { model.onToggleAuto?() } label: {
                Text("Auto")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(model.autoMode ? Color.white : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(model.autoMode ? Color.accentColor : Color.secondary.opacity(0.2)))
            }
            .buttonStyle(.plain)
            .help(model.autoMode ? "Auto mode on: answers questions it hears" : "Auto mode off")
            Button { model.onToggleListen?() } label: {
                Image(systemName: listen.isActive ? "mic.fill" : "mic")
                    .foregroundStyle(listen.isActive ? Color.red : Color.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(listen.phase == .stopping)
            .help(listen.isActive ? "Stop listening" : "Start listening")
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .help(statusHelp)
        }
        .padding(.horizontal, 14)
        .frame(height: OverlayController.compactSize.height)
    }

    private var statusColor: Color {
        if model.capturing { return .blue }
        if model.card != nil { return .orange }
        switch coordinator.state {
        case .idle: return .gray
        case .streaming: return .blue
        case .done, .interrupted: return .green
        case .failed: return .red
        }
    }

    private var statusHelp: String {
        if model.capturing { return "Capturing…" }
        return switch coordinator.state {
        case .idle: "Idle"
        case .streaming: "Answering…"
        case .done: "Done"
        case .interrupted: "Interrupted"
        case .failed: "Error"
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let card = model.card {
                StatusCardView(card: card, onDismiss: { model.card = nil })
            }
            if answerShowing { answer }
            if listen.isActive || listen.hasTranscript {
                TranscriptView(listen: listen, maxLines: TranscriptDisplay.lineCount(answerShowing: answerShowing))
            }
            if !answerShowing { answer }
            // Hidden while listening: clicking it mid-call would only reset the chat anyway.
            if coordinator.session.turnCount >= 20, !listen.isActive {
                HStack(spacing: 8) {
                    Text("Long session — start fresh?")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("New session") { model.onNewSession?() }
                        .controlSize(.small)
                }
            }
        }
    }

    /// The interrupted partial (if any) and the current answer or its error. No wrapper stack:
    /// the rows join `content`'s VStack, so an idle (empty) answer adds no spacing.
    @ViewBuilder private var answer: some View {
        if let partial = coordinator.interruptedText {
            InterruptedAnswerView(text: partial).id(partial)
        }
        switch coordinator.state {
        case .idle:
            EmptyView()
        case .streaming(let text, let auto):
            AnswerView(text: text, auto: auto, interrupted: false, streaming: true, moreExpanded: $model.moreExpanded)
        case .done(let text, let auto):
            AnswerView(text: text, auto: auto, interrupted: false, streaming: false, moreExpanded: $model.moreExpanded)
        case .interrupted(let text) where coordinator.interruptedText != text:
            AnswerView(text: text, auto: false, interrupted: true, streaming: false, moreExpanded: $model.moreExpanded)
        case .interrupted:
            EmptyView() // already shown above as the interrupted partial
        case .failed(let message):
            let needsKey = message.localizedCaseInsensitiveContains("API key")
            StatusCardView(card: StatusCard(
                title: "Request failed", message: message,
                actionTitle: needsKey ? "Open Settings" : nil,
                action: needsKey ? { model.onOpenSettings?() } : nil
            ), onDismiss: { coordinator.dismissError() })
        }
    }
}

/// A grip that moves the window (the controller picks the move up via didMoveNotification).
private struct DragHandle: NSViewRepresentable {
    final class HandleView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.secondaryLabelColor.setFill()
            for row in 0..<3 {
                for col in 0..<2 {
                    let r = NSRect(x: bounds.midX - 4 + CGFloat(col) * 6, y: bounds.midY - 6 + CGFloat(row) * 5, width: 2.5, height: 2.5)
                    NSBezierPath(ovalIn: r).fill()
                }
            }
        }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    func makeNSView(context: Context) -> HandleView { HandleView() }

    func updateNSView(_ nsView: HandleView, context: Context) {}
}
