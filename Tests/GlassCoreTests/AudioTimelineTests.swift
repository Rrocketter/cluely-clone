import Testing
import Foundation
@testable import GlassCore

private let t0 = Date(timeIntervalSince1970: 2_000_000)

@Suite struct AudioTimelineTests {
    @Test func emptyTimelineMapsFromNowish() {
        let tl = AudioTimeline()
        #expect(tl.audioEnd == 0)
        #expect(tl.date(at: 1, fallback: t0) == t0.addingTimeInterval(1))
    }

    @Test func contiguousBuffersMapLinearly() {
        var tl = AudioTimeline()
        // 10 x 100 ms buffers, each arriving as its last sample is captured.
        for i in 1...10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(Double(i) * 0.1)) }
        #expect(abs(tl.audioEnd - 1.0) < 1e-9)
        #expect(tl.anchorCount == 1)
        #expect(abs(tl.date(at: 0.25, fallback: .distantPast).timeIntervalSince(t0) - 0.25) < 1e-6)
        #expect(abs(tl.date(at: 1.0, fallback: .distantPast).timeIntervalSince(t0) - 1.0) < 1e-6)
    }

    @Test func smallJitterDoesNotStartNewAnchor() {
        var tl = AudioTimeline(gapTolerance: 0.25)
        tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(0.1))
        tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(0.32)) // 120 ms late
        tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(0.33)) // early burst
        #expect(tl.anchorCount == 1)
    }

    @Test func deliveryGapIsReflectedInWallTime() {
        var tl = AudioTimeline(gapTolerance: 0.25)
        // 1 s of audio, then nothing for 10 s (silence not delivered), then 1 s more.
        for i in 1...10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(Double(i) * 0.1)) }
        for i in 1...10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(11 + Double(i) * 0.1)) }
        #expect(tl.anchorCount == 2)
        // Audio second 1.5 is the middle of the second burst: wall 11.5.
        #expect(abs(tl.date(at: 1.5, fallback: .distantPast).timeIntervalSince(t0) - 11.5) < 1e-6)
        // Audio second 0.5 is still in the first burst.
        #expect(abs(tl.date(at: 0.5, fallback: .distantPast).timeIntervalSince(t0) - 0.5) < 1e-6)
    }

    @Test func timesPastTheEndExtrapolate() {
        var tl = AudioTimeline()
        tl.append(duration: 1, receivedAt: t0.addingTimeInterval(1))
        #expect(abs(tl.date(at: 1.2, fallback: .distantPast).timeIntervalSince(t0) - 1.2) < 1e-6)
    }

    @Test func anchorsAreCapped() {
        var tl = AudioTimeline(gapTolerance: 0.25, maxAnchors: 4)
        for i in 0..<10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(Double(i) * 5)) }
        #expect(tl.anchorCount == 4)
        // A time before the oldest kept anchor maps relative to that anchor.
        let d = tl.date(at: 0, fallback: .distantPast)
        #expect(abs(d.timeIntervalSince(t0) - (30 - 0.7)) < 1e-6)
    }

    @Test func segmentUsesWallClockTimes() {
        var tl = AudioTimeline()
        for i in 1...10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(Double(i) * 0.1)) }
        for i in 1...10 { tl.append(duration: 0.1, receivedAt: t0.addingTimeInterval(11 + Double(i) * 0.1)) }
        let s = tl.segment(speaker: .them, text: "Hello there", isFinal: true, audioStart: 1.2, audioEnd: 1.8)
        #expect(s.speaker == .them)
        #expect(s.text == "Hello there")
        #expect(s.isFinal)
        #expect(abs(s.start.timeIntervalSince(t0) - 11.2) < 1e-6)
        #expect(abs(s.end.timeIntervalSince(t0) - 11.8) < 1e-6)
    }

    @Test func segmentEndNeverBeforeStart() {
        var tl = AudioTimeline()
        tl.append(duration: 1, receivedAt: t0.addingTimeInterval(1))
        let s = tl.segment(speaker: .me, text: "x", isFinal: false, audioStart: 0.5, audioEnd: 0.4)
        #expect(s.end >= s.start)
    }
}

@Suite struct TranscriptDisplayTests {
    @Test func shortTextUnchanged() {
        #expect(TranscriptDisplay.tail("hello world", maxCharacters: 50) == "hello world")
    }

    @Test func longTextKeepsTailAtWordBoundary() {
        let text = "one two three four five six"
        // Last 12 chars: "our five six" with a leading partial word dropped.
        #expect(TranscriptDisplay.tail(text, maxCharacters: 12) == "…five six")
    }

    @Test func longSingleWordIsHardCut() {
        #expect(TranscriptDisplay.tail("abcdefghij", maxCharacters: 4) == "…ghij")
    }

    @Test func fewerLinesWhileAnAnswerShows() {
        #expect(TranscriptDisplay.lineCount(answerShowing: false) == 8)
        #expect(TranscriptDisplay.lineCount(answerShowing: true) == 2)
    }

    @Test func recentLinesKeepsLastN() {
        let d = Date()
        let lines = (0..<12).map { TranscriptLine(speaker: .them, text: "\($0)", start: d, end: d, isFinal: true) }
        #expect(TranscriptDisplay.recent(lines, count: 8).map(\.text) == (4..<12).map { "\($0)" })
    }
}
