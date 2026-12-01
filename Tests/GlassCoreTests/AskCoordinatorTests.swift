import Testing
import Foundation
@testable import GlassCore

/// Each `stream` call hands out the next pre-made stream; the test drives its continuation.
final class FakeBackend: ModelBackend, @unchecked Sendable {
    typealias Cont = AsyncThrowingStream<BackendEvent, Error>.Continuation
    private let lock = NSLock()
    private var streams: [AsyncThrowingStream<BackendEvent, Error>] = []
    let conts: [Cont]
    private var _requests: [ModelRequest] = []
    var requests: [ModelRequest] { lock.withLock { _requests } }

    init(streams n: Int) {
        var cs: [Cont] = []
        var ss: [AsyncThrowingStream<BackendEvent, Error>] = []
        for _ in 0..<n {
            var c: Cont!
            let s = AsyncThrowingStream<BackendEvent, Error> { c = $0 }
            ss.append(s); cs.append(c)
        }
        streams = ss
        conts = cs
    }

    func stream(_ r: ModelRequest) -> AsyncThrowingStream<BackendEvent, Error> {
        lock.withLock { _requests.append(r); return streams.removeFirst() }
    }
}

final class SettingsBox: @unchecked Sendable {
    var value: Settings
    init(_ s: Settings) { value = s }
}

func assistantMsg(_ t: String) -> ChatMessage { ChatMessage(role: .assistant, content: [.text(t)]) }

@MainActor
func waitUntil(_ cond: () -> Bool) async {
    for _ in 0..<100_000 where !cond() { await Task.yield() }
}

