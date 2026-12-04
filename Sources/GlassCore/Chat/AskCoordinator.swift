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
    @ObservationIgnored private let syntaxChecker: SyntaxChecker
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var currentTask: Task<Void, Never>?
    /// How the last two-candidate code answer was chosen.
    @ObservationIgnored public private(set) var lastSelection: SelectionReport?

    public init(backend: @escaping () -> ModelBackend, settings: @escaping () -> Settings,
                syntaxChecker: SyntaxChecker = ProcessSyntaxChecker()) {
        self.backend = backend
        self.settings = settings
        self.syntaxChecker = syntaxChecker
        self.session = ChatSession(system: PromptBuilder.system(settings: settings()))
    }

    /// Cancels any in-flight request first. The turn is appended to the session only on completion.
    /// With `solveCode`, a reply that rewrites a code problem (see `PromptPreset.solveRouting`) is
    /// hidden and sent to a fresh, history-free solver call whose code is what gets shown.
    /// `twoCandidates: false` keeps a code problem to one streamed solver call (faster, used while listening).
    public func ask(_ content: [ContentBlock], auto: Bool = false, solveCode: Bool = false, twoCandidates: Bool = true) {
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
                    if kind == .code, twoCandidates {
                        // Two independent candidates; nothing is shown until one is selected.
                        guard let chosen = try await me.solveWithTwoCandidates(solver, problem: problem, gen: gen) else { return }
                        (text, stopReason) = (chosen.text, chosen.stopReason)
                    } else {
                        guard let solved = try await me.consume(me.backend().stream(solver), gen: gen, onText: { t in
                            me.state = .streaming(text: t, auto: auto)
                        }) else { return }
                        (text, stopReason) = (solved.0, solved.2)
                    }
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

    private enum CandidateOutcome {
        case finished(SolutionCandidate)
        case failed(Error)
        case superseded
    }

    /// Never throws, so one failed candidate doesn't cancel the other.
    private func collect(_ stream: AsyncThrowingStream<BackendEvent, Error>, index: Int, gen: Int) async -> CandidateOutcome {
        do {
            guard let (text, _, stopReason) = try await consume(stream, gen: gen, onText: { _ in }) else { return .superseded }
            return .finished(SolutionCandidate(index: index, text: text, stopReason: stopReason))
        } catch {
            return .failed(error)
        }
    }

    /// Generates two candidates in parallel from the same history-free request, checks both, and
    /// returns the stronger one. A review call runs only when the checks can't separate them.
    /// nil when superseded or cancelled; throws when neither candidate produced an answer.
    private func solveWithTwoCandidates(_ request: ModelRequest, problem: String, gen: Int) async throws -> SolutionCandidate? {
        // Created in order so candidate 0 is always the first request.
        let s0 = backend().stream(request)
        let s1 = backend().stream(request)
        async let o0 = collect(s0, index: 0, gen: gen)
        async let o1 = collect(s1, index: 1, gen: gen)
        let outcomes = await [o0, o1]
        guard generation == gen, !Task.isCancelled else { return nil }

        var candidates: [SolutionCandidate] = []
        var firstError: Error?
        for outcome in outcomes {
            switch outcome {
            case .finished(let c): candidates.append(c)
            case .failed(let e): firstError = firstError ?? e
            case .superseded: return nil
            }
        }
        if candidates.isEmpty { throw firstError ?? BackendError.stream("The response ended unexpectedly.") }

        var evals: [CandidateEvaluation] = []
        for c in candidates { evals.append(await CandidateSelector.evaluate(c, checker: syntaxChecker)) }
        guard generation == gen, !Task.isCancelled else { return nil }

        var report = SelectionReport(selectedIndex: -1, evaluations: evals, usedReview: false, reviewVerdict: nil)
        let byIndex = Dictionary(uniqueKeysWithValues: candidates.map { ($0.index, $0) })
        switch CandidateSelector.decide(evals) {
        case .none:
            // Every finished candidate was empty; the caller reports the empty answer.
            report.selectedIndex = candidates[0].index
        case .pick(let i):
            report.selectedIndex = i
        case .review(let a, let b):
            let ea = evals.first { $0.candidate.index == a }!, eb = evals.first { $0.candidate.index == b }!
            let (shownA, shownB) = CandidateSelector.reviewOrder(ea, eb)
            report.usedReview = true
            // A tie, an unclear verdict or a failed review falls to the neutral tie-break.
            report.selectedIndex = CandidateSelector.tieBreak(ea, eb)
            let review = ModelRequest(
                system: CandidateSelector.reviewSystem,
                messages: [ChatMessage(role: .user, content: [.text(CandidateSelector.reviewPrompt(
                    problem: problem, a: shownA.candidate.text, b: shownB.candidate.text))])],
                model: request.model, effort: .low, maxTokens: 4000, workspaceID: request.workspaceID)
            do {
                guard let (verdictText, _, _) = try await consume(backend().stream(review), gen: gen, onText: { _ in }) else { return nil }
                if let verdict = CandidateSelector.parseVerdict(verdictText) {
                    report.reviewVerdict = verdict
                    if verdict == "A" { report.selectedIndex = shownA.candidate.index }
                    if verdict == "B" { report.selectedIndex = shownB.candidate.index }
                }
            } catch {
                guard generation == gen, !Task.isCancelled else { return nil }
            }
        }
        lastSelection = report
        return byIndex[report.selectedIndex]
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
