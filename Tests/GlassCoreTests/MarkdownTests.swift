import Testing
import Foundation
@testable import GlassCore

struct MarkdownTests {
    @Test func fullDocument() {
        let src = "# A\n\ntext\n- x\n- y\n\n```py\nprint(1)\n```\n---\nmore"
        #expect(parseMarkdown(src) == [
            .heading(level: 1, text: "A"),
            .paragraph("text"),
            .bullets(["x", "y"]),
            .code(language: "py", code: "print(1)"),
            .rule,
            .paragraph("more"),
        ])
    }

    @Test func unterminatedFenceIsCode() {
        #expect(parseMarkdown("```swift\nlet a") == [.code(language: "swift", code: "let a")])
    }

    @Test func fenceWithoutLanguage() {
        #expect(parseMarkdown("```\nx\n```") == [.code(language: nil, code: "x")])
    }

    @Test func numberedList() {
        #expect(parseMarkdown("1. a\n2. b") == [.numbered(["a", "b"])])
    }

    @Test func paragraphLinesJoin() {
        #expect(parseMarkdown("one\ntwo\n\nthree") == [.paragraph("one\ntwo"), .paragraph("three")])
    }

    @Test func starAndPlusBullets() {
        #expect(parseMarkdown("* a\n+ b") == [.bullets(["a", "b"])])
    }

    @Test func headingLevelsAndRules() {
        #expect(parseMarkdown("### H\n***\n___") == [.heading(level: 3, text: "H"), .rule, .rule])
        #expect(parseMarkdown("#nospace") == [.paragraph("#nospace")])
    }

    @Test func emptyAndTrailingNewline() {
        #expect(parseMarkdown("").isEmpty)
        #expect(parseMarkdown("hi\n") == [.paragraph("hi")])
    }

    @Test func codeKeepsBlankLines() {
        #expect(parseMarkdown("```\na\n\nb\n```") == [.code(language: nil, code: "a\n\nb")])
    }
}