@MainActor
struct AskCoordinatorTests {
    @Test func manualAnswerFreshnessWindow() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        #expect(!c.manualAnswerIsFresh())
        c.ask([.text("q")])
        fake.conts[0].yield(.textDelta("A"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("A")))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.manualAnswerIsFresh())
        #expect(!c.manualAnswerIsFresh(now: Date().addingTimeInterval(21)))
        c.ask([.text("q2")], auto: true)
        fake.conts[1].yield(.textDelta("B"))
        fake.conts[1].yield(.completed(assistant: assistantMsg("B")))
        fake.conts[1].finish()
        await c.currentTask?.value
        #expect(!c.manualAnswerIsFresh()) // the shown answer is an auto one now
    }

    @Test func deltasAccumulateThenDone() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        #expect(c.state == .idle)
        c.ask([.text("q")], auto: true)
        fake.conts[0].yield(.textDelta("Hel"))
        await waitUntil { c.state == .streaming(text: "Hel", auto: true) }
        #expect(c.state == .streaming(text: "Hel", auto: true))
        fake.conts[0].yield(.textDelta("lo"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("Hello")))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "Hello", auto: true))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("q")]), assistantMsg("Hello")])
        let req = fake.requests[0]
        #expect(req.system == c.session.system)
        #expect(req.messages == [ChatMessage(role: .user, content: [.text("q")])])
        #expect(req.model == Settings().model)
    }

    @Test func secondAskInterruptsFirst() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("one")])
        fake.conts[0].yield(.textDelta("part"))
        await waitUntil { c.state == .streaming(text: "part", auto: false) }
        let first = c.currentTask
        c.ask([.text("two")])
        #expect(c.state == .interrupted(text: "part"))
        await first?.value
        // a stale first stream yielding late must not touch state or session
        fake.conts[0].yield(.textDelta("late"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("stale")))
        fake.conts[1].yield(.textDelta("B"))
        await waitUntil { c.state == .streaming(text: "B", auto: false) }
        fake.conts[1].yield(.completed(assistant: assistantMsg("B")))
        fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "B", auto: false))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("two")]), assistantMsg("B")])
        #expect(fake.requests[1].messages == [ChatMessage(role: .user, content: [.text("two")])])
    }

    @Test func backendErrorFails() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].finish(throwing: BackendError.missingAPIKey)
        await c.currentTask?.value
        #expect(c.state == .failed(BackendError.missingAPIKey.localizedDescription))
        #expect(c.session.messages.isEmpty)
    }

    @Test func urlErrorFails() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        let e = URLError(.notConnectedToInternet)
        fake.conts[0].finish(throwing: e)
        await c.currentTask?.value
        #expect(c.state == .failed(e.localizedDescription))
    }

    @Test func presetChangeStartsNewSession() async {
        var s = Settings()
        s.selectedPreset = .interview
        let box = SettingsBox(s)
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { box.value })
        c.ask([.text("a")])
        fake.conts[0].yield(.textDelta("A"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("A"))); fake.conts[0].finish()
        await c.currentTask?.value
        c.ask([.text("b")])
        fake.conts[1].yield(.textDelta("B"))
        fake.conts[1].yield(.completed(assistant: assistantMsg("B"))); fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.session.messages.count == 4)
        #expect(fake.requests[1].messages.count == 3)
        let oldSystem = c.session.system

        box.value.selectedPreset = .meeting
        c.ask([.text("c")])
        fake.conts[2].yield(.textDelta("C"))
        fake.conts[2].yield(.completed(assistant: assistantMsg("C"))); fake.conts[2].finish()
        await c.currentTask?.value
        #expect(c.session.system != oldSystem)
        #expect(c.session.system == PromptBuilder.system(settings: box.value))
        #expect(c.session.messages.count == 2)
        #expect(fake.requests[2].messages.count == 1)
        #expect(fake.requests[2].system == c.session.system)
    }

    @Test func newSessionResets() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].yield(.textDelta("x"))
        await waitUntil { c.state == .streaming(text: "x", auto: false) }
        let t = c.currentTask
        c.newSession()
        #expect(c.state == .idle)
        await t?.value
        fake.conts[0].yield(.completed(assistant: assistantMsg("x")))
        #expect(c.state == .idle)
        #expect(c.session.messages.isEmpty)
    }

    @Test func supersededPartialKeptAsInterruptedTextUntilNextDone() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        #expect(c.interruptedText == nil)
        c.ask([.text("one")])
        fake.conts[0].yield(.textDelta("part"))
        await waitUntil { c.state == .streaming(text: "part", auto: false) }
        c.ask([.text("two")])
        #expect(c.interruptedText == "part")
        fake.conts[1].yield(.textDelta("B"))
        await waitUntil { c.state == .streaming(text: "B", auto: false) }
        #expect(c.interruptedText == "part")
        fake.conts[1].yield(.completed(assistant: assistantMsg("B"))); fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "B", auto: false))
        #expect(c.interruptedText == nil)
    }

    @Test func newSessionClearsInterruptedText() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("one")])
        fake.conts[0].yield(.textDelta("part"))
        await waitUntil { c.state == .streaming(text: "part", auto: false) }
        c.ask([.text("two")])
        #expect(c.interruptedText == "part")
        c.newSession()
        #expect(c.interruptedText == nil)
    }

    @Test func dismissErrorReturnsToIdleKeepingSession() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("a")])
        fake.conts[0].yield(.textDelta("A"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("A"))); fake.conts[0].finish()
        await c.currentTask?.value
        c.dismissError() // not failed: no-op
        #expect(c.state == .done(text: "A", auto: false))
        c.ask([.text("b")])
        fake.conts[1].finish(throwing: BackendError.stream("boom"))
        await c.currentTask?.value
        #expect(c.state == .failed("boom"))
        let before = c.session.messages
        c.dismissError()
        #expect(c.state == .idle)
        #expect(c.session.messages == before)
        #expect(c.session.messages.count == 2)
    }

    @Test func emptyAnswerFailsAndIsNotAppended() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].yield(.completed(assistant: ChatMessage(role: .assistant, content: [])))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .failed("Claude returned an empty answer — try again or raise Effort in Settings."))
        #expect(c.session.messages.isEmpty)
    }

    @Test func maxTokensNotesCutOffInDisplayOnly() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].yield(.textDelta("Half"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("Half"), stopReason: "max_tokens"))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "Half\n\n_(Answer was cut off.)_", auto: false))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("q")]), assistantMsg("Half")])
    }
}

