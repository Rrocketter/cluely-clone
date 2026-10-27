import Foundation

/// Decides whether a finalized "them" line is a question aimed at me (spec: Auto mode).
public enum QuestionDetector {
    static let openers = [
        "what", "why", "how", "when", "where", "which", "who",
        "can you", "could you", "would you", "do you", "did you", "have you", "are you",
        "tell me", "walk me through", "describe", "explain", "talk about", "give me an example",
    ]

    static let minWords = 4

    /// A candidate ends with `?` or starts with an opener, and has at least 4 words. When the line
    /// holds several sentences (merged speech), its last sentence is judged too, so "Thanks for
    /// joining. Tell me about yourself" counts. Known false positive: "What a great day it is today".
    public static func isQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if matches(trimmed) { return true }
        if let last = lastSentence(of: trimmed), last != trimmed { return matches(last) }
        return false
    }

    /// Lowercased, punctuation stripped, whitespace collapsed (for duplicate checks).
    public static func normalized(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let kept = lowered.unicodeScalars.map { s -> Character in
            CharacterSet.alphanumerics.contains(s) || s == "'" ? Character(s) : " "
        }
        return String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func matches(_ text: String) -> Bool {
        let norm = normalized(text)
        let words = norm.split(separator: " ")
        guard words.count >= minWords else { return false }
        if text.hasSuffix("?") { return true }
        return openers.contains { norm == $0 || norm.hasPrefix($0 + " ") }
    }

    private static func lastSentence(of text: String) -> String? {
        var body = Substring(text)
        while let c = body.last, ".?!".contains(c) { body = body.dropLast() }
        guard let idx = body.lastIndex(where: { ".?!".contains($0) }) else { return nil }
        let tail = body[body.index(after: idx)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return tail.isEmpty ? nil : tail
    }
}
