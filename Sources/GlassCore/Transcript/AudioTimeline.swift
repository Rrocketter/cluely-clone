import Foundation

/// Maps analyzer audio time (seconds of audio fed, contiguous) to wall-clock dates.
///
/// The analyzer only sees the samples we hand it, back to back. Capture can pause (no
/// buffers while nothing plays, or buffers dropped under load), so audio time drifts from
/// wall time. Each run of buffers that arrive on time shares one anchor; a late arrival
/// (beyond `gapTolerance`) starts a new one. Only the newest `maxAnchors` are kept.
public struct AudioTimeline: Sendable {
    private struct Anchor: Sendable {
        var audioStart: TimeInterval
        var audioEnd: TimeInterval
        /// Wall time at which the sample at `audioEnd` was received.
        var wallEnd: Date
    }

    private let gapTolerance: TimeInterval
    private let maxAnchors: Int
    private var anchors: [Anchor] = []

    /// Total seconds of audio appended so far.
    public private(set) var audioEnd: TimeInterval = 0

    public init(gapTolerance: TimeInterval = 0.25, maxAnchors: Int = 256) {
        self.gapTolerance = gapTolerance
        self.maxAnchors = max(1, maxAnchors)
    }

    public var anchorCount: Int { anchors.count }

    /// Records a buffer of `duration` seconds whose last sample arrived at `receivedAt`.
    public mutating func append(duration: TimeInterval, receivedAt: Date) {
        let start = audioEnd
        audioEnd += duration
        if var last = anchors.last {
            let expected = last.wallEnd.addingTimeInterval(duration)
            if receivedAt.timeIntervalSince(expected) <= gapTolerance {
                last.audioEnd = audioEnd
                last.wallEnd = max(receivedAt, last.wallEnd)
                anchors[anchors.count - 1] = last
                return
            }
        }
        anchors.append(Anchor(audioStart: start, audioEnd: audioEnd, wallEnd: receivedAt))
        if anchors.count > maxAnchors { anchors.removeFirst(anchors.count - maxAnchors) }
    }

    /// Wall-clock date of `audioTime`. With nothing appended yet, `fallback + audioTime`.
    public func date(at audioTime: TimeInterval, fallback: Date) -> Date {
        guard let first = anchors.first else { return fallback.addingTimeInterval(audioTime) }
        let anchor = anchors.last(where: { $0.audioStart <= audioTime }) ?? first
        return anchor.wallEnd.addingTimeInterval(audioTime - anchor.audioEnd)
    }

    /// A segment with wall-clock start/end for an analyzer result's audio range.
    public func segment(speaker: Speaker, text: String, isFinal: Bool,
                        audioStart: TimeInterval, audioEnd: TimeInterval, fallback: Date = Date()) -> TranscriptSegment {
        let start = date(at: audioStart, fallback: fallback)
        let end = max(start, date(at: audioEnd, fallback: fallback))
        return TranscriptSegment(speaker: speaker, text: text, isFinal: isFinal, start: start, end: end)
    }
}

/// Helpers for the overlay's live transcript view.
public enum TranscriptDisplay {
    /// Lines to show: fewer while an answer is showing, so the transcript can't push it out of view.
    public static func lineCount(answerShowing: Bool) -> Int { answerShowing ? 2 : 8 }

    /// The last `count` lines.
    public static func recent(_ lines: [TranscriptLine], count: Int) -> [TranscriptLine] {
        Array(lines.suffix(count))
    }

    /// `text` if short enough, else "…" + its last `maxCharacters` characters, starting at a
    /// word boundary when the cut lands mid-word (and a boundary exists).
    public static func tail(_ text: String, maxCharacters: Int) -> String {
        guard text.count > maxCharacters, maxCharacters > 0 else { return text }
        let cutIndex = text.index(text.endIndex, offsetBy: -maxCharacters)
        var tail = text[cutIndex...]
        let midWord = !text[text.index(before: cutIndex)].isWhitespace && !(tail.first?.isWhitespace ?? true)
        if midWord, let space = tail.firstIndex(where: \.isWhitespace) {
            tail = tail[space...]
        }
        return "…" + tail.trimmingCharacters(in: .whitespaces)
    }
}
