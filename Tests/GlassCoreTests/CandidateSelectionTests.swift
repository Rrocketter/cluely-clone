import Testing
import Foundation
@testable import GlassCore

/// Returns `.invalid` for code containing any of `invalidMarkers`, `.valid` otherwise.
struct FakeSyntaxChecker: SyntaxChecker {
    var invalidMarkers: [String] = []
    var result: SyntaxCheck = .valid
    func check(code: String, language: String?) async -> SyntaxCheck {
        invalidMarkers.contains { code.contains($0) } ? .invalid("bad syntax") : result
    }
}

let SOLUTION_ONE = "```python\ndef two_sum(nums, target):\n    return [0, 1]\n```\nTime: O(1), Space: O(1)"
let SOLUTION_TWO = "```python\ndef two_sum(nums, target):\n    seen = {}\n    for i, n in enumerate(nums):\n        if target - n in seen:\n            return [seen[target - n], i]\n        seen[n] = i\n```\nTime: O(n), Space: O(n)"

extension FakeBackend {
    func reply(_ i: Int, _ text: String, stopReason: String? = nil) {
        conts[i].yield(.textDelta(text))
        conts[i].yield(.completed(assistant: assistantMsg(text), stopReason: stopReason))
        conts[i].finish()
    }
}

/// Routes a code problem; afterwards requests 1 and 2 are the candidates, 3 the review.
@MainActor
func askCode(_ c: AskCoordinator, _ fake: FakeBackend, problem: String = "Two Sum") async {
    c.ask([.text("q")], solveCode: true)
    fake.reply(0, "<<SOLVE:code>>\n\(problem)")
    await waitUntil { fake.requests.count == 3 }
}

