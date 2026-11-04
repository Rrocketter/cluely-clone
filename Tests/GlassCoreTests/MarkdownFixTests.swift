import Testing
import Foundation
@testable import GlassCore

struct MarkdownFixTests {
    @Test func listsAcrossBlankLines() {
        #expect(parseMarkdown("1. a\n\n2. b") == [.numbered(["a", "b"])])
        #expect(parseMarkdown("- x\n\n- y") == [.bullets(["x", "y"])])
        #expect(parseMarkdown("- x\n\ntext") == [.bullets(["x"]), .paragraph("text")])
        #expect(parseMarkdown("- x\n\n1. a") == [.bullets(["x"]), .numbered(["a"])])
    }

    @Test func crlf() {
        #expect(parseMarkdown("# A\r\n\r\ntext\r\n```py\r\nx\r\n```\r\n") == [
            .heading(level: 1, text: "A"), .paragraph("text"), .code(language: "py", code: "x"),
        ])
    }
}

struct HighlighterFixTests {
    private func marks(_ code: String, _ lang: String?) -> [String] {
        highlight(code, language: lang).map { "\(code[$0.range])|\($0.kind)" }
    }

    @Test func apostropheOnlyWhereQuote() {
        #expect(marks("let c = \"a\" // don't", "swift") == ["let|keyword", "\"a\"|string", "// don't|comment"])
        #expect(marks("don't 42", nil) == ["42|number"])
        #expect(marks("x = 'a'", "python") == ["'a'|string"])
    }

    @Test func crlf() {
        #expect(marks("// c\r\nlet x = 1\r\n", "swift") == ["// c|comment", "let|keyword", "1|number"])
        #expect(marks("\"abc\r\nlet", "swift") == ["\"abc|string", "let|keyword"])
    }
}
