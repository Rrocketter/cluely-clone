import Foundation

public enum MDBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullets([String])
    case numbered([String])
    case code(language: String?, code: String)
    case rule
}

/// Line-based block parser. Safe to re-run on partial (streaming) text:
/// an unterminated code fence yields a code block with the text so far.
public func parseMarkdown(_ s: String) -> [MDBlock] {
    var blocks: [MDBlock] = []
    var paragraph: [String] = []
    var bullets: [String] = []
    var numbered: [String] = []

    func flush() {
        if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
        if !numbered.isEmpty { blocks.append(.numbered(numbered)); numbered = [] }
    }

    var lines = s.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last == "" { lines.removeLast() }

    var i = 0
    while i < lines.count {
        let line = lines[i]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        i += 1

        if trimmed.hasPrefix("```") {
            flush()
            let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
            var code: [String] = []
            while i < lines.count {
                let l = lines[i]
                i += 1
                if l.trimmingCharacters(in: .whitespaces).hasPrefix("```") { break }
                code.append(l)
            }
            blocks.append(.code(language: lang.isEmpty ? nil : lang, code: code.joined(separator: "\n")))
        } else if trimmed.isEmpty {
            // Lists stay open across blank lines; the next non-item line closes them.
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            flush()
            blocks.append(.rule)
        } else if let (level, text) = heading(trimmed) {
            flush()
            blocks.append(.heading(level: level, text: text))
        } else if let item = bulletItem(trimmed) {
            if !paragraph.isEmpty || !numbered.isEmpty { flush() }
            bullets.append(item)
        } else if let item = numberedItem(trimmed) {
            if !paragraph.isEmpty || !bullets.isEmpty { flush() }
            numbered.append(item)
        } else {
            if !bullets.isEmpty || !numbered.isEmpty { flush() }
            paragraph.append(trimmed)
        }
    }
    flush()
    return blocks
}

private func heading(_ line: String) -> (Int, String)? {
    let hashes = line.prefix(while: { $0 == "#" }).count
    guard (1...6).contains(hashes) else { return nil }
    let rest = line.dropFirst(hashes)
    guard rest.first == " " else { return nil }
    return (hashes, rest.trimmingCharacters(in: .whitespaces))
}

private func bulletItem(_ line: String) -> String? {
    guard let f = line.first, "-*+".contains(f), line.dropFirst().first == " " else { return nil }
    return line.dropFirst(2).trimmingCharacters(in: .whitespaces)
}

private func numberedItem(_ line: String) -> String? {
    let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
    guard !digits.isEmpty else { return nil }
    let rest = line.dropFirst(digits.count)
    guard rest.hasPrefix(". ") else { return nil }
    return rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
}

/// Splits at the first `.rule`: `summary` is everything before it, `detail` everything after
/// (the rule itself is dropped). No rule → all blocks are summary.
public func splitAtFirstRule(_ blocks: [MDBlock]) -> (summary: [MDBlock], detail: [MDBlock]) {
    guard let i = blocks.firstIndex(of: .rule) else { return (blocks, []) }
    return (Array(blocks[..<i]), Array(blocks[(i + 1)...]))
}