@MainActor
struct TwoCandidatePipelineTests {
    @Test func bothCandidatesAreIndependentRequestsForTheSameProblem() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake, problem: "Problem P")
        for r in fake.requests[1...2] {
            #expect(r.system == SolveKind.code.system)
            #expect(r.messages == [ChatMessage(role: .user, content: [.text("Problem P")])]) // no shared history
        }
        fake.reply(1, SOLUTION_ONE); fake.reply(2, SOLUTION_ONE)
        await c.currentTask?.value
    }

    @Test func nothingIsShownUntilSelection() async {
        let fake = FakeBackend(streams: 4)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, SOLUTION_ONE)
        let head = String(SOLUTION_TWO.prefix(20))
        fake.conts[2].yield(.textDelta(head))
        for _ in 0..<1000 { await Task.yield() }
        #expect(c.state == .streaming(text: "", auto: false))
        fake.reply(2, String(SOLUTION_TWO.dropFirst(20)))
        await waitUntil { fake.requests.count == 4 }
        #expect(c.state == .streaming(text: "", auto: false))
        fake.reply(3, "B")
        await c.currentTask?.value
        #expect(c.state == .done(text: SOLUTION_TWO, auto: false))
    }

    @Test func reviewerChoosesBetweenDifferingValidCandidates() async {
        for (verdict, expected) in [("B\nLinear time.", SOLUTION_TWO), ("**A**", SOLUTION_ONE)] {
            let fake = FakeBackend(streams: 4)
            let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
            await askCode(c, fake)
            fake.reply(1, SOLUTION_ONE); fake.reply(2, SOLUTION_TWO)
            await waitUntil { fake.requests.count == 4 }
            let review = fake.requests[3]
            #expect(review.system == CandidateSelector.reviewSystem)
            #expect(review.messages == [ChatMessage(role: .user, content: [.text(
                CandidateSelector.reviewPrompt(problem: "Two Sum", a: SOLUTION_ONE, b: SOLUTION_TWO))])])
            fake.reply(3, verdict)
            await c.currentTask?.value
            #expect(c.state == .done(text: expected, auto: false))
            #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("q")]), assistantMsg(expected)])
            #expect(c.lastSelection?.usedReview == true)
        }
    }

    @Test func syntaxErrorDecidesWithoutReview() async {
        let fake = FakeBackend(streams: 3)
        let checker = FakeSyntaxChecker(invalidMarkers: ["return [0, 1]"])
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: checker)
        await askCode(c, fake)
        fake.reply(1, SOLUTION_ONE); fake.reply(2, SOLUTION_TWO)
        await c.currentTask?.value
        #expect(c.state == .done(text: SOLUTION_TWO, auto: false))
        #expect(fake.requests.count == 3)
        #expect(c.lastSelection?.usedReview == false)
    }

    @Test func identicalCandidatesSkipReviewAndKeepTheFirst() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        // Same code, different whitespace and complexity line.
        fake.reply(1, SOLUTION_ONE)
        fake.reply(2, SOLUTION_ONE.replacingOccurrences(of: "    return", with: "  return") + " ")
        await c.currentTask?.value
        #expect(c.state == .done(text: SOLUTION_ONE, auto: false))
        #expect(c.lastSelection?.selectedIndex == 0)
        #expect(fake.requests.count == 3)
    }

    @Test func oneFailedCandidateUsesTheOther() async {
        for failing in [1, 2] {
            let fake = FakeBackend(streams: 3)
            let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
            await askCode(c, fake)
            let other = failing == 1 ? 2 : 1
            let otherText = other == 1 ? SOLUTION_ONE : SOLUTION_TWO
            fake.conts[failing].finish(throwing: BackendError.stream("Overloaded"))
            fake.reply(other, otherText)
            await c.currentTask?.value
            #expect(c.state == .done(text: otherText, auto: false))
            #expect(fake.requests.count == 3)
        }
    }

    @Test func incompleteCandidateIsNotSelected() async {
        // Candidate two is cut off and candidate one has an unclosed fence: neither may win over
        // a complete one, and a truncated candidate must never be shown as if it were whole.
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, SOLUTION_ONE)
        fake.reply(2, SOLUTION_TWO, stopReason: "max_tokens")
        await c.currentTask?.value
        #expect(c.state == .done(text: SOLUTION_ONE, auto: false))

        let fake2 = FakeBackend(streams: 3)
        let c2 = AskCoordinator(backend: { fake2 }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c2, fake2)
        fake2.reply(1, "```python\ndef two_sum(nums, target):")
        fake2.reply(2, SOLUTION_TWO)
        await c2.currentTask?.value
        #expect(c2.state == .done(text: SOLUTION_TWO, auto: false))
    }

    @Test func streamEndingWithoutCompletionCountsAsFailed() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.conts[1].yield(.textDelta(SOLUTION_ONE))
        fake.conts[1].finish() // no .completed event
        fake.reply(2, SOLUTION_TWO)
        await c.currentTask?.value
        #expect(c.state == .done(text: SOLUTION_TWO, auto: false))
    }

    @Test func bothCutOffShowsFirstWithCutOffNote() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, "```python\nhalf", stopReason: "max_tokens")
        fake.reply(2, "```python\nother", stopReason: "max_tokens")
        await c.currentTask?.value
        #expect(c.state == .done(text: "```python\nhalf" + AskCoordinator.cutOffNote, auto: false))
    }

    @Test func bothEmptyFails() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, ""); fake.reply(2, "  ")
        await c.currentTask?.value
        #expect(c.state == .failed(AskCoordinator.emptyAnswerMessage))
        #expect(c.session.messages.isEmpty)
    }

    /// Runs one code ask with candidates generated in `order` and the reviewer replying `verdict`
    /// (nil = review call fails). Returns the shown text and the review request's prompt.
    func runReview(_ order: [String], verdict: String?) async -> (shown: AnswerState, reviewPrompt: [ChatMessage], selection: SelectionReport?) {
        let fake = FakeBackend(streams: 4)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, order[0]); fake.reply(2, order[1])
        await waitUntil { fake.requests.count == 4 }
        if let verdict { fake.reply(3, verdict) } else { fake.conts[3].finish(throwing: BackendError.stream("x")) }
        await c.currentTask?.value
        return (c.state, fake.requests[3].messages, c.lastSelection)
    }

    @Test func reviewerFailureOrUnclearVerdictUsesNeutralTieBreak() async {
        // Neither generation slot wins by default: the simpler (shorter) code does, in either order.
        for order in [[SOLUTION_ONE, SOLUTION_TWO], [SOLUTION_TWO, SOLUTION_ONE]] {
            for bad in [nil, "Both are fine."] as [String?] {
                let r = await runReview(order, verdict: bad)
                #expect(r.shown == .done(text: SOLUTION_ONE, auto: false))
                #expect(r.selection?.reviewVerdict == nil)
            }
        }
    }

    @Test func tieVerdictIsNeutralInEitherOrder() async {
        for order in [[SOLUTION_ONE, SOLUTION_TWO], [SOLUTION_TWO, SOLUTION_ONE]] {
            let r = await runReview(order, verdict: "TIE\nSame approach and complexity.")
            #expect(r.selection?.reviewVerdict == "TIE")
            #expect(r.shown == .done(text: SOLUTION_ONE, auto: false)) // shorter code
        }
        // The tie-break follows content, not slot: make the second-generated candidate the shorter one.
        let short = "```python\ndef f(): pass\n```\nO(1)"
        let r = await runReview([SOLUTION_TWO, short], verdict: "TIE")
        #expect(r.shown == .done(text: short, auto: false))
        #expect(r.selection?.selectedIndex == 1)
    }

    @Test func reversedGenerationOrderGivesTheSameReviewAndResult() async {
        // The reviewer sees the same prompt whichever candidate finished generating first,
        // so any first-slot bias can't track generation order.
        for verdict in ["A", "B"] {
            let fwd = await runReview([SOLUTION_ONE, SOLUTION_TWO], verdict: verdict)
            let rev = await runReview([SOLUTION_TWO, SOLUTION_ONE], verdict: verdict)
            #expect(fwd.reviewPrompt == rev.reviewPrompt)
            #expect(fwd.shown == rev.shown)
            #expect(fwd.selection?.selectedIndex != rev.selection?.selectedIndex) // same text, different slot
        }
    }

    @Test func newAskDuringCandidatesNeverMixesAnswers() async {
        let fake = FakeBackend(streams: 6)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake, problem: "Problem A")
        fake.reply(1, SOLUTION_ONE) // A's first candidate done, second still running
        let taskA = c.currentTask

        c.ask([.text("q2")], solveCode: true)
        await taskA?.value
        // A's late candidate must not leak into B.
        fake.reply(2, SOLUTION_TWO)
        fake.reply(3, "<<SOLVE:code>>\nProblem B")
        await waitUntil { fake.requests.count == 6 }
        #expect(fake.requests[4].messages == [ChatMessage(role: .user, content: [.text("Problem B")])])
        #expect(fake.requests[5].messages == [ChatMessage(role: .user, content: [.text("Problem B")])])
        let answerB = "```python\nprint('B')\n```"
        fake.reply(4, answerB); fake.reply(5, answerB)
        await c.currentTask?.value
        #expect(c.state == .done(text: answerB, auto: false))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("q2")]), assistantMsg(answerB)])
        #expect(fake.requests.count == 6)
    }

    @Test func cancelledByNewSessionLeavesNothingBehind() async {
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        let t = c.currentTask
        c.newSession()
        await t?.value
        fake.reply(1, SOLUTION_ONE); fake.reply(2, SOLUTION_TWO)
        #expect(c.state == .idle)
        #expect(c.session.messages.isEmpty)
    }

    @Test func renderedAndCopiedCodeIsTheSelectedCandidate() async {
        // The overlay renders `parseMarkdown(state text)` and the copy button copies each
        // `.code` block's string, so both must come from the selected candidate.
        let fake = FakeBackend(streams: 4)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        await askCode(c, fake)
        fake.reply(1, SOLUTION_ONE); fake.reply(2, SOLUTION_TWO)
        await waitUntil { fake.requests.count == 4 }
        fake.reply(3, "B")
        await c.currentTask?.value
        guard case .done(let text, _) = c.state else { Issue.record("not done"); return }
        let codes = parseMarkdown(text).compactMap { b -> String? in if case .code(_, let s) = b { s } else { nil } }
        #expect(codes.count == 1)
        #expect(codes[0].contains("seen = {}"))
        #expect(!codes[0].contains("return [0, 1]"))
        // The next request replays the selected answer as history.
        guard case .text(let stored) = c.session.messages.last?.content.first else { Issue.record("no history"); return }
        #expect(stored == SOLUTION_TWO)
    }

    @Test func singleCandidateModeStreamsOneSolverCallLikeBefore() async {
        // Used while listening: no second candidate, no review, and code streams as it arrives.
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        c.ask([.text("q")], solveCode: true, twoCandidates: false)
        fake.reply(0, "<<SOLVE:code>>\nTwo Sum")
        await waitUntil { fake.requests.count == 2 }
        #expect(fake.requests[1].system == SolveKind.code.system)
        fake.conts[1].yield(.textDelta("```python\n"))
        await waitUntil { c.state == .streaming(text: "```python\n", auto: false) }
        #expect(c.state == .streaming(text: "```python\n", auto: false))
        fake.conts[1].yield(.textDelta("x\n```"))
        fake.conts[1].yield(.completed(assistant: assistantMsg("```python\nx\n```")))
        fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "```python\nx\n```", auto: false))
        #expect(fake.requests.count == 2)
        #expect(c.lastSelection == nil)
    }

    @Test func nonCodeKindsStaySingleCall() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() }, syntaxChecker: FakeSyntaxChecker())
        c.ask([.text("q")], solveCode: true)
        fake.reply(0, "<<SOLVE:mcq>>\nWhich?")
        await waitUntil { fake.requests.count == 2 }
        fake.reply(1, "**B**")
        await c.currentTask?.value
        #expect(c.state == .done(text: "**B**", auto: false))
        #expect(fake.requests.count == 2)
    }
}

