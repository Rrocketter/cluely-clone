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
    private var pendingSince = Date.distantPast
    private var lastTriggeredKey: String?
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

        guard let them = buffer.lastFinal(of: .them), QuestionDetector.isQuestion(them.text) else {
            pending = nil
            return
        }
        if meSpeaking || (buffer.lastFinal(of: .me).map { isWords($0) && $0.end > them.end } ?? false) {
            pending = nil
            return
        }
        if QuestionDetector.normalized(them.text) == lastTriggeredKey {
            pending = nil
            return
        }
        if pending != them.text || themSpeaking {
            pending = them.text
            pendingSince = now()
        }
    }

    /// Call about 4 times a second.
    public func tick() {
        guard let text = pending else { return }
        let t = now()
        guard t.timeIntervalSince(pendingSince) >= silence else { return }
        if let last = lastTriggerAt, t.timeIntervalSince(last) < cooldown { return }
        pending = nil
        lastTriggeredKey = QuestionDetector.normalized(text)
        lastTriggerAt = t
        onTrigger?(text)
    }

    /// Drops any waiting question (listening or auto mode stopped).
    public func reset() { pending = nil }
}