@MainActor
struct SolveCodeTests {
    @Test func codeProblemIsRewrittenThenSolvedByAFreshCall() async {
        // Router + two candidates; identical candidates need no review.
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        c.ask([.text("q")], solveCode: true)
        fake.conts[0].yield(.textDelta("<<SOL"))
        fake.conts[0].yield(.textDelta("VE>>\nTwo Sum: return indices."))
        fake.conts[0].yield(.completed(assistant: assistantMsg("<<SOLVE>>\nTwo Sum: return indices.")))
        fake.conts[0].finish()
        await waitUntil { fake.requests.count == 3 }
        #expect(c.state == .streaming(text: "", auto: false))

        let first = fake.requests[0]
        #expect(first.messages == [ChatMessage(role: .user, content: [.text("q"), .text(PromptPreset.solveRouting)])])
        let second = fake.requests[1]
        #expect(second.system == SolveKind.code.system)
        #expect(second.messages == [ChatMessage(role: .user, content: [.text("Two Sum: return indices.")])])
        #expect(second.model == Settings().model)
        #expect(fake.requests[2].messages == second.messages)
        #expect(fake.requests[2].system == second.system)

        for i in 1...2 {
            fake.conts[i].yield(.textDelta("```py\nx\n```"))
            fake.conts[i].yield(.completed(assistant: assistantMsg("```py\nx\n```")))
            fake.conts[i].finish()
        }
        await c.currentTask?.value
        #expect(fake.requests.count == 3)
        #expect(c.state == .done(text: "```py\nx\n```", auto: false))
        // The routing paragraph was sent but isn't kept: history shows the ask answered by the code.
        #expect(c.session.messages == [
            ChatMessage(role: .user, content: [.text("q")]),
            assistantMsg("```py\nx\n```"),
        ])
    }

    @Test func markerIsNeverShownWhileUndecided() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")], solveCode: true)
        fake.conts[0].yield(.textDelta("\n<<SO"))
        for _ in 0..<1000 { await Task.yield() }
        #expect(c.state == .streaming(text: "", auto: false))
    }

    @Test func nonCodeAnswerStreamsNormallyWithOneCall() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")], solveCode: true)
        fake.conts[0].yield(.textDelta("Hel"))
        await waitUntil { c.state == .streaming(text: "Hel", auto: false) }
        fake.conts[0].yield(.textDelta("lo"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("Hello")))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "Hello", auto: false))
        #expect(fake.requests.count == 1)
        // An ordinary answer keeps the user turn exactly as sent (its replayed thinking matches it).
        #expect(c.session.messages == [
            ChatMessage(role: .user, content: [.text("q"), .text(PromptPreset.solveRouting)]),
            assistantMsg("Hello"),
        ])
    }

    @Test func emptyRewrittenProblemFails() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")], solveCode: true)
        fake.conts[0].yield(.textDelta("<<SOLVE>>  \n"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("<<SOLVE>>")))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .failed(AskCoordinator.emptyAnswerMessage))
        #expect(fake.requests.count == 1)
        #expect(c.session.messages.isEmpty)
    }

    @Test func mcqAndReviewUseTheirOwnSolverPrompt() async {
        for kind in [SolveKind.mcq, .review, .question] {
            let fake = FakeBackend(streams: 2)
            let c = AskCoordinator(backend: { fake }, settings: { Settings() })
            c.ask([.text("q")], solveCode: true)
            fake.conts[0].yield(.textDelta("<<SOLVE:\(kind.rawValue)>>\nWhich is O(1)? A) x B) y"))
            fake.conts[0].yield(.completed(assistant: assistantMsg("ignored")))
            fake.conts[0].finish()
            await waitUntil { fake.requests.count == 2 }
            #expect(fake.requests[1].system == kind.system)
            #expect(fake.requests[1].messages == [ChatMessage(role: .user, content: [.text("Which is O(1)? A) x B) y")])])
            fake.conts[1].yield(.textDelta("**B) y**"))
            fake.conts[1].yield(.completed(assistant: assistantMsg("**B) y**")))
            fake.conts[1].finish()
            await c.currentTask?.value
            #expect(c.state == .done(text: "**B) y**", auto: false))
        }
    }

    @Test func tagParsing() {
        #expect(AskCoordinator.rewrittenProblem("Hello") == nil)
        #expect(AskCoordinator.rewrittenProblem("<<SOLVE>> P")! == (.code, "P"))
        #expect(AskCoordinator.rewrittenProblem("  <<SOLVE:MCQ>>\nP")! == (.mcq, "P"))
        #expect(AskCoordinator.rewrittenProblem("<<SOLVE:poem>>\nP")! == (.question, "P"))
        // a ">>" in the problem body is not mistaken for the tag's end
        #expect(AskCoordinator.rewrittenProblem("<<SOLVE\nx >> 1")! == (.code, "x >> 1"))
        #expect(AskCoordinator.visible("<<SOLVE:re") == "")
        #expect(AskCoordinator.visible("<<") == "")
        #expect(AskCoordinator.visible("<b>") == "<b>")
    }

    @Test func routingNamesEveryKind() {
        for kind in SolveKind.allCases {
            #expect(PromptPreset.solveRouting.contains("<<SOLVE:\(kind.rawValue)>>"))
        }
    }

    @Test func secondStageErrorFails() async {
        // Both code candidates fail.
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        c.ask([.text("q")], solveCode: true)
        fake.conts[0].yield(.textDelta("<<SOLVE>> P"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("<<SOLVE>> P")))
        fake.conts[0].finish()
        await waitUntil { fake.requests.count == 3 }
        fake.conts[1].finish(throwing: BackendError.stream("Overloaded"))
        fake.conts[2].finish(throwing: BackendError.stream("Overloaded"))
        await c.currentTask?.value
        #expect(c.state == .failed("Overloaded"))
        #expect(c.session.messages.isEmpty)
    }
}