struct CandidateSelectorTests {
    func eval(_ i: Int, _ text: String, stop: String? = nil, checker: SyntaxChecker = FakeSyntaxChecker()) async -> CandidateEvaluation {
        await CandidateSelector.evaluate(SolutionCandidate(index: i, text: text, stopReason: stop), checker: checker)
    }

    @Test func hardChecks() async {
        #expect(await eval(0, SOLUTION_ONE).passes)
        #expect(await eval(0, "").rejection == "empty")
        #expect(await eval(0, SOLUTION_ONE, stop: "max_tokens").rejection == "cut off")
        #expect(await eval(0, "Just prose.").rejection == "no code block")
        #expect(await eval(0, "```py\na\n```\n```py\nb\n```").rejection == "expected one closed code block")
        #expect(await eval(0, "```py\nunclosed").rejection == "expected one closed code block")
        #expect(await eval(0, "```py\n\n```").rejection == "empty code block")
        let bad = await eval(0, SOLUTION_ONE, checker: FakeSyntaxChecker(invalidMarkers: ["def"]))
        #expect(bad.rejection == "syntax error: bad syntax")
        #expect(await eval(0, SOLUTION_ONE).language == "python")
    }

    @Test func decisions() async {
        let one = await eval(0, SOLUTION_ONE), two = await eval(1, SOLUTION_TWO)
        #expect(CandidateSelector.decide([one, two]) == .review(0, 1))
        #expect(CandidateSelector.decide([one, await eval(1, SOLUTION_ONE)]) == .pick(0))
        #expect(CandidateSelector.decide([await eval(0, SOLUTION_ONE, stop: "max_tokens"), two]) == .pick(1))
        // A parsed-valid candidate beats one whose syntax couldn't be checked.
        let unchecked = await eval(0, SOLUTION_ONE, checker: FakeSyntaxChecker(result: .unavailable))
        #expect(CandidateSelector.decide([unchecked, two]) == .pick(1))
        // Different languages: a parse result can't rank them, so the reviewer decides.
        let cpp = await eval(0, "```cpp\nint f() { return 1; }\n```", checker: FakeSyntaxChecker(result: .unavailable))
        #expect(CandidateSelector.decide([cpp, two]) == .review(0, 1))
        #expect(CandidateSelector.decide([await eval(0, ""), await eval(1, " ")]) == .none)
    }

