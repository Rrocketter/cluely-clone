import Foundation
import Observation

public enum AnswerState: Equatable {
    case idle
    case streaming(text: String, auto: Bool)
    case done(text: String, auto: Bool)
    case interrupted(text: String)
    case failed(String)
}

@MainActor @Observable
public final class AskCoordinator {
    public private(set) var state: AnswerState = .idle
    public private(set) var session: ChatSession
    /// Partial text of the last ask superseded mid-stream; cleared when the next ask completes
    /// or on `newSession()`.
    public private(set) var interruptedText: String?
    /// When the last user-requested (non-auto) answer finished.
    @ObservationIgnored public private(set) var lastManualDoneAt: Date?

    /// True while a finished user-requested answer is still showing and finished less than `window`
    /// seconds ago (the user is probably reading it).
    public func manualAnswerIsFresh(window: TimeInterval = 20, now: Date = Date()) -> Bool {
        guard case .done(_, auto: false) = state, let t = lastManualDoneAt else { return false }
        return now.timeIntervalSince(t) < window
    }

    static let emptyAnswerMessage = "Claude returned an empty answer — try again or raise Effort in Settings."
    static let cutOffNote = "\n\n_(Answer was cut off.)_"

    @ObservationIgnored private let backend: () -> ModelBackend
    @ObservationIgnored private let settings: () -> Settings
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var currentTask: Task<Void, Never>?

    public init(backend: @escaping () -> ModelBackend, settings: @escaping () -> Settings) {
        self.backend = backend
        self.settings = settings
        self.session = ChatSession(system: PromptBuilder.system(settings: settings()))
    }

    /// Cancels any in-flight request first. The turn is appended to the session only on completion.
    /// With `solveCode`, a reply that rewrites a code problem (see `PromptPreset.solveRouting`) is
    /// hidden and sent to a fresh, history-free solver call whose code is what gets shown.
    public func ask(_ content: [ContentBlock], auto: Bool = false, solveCode: Bool = false) {
        if case .streaming(let partial, _) = state {
            state = .interrupted(text: partial)
            if !partial.isEmpty { interruptedText = partial }
        }
        currentTask?.cancel()
        generation += 1
        let gen = generation

        let s = settings()
        let system = PromptBuilder.system(settings: s)
        if system != session.system { session = ChatSession(system: system) }
        let original = content
        let content = solveCode ? content + [.text(PromptPreset.solveRouting)] : content
        let userMessage = ChatMessage(role: .user, content: content)
        let request = ModelRequest(system: session.system, messages: session.messages + [userMessage], model: s.model, effort: s.effort, workspaceID: s.workspaceID)
        let stream = backend().stream(request)

        currentTask = Task { [weak self] in
            guard let me = self, me.generation == gen else { return }
            me.state = .streaming(text: "", auto: auto)
            do {
                // An ordinary answer is stored with the turn exactly as sent; a solved one with the
                // original ask, since its code didn't answer the routing paragraph.
                var stored = content
                guard var (text, assistant, stopReason) = try await me.consume(stream, gen: gen, onText: { t in
                    me.state = .streaming(text: solveCode ? Self.visible(t) : t, auto: auto)
                }) else { return }

                if solveCode, let (kind, problem) = Self.rewrittenProblem(text) {
                    guard !problem.isEmpty else { me.state = .failed(Self.emptyAnswerMessage); return }
                    let solver = ModelRequest(system: kind.system, messages: [ChatMessage(role: .user, content: [.text(problem)])],
                                              model: s.model, effort: s.effort, workspaceID: s.workspaceID)
                    guard let solved = try await me.consume(me.backend().stream(solver), gen: gen, onText: { t in
                        me.state = .streaming(text: t, auto: auto)
                    }) else { return }
                    (text, stopReason) = (solved.0, solved.2)
                    assistant = ChatMessage(role: .assistant, content: [.text(text)])
                    stored = original
                }

                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    me.state = .failed(Self.emptyAnswerMessage)
                    return
                }
                me.session.appendUser(stored)
                me.session.appendAssistant(assistant)
                me.interruptedText = nil
                let shown = stopReason == "max_tokens" ? text + Self.cutOffNote : text
                if !auto { me.lastManualDoneAt = Date() }
                me.state = .done(text: shown, auto: auto)
            } catch {
                guard me.generation == gen, !Task.isCancelled else { return }
                me.state = .failed(error.localizedDescription)
            }
        }
    }

    /// Reads a stream to completion; nil when superseded or cancelled.
    private func consume(_ stream: AsyncThrowingStream<BackendEvent, Error>, gen: Int,
                         onText: (String) -> Void) async throws -> (String, ChatMessage, String?)? {
        var text = ""
        for try await event in stream {
            guard generation == gen, !Task.isCancelled else { return nil }
            switch event {
            case .textDelta(let d):
                text += d
                onText(text)
            case .completed(let assistant, let stopReason):
                return (text, assistant, stopReason)
            }
        }
        guard generation == gen, !Task.isCancelled else { return nil }
        throw BackendError.stream("The response ended unexpectedly.")
    }

    /// The kind and problem text after the tag, or nil when the reply is an ordinary answer.
    /// A bare `<<SOLVE>>` means code; an unknown kind falls back to a plain question.
    static func rewrittenProblem(_ text: String) -> (SolveKind, String)? {
        let lead = text.drop(while: \.isWhitespace)
        guard lead.hasPrefix(PromptPreset.solveTag) else { return nil }
        var rest = lead.dropFirst(PromptPreset.solveTag.count)
        var kind = SolveKind.code
        let firstLine = rest.prefix { $0 != "\n" }
        if let end = firstLine.range(of: ">>") {
            let tag = firstLine[..<end.lowerBound].drop { $0 == ":" }.trimmingCharacters(in: .whitespaces).lowercased()
            kind = tag.isEmpty ? .code : SolveKind(rawValue: tag) ?? .question
            rest = rest[end.upperBound...]
        }
        return (kind, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What to show of a first-stage reply: nothing while it is (or may become) a rewritten problem.
    static func visible(_ text: String) -> String {
        let lead = text.drop(while: \.isWhitespace)
        if lead.hasPrefix(PromptPreset.solveTag) || PromptPreset.solveTag.hasPrefix(lead) { return "" }
        return text
    }

    /// Fresh session from current settings; cancels anything in flight.
    public func newSession() {
        currentTask?.cancel()
        generation += 1
        session = ChatSession(system: PromptBuilder.system(settings: settings()))
        state = .idle
        interruptedText = nil
    }

    /// Clears a failed answer back to idle; the session is untouched.
    public func dismissError() {
        if case .failed = state { state = .idle }
    }
}
