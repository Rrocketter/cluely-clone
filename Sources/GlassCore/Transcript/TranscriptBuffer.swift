import Foundation

public enum Speaker: String, Sendable { case them, me }

public struct TranscriptSegment: Equatable, Sendable {
    public var speaker: Speaker
    public var text: String
    public var isFinal: Bool
    public var start: Date
    public var end: Date

    public init(speaker: Speaker, text: String, isFinal: Bool, start: Date, end: Date) {
        self.speaker = speaker
        self.text = text
        self.isFinal = isFinal
        self.start = start
        self.end = end
    }
}

public struct TranscriptLine: Equatable, Sendable {
    public var speaker: Speaker
    public var text: String
    public var start: Date
    public var end: Date
    public var isFinal: Bool

    public init(speaker: Speaker, text: String, start: Date, end: Date, isFinal: Bool) {
        self.speaker = speaker
        self.text = text
        self.start = start
        self.end = end
        self.isFinal = isFinal
    }
}

public struct TranscriptBuffer: Sendable {
    private let mergeGap: TimeInterval
    private let retention: TimeInterval
    private var finals: [TranscriptLine] = []
    private var volatileThem: TranscriptLine?
    private var volatileMe: TranscriptLine?
    private var newestEnd: Date?

    public init(mergeGap: TimeInterval = 1.5, retention: TimeInterval = 1800) {
        self.mergeGap = mergeGap
        self.retention = retention
    }

    public mutating func apply(_ s: TranscriptSegment) {
        let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let line = TranscriptLine(speaker: s.speaker, text: text, start: s.start, end: s.end, isFinal: s.isFinal)

        if s.isFinal {
            setVolatile(nil, for: s.speaker)
            if var last = finals.last, last.speaker == s.speaker, line.start >= last.start, line.start.timeIntervalSince(last.end) <= mergeGap {
                last.text += " " + line.text
                last.end = max(last.end, line.end)
                finals[finals.count - 1] = last
            } else {
                // Insert after the last line whose start <= new start (stable, time ordered).
                let idx = finals.lastIndex(where: { $0.start <= line.start }).map { $0 + 1 } ?? 0
                finals.insert(line, at: idx)
            }
        } else {
            setVolatile(line, for: s.speaker)
        }

        newestEnd = max(newestEnd ?? s.end, s.end)
        if let newest = newestEnd {
            let cutoff = newest.addingTimeInterval(-retention)
            finals.removeAll { $0.end < cutoff }
        }
    }

    /// Finals in start order, then current volatiles (them, then me).
    public var lines: [TranscriptLine] {
        finals + [volatileThem, volatileMe].compactMap { $0 }
    }

    /// Finals (plus pending volatile lines when `includeVolatile`), ending within the last
    /// `lastMinutes` of `now`, one `"speaker: text"` per line.
    public func window(lastMinutes: Int, now: Date, includeVolatile: Bool = false) -> String {
        let cutoff = now.addingTimeInterval(-TimeInterval(lastMinutes) * 60)
        return (includeVolatile ? lines : finals)
            .filter { $0.end >= cutoff }
            .map { "\($0.speaker.rawValue): \($0.text)" }
            .joined(separator: "\n")
    }

    /// Drops pending (volatile) text for both speakers, e.g. when listening stops.
    public mutating func dropVolatiles() {
        volatileThem = nil
        volatileMe = nil
    }

    public func lastFinal(of speaker: Speaker) -> TranscriptLine? {
        finals.last { $0.speaker == speaker }
    }

    private mutating func setVolatile(_ line: TranscriptLine?, for speaker: Speaker) {
        switch speaker {
        case .them: volatileThem = line
        case .me: volatileMe = line
        }
    }
}
