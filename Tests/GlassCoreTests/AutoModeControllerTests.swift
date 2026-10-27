import Testing
import Foundation
@testable import GlassCore

@MainActor
@Suite struct AutoModeControllerTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let q1 = "So can you walk me through a project you are proud of?"

    /// Injected clock, collected triggers and a transcript, driven by offsets from `t0`.
    @MainActor final class Rig {
        final class Clock { var now: Date; init(_ d: Date) { now = d } }
        let t0: Date
        let clock: Clock
        var fired: [String] = []
        var buffer = TranscriptBuffer()
        let ctl: AutoModeController

        init(t0: Date) {
            self.t0 = t0
            let clock = Clock(t0)
            self.clock = clock
            ctl = AutoModeController(now: { clock.now })
            ctl.onTrigger = { [unowned self] in self.fired.append($0) }
        }

        func say(_ speaker: Speaker, _ text: String, final: Bool = true, at offset: TimeInterval) {
            let d = t0.addingTimeInterval(offset)
            buffer.apply(TranscriptSegment(speaker: speaker, text: text, isFinal: final, start: d, end: d))
        }
        func observe() { ctl.observe(buffer) }
        func advance(to offset: TimeInterval) {
            clock.now = t0.addingTimeInterval(offset)
            ctl.tick()
        }
    }

    private func rig() -> Rig { Rig(t0: t0) }

    @Test func firesOnceAfterSilence() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 1.0)
        #expect(r.fired.isEmpty)
        r.advance(to: 1.3)
        #expect(r.fired == [q1])
        r.advance(to: 2.0)
        #expect(r.fired.count == 1)
    }

    @Test func meReplyCancels() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 0.5)
        r.say(.me, "Sure, so at my last job", at: 0.6); r.observe()
        r.advance(to: 2.0)
        #expect(r.fired.isEmpty)
    }

    @Test func volatileMeCancels() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.say(.me, "Sure", final: false, at: 0.5); r.observe()
        r.advance(to: 2.0)
        #expect(r.fired.isEmpty)
    }

    @Test func duplicateAndCooldown() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 1.3)
        #expect(r.fired.count == 1)

        // Same question again 5 s later: duplicate.
        r.say(.them, q1, at: 5); r.observe()
        r.advance(to: 7)
        #expect(r.fired.count == 1)

        // A different question at 10 s: inside the cooldown, so it waits.
        r.say(.them, "What is your biggest weakness?", at: 10); r.observe()
        r.advance(to: 12)
        #expect(r.fired.count == 1)

        r.advance(to: 21.5)
        #expect(r.fired == [q1, "What is your biggest weakness?"])
    }

    @Test func punctuationOnlyMeNoiseIsNotAReply() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.say(.me, ".", at: 0.5); r.observe()
        r.advance(to: 1.5)
        #expect(r.fired == [q1])
    }

    @Test func continuationOfTriggeredLineDoesNotRefire() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 1.3)
        #expect(r.fired == [q1])
        r.say(.them, "Take your time.", at: 1.4); r.observe() // merges into the same line
        r.advance(to: 30)
        #expect(r.fired == [q1])
    }

    @Test func newQuestionInContinuationFiresAfterCooldown() {
        let r = rig()
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 1.3)
        r.say(.them, "And what was your biggest challenge there?", at: 1.4); r.observe()
        r.advance(to: 5)
        #expect(r.fired.count == 1)
        r.advance(to: 22)
        #expect(r.fired == [q1, "And what was your biggest challenge there?"])
    }

    @Test func questionFollowedByStatementStillTriggers() {
        let r = rig()
        r.say(.them, "Can you walk me through your design? Take your time.", at: 0); r.observe()
        r.advance(to: 1.3)
        #expect(r.fired == ["Can you walk me through your design?"])
    }

    @Test func volatileOnlyDoesNotFire() {
        let r = rig()
        r.say(.them, q1, final: false, at: 0); r.observe()
        r.advance(to: 3)
        #expect(r.fired.isEmpty)
    }

    @Test func moreSpeechRestartsSilence() {
        let r = rig()
        r.say(.them, "Tell me about your last project", at: 0); r.observe()
        r.advance(to: 1.0)
        r.say(.them, "and what you learned from it?", at: 1.1); r.observe()
        r.advance(to: 1.5)
        #expect(r.fired.isEmpty)
        r.advance(to: 2.4)
        #expect(r.fired == ["Tell me about your last project and what you learned from it?"])
    }

    @Test func nonQuestionDoesNotFire() {
        let r = rig()
        r.say(.them, "That sounds great.", at: 0); r.observe()
        r.advance(to: 3)
        #expect(r.fired.isEmpty)
    }

    // MARK: Suppressed by "me" speech (echo without headphones)

    private let q2 = "What is your biggest weakness?"
    private let q3 = "Why do you want to work here?"

    /// Counts suppression reports and echo warnings.
    private func counting(_ r: Rig) -> (suppressed: () -> Int, warned: () -> Int) {
        final class Box { var s = 0; var w = 0 }
        let box = Box()
        r.ctl.onSuppressedByMe = { box.s += 1 }
        r.ctl.onLikelyEcho = { box.w += 1 }
        return ({ box.s }, { box.w })
    }

    /// The interviewer's question echoed back as "me" (laptop speakers into the mic).
    private func echoed(_ r: Rig, _ q: String, at t: TimeInterval) {
        r.say(.them, q, at: t); r.observe()
        r.say(.me, q, final: false, at: t + 0.05); r.observe(); r.observe()
        r.say(.me, q, at: t + 0.1); r.observe(); r.observe()
        r.advance(to: t + 3)
    }

    @Test func suppressionIsReportedOncePerQuestion() {
        let r = rig()
        let c = counting(r)
        echoed(r, q1, at: 0)
        #expect(r.fired.isEmpty)
        #expect(c.suppressed() == 1)
        #expect(c.warned() == 0)
    }

    @Test func pendingQuestionDroppedByMeIsReported() {
        let r = rig()
        let c = counting(r)
        r.say(.them, q1, at: 0); r.observe()
        r.advance(to: 0.5)
        r.say(.me, "Sure, so at my last job", at: 0.6); r.observe(); r.observe()
        r.advance(to: 2)
        #expect(c.suppressed() == 1)
    }

    @Test func threeSuppressionsInARowWarnOnce() {
        let r = rig()
        let c = counting(r)
        echoed(r, q1, at: 0)
        echoed(r, q2, at: 10)
        #expect(c.warned() == 0)
        echoed(r, q3, at: 20)
        #expect(c.suppressed() == 3)
        #expect(c.warned() == 1)
        echoed(r, "How do you handle conflict?", at: 30)
        #expect(c.warned() == 1)
    }

    @Test func triggerBreaksTheStreak() {
        let r = rig()
        let c = counting(r)
        echoed(r, q1, at: 0)
        echoed(r, q2, at: 10)
        r.say(.them, q3, at: 20); r.observe()
        r.advance(to: 22)
        #expect(r.fired == [q3])
        echoed(r, "How do you handle conflict?", at: 50)
        echoed(r, "Where do you see yourself in five years?", at: 60)
        #expect(c.suppressed() == 4)
        #expect(c.warned() == 0)
    }

    @Test func resetStartsANewListeningSession() {
        let r = rig()
        let c = counting(r)
        echoed(r, q1, at: 0)
        echoed(r, q2, at: 10)
        echoed(r, q3, at: 20)
        #expect(c.warned() == 1)
        r.ctl.reset()
        echoed(r, "How do you handle conflict?", at: 30)
        echoed(r, "Where do you see yourself in five years?", at: 40)
        #expect(c.warned() == 1)
        echoed(r, "What did you learn from that?", at: 50)
        #expect(c.warned() == 2)
    }
}
