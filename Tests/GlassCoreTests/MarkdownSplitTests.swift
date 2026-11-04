import Testing
import Foundation
@testable import GlassCore

struct MarkdownSplitTests {
    @Test func noRuleIsAllSummary() {
        let b: [MDBlock] = [.paragraph("a"), .bullets(["x"])]
        let s = splitAtFirstRule(b)
        #expect(s.summary == b)
        #expect(s.detail.isEmpty)
    }

    @Test func splitsAtFirstRuleOnly() {
        let s = splitAtFirstRule([.bullets(["x"]), .rule, .paragraph("d"), .rule, .paragraph("e")])
        #expect(s.summary == [.bullets(["x"])])
        #expect(s.detail == [.paragraph("d"), .rule, .paragraph("e")])
    }

    @Test func leadingAndTrailingRule() {
        #expect(splitAtFirstRule([.rule, .paragraph("d")]).summary.isEmpty)
        #expect(splitAtFirstRule([.rule, .paragraph("d")]).detail == [.paragraph("d")])
        #expect(splitAtFirstRule([.paragraph("a"), .rule]).detail.isEmpty)
    }

    @Test func empty() {
        #expect(splitAtFirstRule([]).summary.isEmpty)
        #expect(splitAtFirstRule([]).detail.isEmpty)
    }
}
