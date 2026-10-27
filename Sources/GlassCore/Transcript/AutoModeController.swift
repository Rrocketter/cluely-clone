import Foundation

/// Watches the transcript and fires `onTrigger(question)` once the interviewer finishes a question:
/// `silence` seconds with no further "them" speech, no "me" reply, not a duplicate of the last
/// trigger, and at least `cooldown` seconds since it last fired.
@MainActor
public final class AutoModeController {
    public var onTrigger: ((String) -> Void)?

    private let silence: TimeInterval
    private let cooldown: TimeInterval
    private let now: () -> Date

    private var pending: String?
    private var pendingLine = ""
    private var pendingSince = Date.distantPast
    /// Normalized question sentence, and the normalized whole line it came from, at the last trigger.
    private var lastTriggeredKey: String?
    private var lastTriggeredLine = ""
    private var lastTriggerAt: Date?

    public init(silence: TimeInterval = 1.2, cooldown: TimeInterval = 20, now: @escaping () -> Date = Date.init) {
        self.silence = silence
        self.cooldown = cooldown
        self.now = now
    }

    /// Call after each segment is applied.
    public func observe(_ buffer: TranscriptBuffer) {
        let lines = buffer.lines
        let themSpeaking = lines.contains { $0.speaker == .them && !$0.isFinal }
        // Mic noise that transcribes as bare punctuation ("me: .") is not a reply.
        func isWords(_ l: TranscriptLine) -> Bool { !QuestionDetector.normalized(l.text).isEmpty }
        let meSpeaking = lines.contains { $0.speaker == .me && !$0.isFinal && isWords($0) }

        guard let them = buffer.lastFinal(of: .them),
              let question = newQuestion(in: them.text) else {
            pending = nil
            return
        }
        if meSpeaking || (buffer.lastFinal(of: .me).map { isWords($0) && $0.end > them.end } ?? false) {
            pending = nil
            return
        }
        if pending != question || themSpeaking {
            pending = question
            pendingLine = QuestionDetector.normalized(them.text)
            pendingSince = now()
        }
    }

    /// The last question among the sentences not already covered by the last trigger (a line that
    /// merely grew after the trigger is the same question), skipping repeats of the triggered one.
    private func newQuestion(in text: String) -> String? {
        var covered = true
        var accumulated = ""
        var found: String?
        for sentence in QuestionDetector.sentences(text) {
            let norm = QuestionDetector.normalized(sentence)
            accumulated += (accumulated.isEmpty ? "" : " ") + norm
            if covered, !lastTriggeredLine.isEmpty, lastTriggeredLine.hasPrefix(accumulated) { continue }
            covered = false
            if QuestionDetector.matches(sentence), norm != lastTriggeredKey { found = sentence }
        }
        return found
    }

    /// Call about 4 times a second.
    public func tick() {
        guard let text = pending else { return }
        let t = now()
        guard t.timeIntervalSince(pendingSince) >= silence else { return }
        if let last = lastTriggerAt, t.timeIntervalSince(last) < cooldown { return }
        pending = nil
        lastTriggeredKey = QuestionDetector.normalized(text)
        lastTriggeredLine = pendingLine
        lastTriggerAt = t
        onTrigger?(text)
    }

    /// Drops any waiting question (listening or auto mode stopped).
    public func reset() { pending = nil }
}
