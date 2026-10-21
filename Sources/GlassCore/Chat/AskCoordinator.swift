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
    public func ask(_ content: [ContentBlock], auto: Bool = false) {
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
        let userMessage = ChatMessage(role: .user, content: content)
        let request = ModelRequest(system: session.system, messages: session.messages + [userMessage], model: s.model, effort: s.effort, workspaceID: s.workspaceID)
        let stream = backend().stream(request)

        currentTask = Task { [weak self] in
            var text = ""
            guard let me = self, me.generation == gen else { return }
            me.state = .streaming(text: "", auto: auto)
            do {
                for try await event in stream {
                    guard let self, self.generation == gen, !Task.isCancelled else { return }
                    switch event {
                    case .textDelta(let d):
                        text += d
                        self.state = .streaming(text: text, auto: auto)
                    case .completed(let assistant, let stopReason):
                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.state = .failed(Self.emptyAnswerMessage)
                            return
                        }
                        self.session.appendUser(content)
                        self.session.appendAssistant(assistant)
                        self.interruptedText = nil
                        let shown = stopReason == "max_tokens" ? text + Self.cutOffNote : text
                        self.state = .done(text: shown, auto: auto)
                        return
                    }
                }
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                self.state = .failed("The response ended unexpectedly.")
            } catch {
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                self.state = .failed(error.localizedDescription)
            }
        }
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