    @Test func reviewOrderAndTieBreakIgnoreGenerationOrder() async {
        let x0 = await eval(0, SOLUTION_ONE), y1 = await eval(1, SOLUTION_TWO)
        let x1 = await eval(1, SOLUTION_ONE), y0 = await eval(0, SOLUTION_TWO)
        #expect(CandidateSelector.reviewOrder(x0, y1).0.candidate.text == CandidateSelector.reviewOrder(y0, x1).0.candidate.text)
        #expect(CandidateSelector.tieBreak(x0, y1) == 0)
        #expect(CandidateSelector.tieBreak(y0, x1) == 1)
    }

    @Test func verdictParsing() {
        #expect(CandidateSelector.parseVerdict("A") == "A")
        #expect(CandidateSelector.parseVerdict("\n**B**\nbecause") == "B")
        #expect(CandidateSelector.parseVerdict("B.") == "B")
        #expect(CandidateSelector.parseVerdict("Both") == nil)
        #expect(CandidateSelector.parseVerdict("A or B") == nil)
        #expect(CandidateSelector.parseVerdict("") == nil)
        #expect(CandidateSelector.parseVerdict("TIE") == "TIE")
        #expect(CandidateSelector.parseVerdict("**Tie.**\nequal") == "TIE")
        #expect(CandidateSelector.reviewSystem.contains("TIE"))
    }

