import Testing
import Foundation
@testable import GlassCore

struct HighlighterTests {
    private func marks(_ code: String, _ lang: String?) -> [String] {
        highlight(code, language: lang).map { "\(code[$0.range])|\($0.kind)" }
    }

    @Test func swiftBasics() {
        #expect(marks("let x = \"s\" // c", "swift") == ["let|keyword", "\"s\"|string", "// c|comment"])
    }

    @Test func pythonHash() {
        #expect(marks("x = 1 # hi", "python") == ["1|number", "# hi|comment"])
        #expect(marks("def f(): pass", "PY") == ["def|keyword", "pass|keyword"])
    }

    @Test func keywordInStringIsNotKeyword() {
        #expect(marks("\"let me\"", "swift") == ["\"let me\"|string"])
    }

    @Test func keywordSubstringOfIdentifier() {
        #expect(marks("letter", "swift").isEmpty)
    }

    @Test func escapedQuote() {
        #expect(marks(#""a\"b" x"#, "swift") == [#""a\"b"|string"#])
    }

    @Test func blockComment() {
        #expect(marks("a /* if */ b", "js") == ["/* if */|comment"])
    }

    @Test func unknownLanguageMarksOnlyLiterals() {
        #expect(marks("let x = 5 \"s\" // c # d", nil)
                == ["5|number", "\"s\"|string", "// c # d|comment"])
        #expect(marks("let x", "brainfuck").isEmpty)
    }

    @Test func hashNotCommentInSwift() {
        #expect(marks("# x", "swift").isEmpty)
    }

    @Test func emptyAndAliases() {
        #expect(highlight("", language: "go").isEmpty)
        #expect(marks("func main", "golang") == ["func|keyword"])
        #expect(marks("class A", "ts") == ["class|keyword"])
    }

    @Test func unterminatedString() {
        #expect(marks("\"abc", "swift") == ["\"abc|string"])
    }
}
