import Foundation

/// Decides whether a finalized "them" line is a question aimed at me (spec: Auto mode).
public enum QuestionDetector {
    static let openers = [
        "what", "why", "how", "when", "where", "which", "who",
        "can you", "could you", "would you", "do you", "did you", "have you", "are you",
        "tell me", "walk me through", "describe", "explain", "talk about", "give me an example",
    ]

    static let minWords = 4

    /// A sentence is a candidate if it ends with `?` or starts with an opener, and has at least
    /// 4 words. A line is a question if any of its sentences is. Known false positive:
    /// "What a great day it is today".
    public static func isQuestion(_ text: String) -> Bool {
        sentences(text).contains(where: matches)
    }

    /// Splits at `.`, `?` and `!` followed by whitespace (or the end), keeping the punctuation.
    public static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let chars = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        for (i, ch) in chars.enumerated() {
            cur.append(ch)
            if ".?!".contains(ch), i + 1 == chars.count || chars[i + 1].isWhitespace {
                out.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            }
        }
        let rest = cur.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    /// Lowercased, punctuation stripped, whitespace collapsed (for duplicate checks).
    public static func normalized(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let kept = lowered.unicodeScalars.map { s -> Character in
            CharacterSet.alphanumerics.contains(s) || s == "'" ? Character(s) : " "
        }
        return String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func matches(_ text: String) -> Bool {
        let norm = normalized(text)
        let words = norm.split(separator: " ")
        guard words.count >= minWords else { return false }
        if text.hasSuffix("?") { return true }
        return openers.contains { norm == $0 || norm.hasPrefix($0 + " ") }
    }
}