    @Test func toolFailureIsUnavailableNotASyntaxError() {
        func sh(_ script: String) -> SyntaxCheck {
            ProcessSyntaxChecker.run(.init(executable: "/bin/sh", arguments: ["-c", script], fileExtension: nil,
                                           syntaxErrorMarkers: ["SyntaxError"]), code: "", timeout: 5)
        }
        // A broken install (as seen live: node missing a dylib) must not reject valid code.
        #expect(sh("echo 'dyld: Library not loaded: libllhttp.dylib' >&2; exit 1") == .unavailable)
        #expect(sh("kill -ABRT $$") == .unavailable)
        #expect(sh("echo 'SyntaxError: Unexpected token' >&2; exit 1") == .invalid("SyntaxError: Unexpected token"))
        #expect(sh("exit 0") == .valid)
    }

    @Test func swiftToolchainFailureIsNotASyntaxError() async throws {
        let checker = ProcessSyntaxChecker()
        try #require(ProcessSyntaxChecker.command(for: "swift") != nil)
        #expect(await checker.check(code: "let x = 1\n", language: "swift") == .valid)
        guard case .invalid(let msg) = await checker.check(code: "func f( {\n", language: "swift") else {
            Issue.record("expected a syntax error"); return
        }
        #expect(msg.contains(".swift:") && msg.contains("error:"))
        let fake = ProcessSyntaxChecker.Command(executable: "/bin/sh", arguments: ["-c", "echo '<unknown>:0: error: unable to load standard library' >&2; exit 1"],
                                                fileExtension: "swift", syntaxErrorMarkers: [".swift:"])
        #expect(ProcessSyntaxChecker.run(fake, code: "", timeout: 5) == .unavailable)
    }

    @Test func processCheckerParsesWithoutRunning() async throws {
        let checker = ProcessSyntaxChecker()
        try #require(ProcessSyntaxChecker.command(for: "python") != nil)
        #expect(await checker.check(code: "def f(x):\n    return x + 1\n", language: "python") == .valid)
        guard case .invalid = await checker.check(code: "def f(:\n", language: "python") else {
            Issue.record("expected a syntax error"); return
        }
        // Parsing must not execute: this would create a file if run.
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("glass-exec-\(UUID().uuidString)")
        _ = await checker.check(code: "open(\(String(reflecting: marker.path)), 'w').close()\n", language: "python")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(await checker.check(code: "x", language: "cobol") == .unavailable)
    }
}
