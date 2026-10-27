import Testing
import Foundation
@testable import GlassCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func seg(_ sp: Speaker, _ text: String, final: Bool, _ s: TimeInterval, _ e: TimeInterval) -> TranscriptSegment {
    TranscriptSegment(speaker: sp, text: text, isFinal: final, start: t0.addingTimeInterval(s), end: t0.addingTimeInterval(e))
}

@Suite struct TranscriptBufferTests {
    @Test func volatileReplacesPreviousVolatileOfSameSpeaker() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "hel", final: false, 0, 1))
        b.apply(seg(.them, "hello", final: false, 0, 2))
        #expect(b.lines.count == 1)
        #expect(b.lines[0].text == "hello")
        #expect(!b.lines[0].isFinal)
    }

    @Test func finalReplacesSpeakersVolatile() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "hello", final: false, 0, 2))
        b.apply(seg(.them, "hello there", final: true, 0, 3))
        #expect(b.lines.count == 1)
        #expect(b.lines[0].text == "hello there")
        #expect(b.lines[0].isFinal)
    }

    @Test func otherSpeakersVolatileUntouched() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "partial", final: false, 0, 1))
        b.apply(seg(.me, "mine", final: true, 0, 1))
        #expect(b.lines.map(\.text) == ["mine", "partial"])
        b.apply(seg(.me, "x", final: false, 2, 3))
        #expect(b.lines.map(\.text) == ["mine", "partial", "x"])
    }

    @Test func mergesWithinGap() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "one", final: true, 0, 1))
        b.apply(seg(.them, "two", final: true, 2.5, 4))
        #expect(b.lines.count == 1)
        #expect(b.lines[0].text == "one two")
        #expect(b.lines[0].start == t0)
        #expect(b.lines[0].end == t0.addingTimeInterval(4))
    }

    @Test func doesNotMergeBeyondGap() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "one", final: true, 0, 1))
        b.apply(seg(.them, "two", final: true, 2.6, 4))
        #expect(b.lines.count == 2)
    }

    @Test func doesNotMergeAcrossInterleavedOtherSpeakerFinal() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "one", final: true, 0, 1))
        b.apply(seg(.me, "mid", final: true, 1.1, 1.5))
        b.apply(seg(.them, "two", final: true, 1.6, 2))
        #expect(b.lines.map(\.text) == ["one", "mid", "two"])
    }

    @Test func interleaveStaysInTimeOrder() {
        var b = TranscriptBuffer()
        b.apply(seg(.me, "b", final: true, 5, 6))
        b.apply(seg(.them, "a", final: true, 0, 1))
        b.apply(seg(.them, "c", final: true, 10, 11))
        #expect(b.lines.map(\.text) == ["a", "b", "c"])
    }

    @Test func windowExcludesOldAndFormats() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "old", final: true, 0, 10))
        b.apply(seg(.them, "recent", final: true, 100, 120))
        b.apply(seg(.me, "reply", final: true, 130, 140))
        b.apply(seg(.them, "volatile", final: false, 150, 160))
        let now = t0.addingTimeInterval(200) // cutoff = 20
        #expect(b.window(lastMinutes: 3, now: now) == "them: recent\nme: reply")
        #expect(b.window(lastMinutes: 1, now: t0.addingTimeInterval(500)) == "")
    }

    @Test func windowIncludeVolatileAddsPendingLines() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "recent", final: true, 100, 120))
        b.apply(seg(.them, "what is your experience", final: false, 150, 160))
        let now = t0.addingTimeInterval(200)
        #expect(b.window(lastMinutes: 3, now: now) == "them: recent")
        #expect(b.window(lastMinutes: 3, now: now, includeVolatile: true) == "them: recent\nthem: what is your experience")
        #expect(b.window(lastMinutes: 1, now: t0.addingTimeInterval(500), includeVolatile: true) == "")
    }

    @Test func windowBoundaryInclusive() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "edge", final: true, 0, 20))
        #expect(b.window(lastMinutes: 3, now: t0.addingTimeInterval(200)) == "them: edge")
    }

    @Test func retentionDropsOldFinals() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "old", final: true, 0, 10))
        b.apply(seg(.me, "new", final: true, 1900, 1910))
        #expect(b.lines.map(\.text) == ["new"])
    }

    @Test func lateFinalBeforeLastStartDoesNotMerge() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "later", final: true, 10, 11))
        b.apply(seg(.them, "earlier", final: true, 5, 6))
        #expect(b.lines.map(\.text) == ["earlier", "later"])
    }

    @Test func retentionKeepsLineEndingExactlyAtCutoff() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "edge", final: true, 0, 10))
        b.apply(seg(.me, "new", final: true, 1800, 1810)) // cutoff = 10
        #expect(b.lines.map(\.text) == ["edge", "new"])
    }

    @Test func emptyAndWhitespaceIgnored() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "keep", final: false, 0, 1))
        b.apply(seg(.them, "  \n ", final: false, 1, 2))
        b.apply(seg(.them, "", final: true, 1, 2))
        #expect(b.lines.map(\.text) == ["keep"])
    }

    @Test func textIsTrimmed() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "  hi  ", final: true, 0, 1))
        #expect(b.lines[0].text == "hi")
    }

    @Test func lastFinalOfSpeaker() {
        var b = TranscriptBuffer()
        #expect(b.lastFinal(of: .me) == nil)
        b.apply(seg(.them, "a", final: true, 0, 1))
        b.apply(seg(.me, "m", final: true, 5, 6))
        b.apply(seg(.them, "b", final: true, 10, 11))
        b.apply(seg(.them, "vol", final: false, 12, 13))
        #expect(b.lastFinal(of: .them)?.text == "b")
        #expect(b.lastFinal(of: .me)?.text == "m")
    }

    @Test func dropVolatilesKeepsFinalsOnly() {
        var b = TranscriptBuffer()
        b.apply(seg(.them, "final words", final: true, 0, 2))
        b.apply(seg(.them, "pending", final: false, 3, 4))
        b.apply(seg(.me, "yeah", final: false, 3, 4))
        b.dropVolatiles()
        #expect(b.lines.map(\.text) == ["final words"])
        #expect(b.lines.allSatisfy { $0.isFinal })
    }
}
