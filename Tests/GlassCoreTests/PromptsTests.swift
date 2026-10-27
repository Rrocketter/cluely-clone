import Testing
import Foundation
@testable import GlassCore

struct PromptsTests {
    @Test func systemUsesBuiltInAndSuffix() {
        var s = Settings()
        s.selectedPreset = .interview
        let sys = PromptBuilder.system(settings: s)
        #expect(sys == PromptPreset.builtIn(.interview) + "\n\n" + PromptPreset.formatSuffix)
        #expect(PromptPreset.formatSuffix == "Be as brief as possible: no preamble, no restating the question, no closing remarks. If the answer is code, reply with only the optimal solution in one fenced code block and nothing else. Otherwise give 2–4 terse bullet points; add a line containing only --- and then detail only if it is essential.")
    }

    @Test func systemWithoutContextUnchanged() {
        let s = Settings()
        #expect(PromptBuilder.system(settings: s) == PromptPreset.builtIn(s.selectedPreset) + "\n\n" + PromptPreset.formatSuffix)
    }

    @Test func systemIncludesResumeThenCompanyBeforeFormatSuffix() throws {
        var s = Settings()
        s.resumeContext = " R \n"
        s.companyContext = "C"
        let sys = PromptBuilder.system(settings: s)
        let r = try #require(sys.range(of: "<resume>\nR\n</resume>"))
        let c = try #require(sys.range(of: "<company>\nC\n</company>"))
        #expect(r.upperBound <= c.lowerBound)
        #expect(sys.hasSuffix(PromptPreset.formatSuffix))
        #expect(sys.hasPrefix(PromptPreset.builtIn(s.selectedPreset) + "\n\nMy background (resume). Use it for anything about my experience, and never invent experience that isn't in it:\n<resume>"))
        #expect(sys.contains("</resume>\n\nThe company and role I'm interviewing for. Tailor answers to it:\n<company>"))
    }

    @Test func whitespaceOnlyContextIsOmitted() {
        var s = Settings()
        s.resumeContext = "  \n"
        s.companyContext = "\t "
        let sys = PromptBuilder.system(settings: s)
        #expect(!sys.contains("<resume>"))
        #expect(!sys.contains("<company>"))
        #expect(sys == PromptBuilder.system(settings: Settings()))
    }

    @Test func systemUsesOverride() {
        var s = Settings()
        s.selectedPreset = .sales
        s.presetTexts[.sales] = "Custom sales text"
        let sys = PromptBuilder.system(settings: s)
        #expect(sys == "Custom sales text\n\n" + PromptPreset.formatSuffix)
        #expect(sys.hasSuffix(PromptPreset.formatSuffix))
    }

    @Test func builtInsAreDistinctAndNonEmpty() {
        let texts = PresetID.allCases.map { PromptPreset.builtIn($0) }
        #expect(texts.allSatisfy { !$0.isEmpty })
        #expect(Set(texts).count == texts.count)
        #expect(PromptPreset.builtIn(.interview).hasPrefix("You are helping me in a live job interview"))
    }

    @Test func screenWithoutQuestionUsesDefault() {
        let img = Data([1, 2])
        let c = PromptBuilder.userContent(kind: .screen(question: nil), screenshot: img, transcript: "")
        #expect(c == [.imageJPEG(img), .text("Solve or explain what is on screen.")])
        let w = PromptBuilder.userContent(kind: .screen(question: "  \n"), screenshot: img, transcript: "")
        #expect(w == c)
    }

    @Test func screenWithQuestion() {
        let img = Data([1])
        let c = PromptBuilder.userContent(kind: .screen(question: "What is this?"), screenshot: img, transcript: "")
        #expect(c == [.imageJPEG(img), .text("What is this?")])
        #expect(PromptBuilder.userContent(kind: .screen(question: "Q"), screenshot: nil, transcript: "") == [.text("Q")])
    }

    @Test func screenNothingToSend() {
        #expect(PromptBuilder.userContent(kind: .screen(question: nil), screenshot: nil, transcript: "x") == nil)
    }

    @Test func sayEmptyTranscriptNoScreenshotIsNil() {
        #expect(PromptBuilder.userContent(kind: .say, screenshot: nil, transcript: "") == nil)
        #expect(PromptBuilder.userContent(kind: .say, screenshot: nil, transcript: " \n ") == nil)
    }

    @Test func sayEmptyTranscriptWithScreenshot() throws {
        let img = Data([9])
        let c = try #require(PromptBuilder.userContent(kind: .say, screenshot: img, transcript: ""))
        #expect(c.count == 2)
        #expect(c[0] == .imageJPEG(img))
        guard case .text(let t) = c[1] else { Issue.record("expected text"); return }
        #expect(t.contains("(nothing heard yet)"))
    }

    @Test func sayWithTranscript() {
        let tail = "\nthem: hi\n\nGive me what to say next, in first person, speakable."
        let c = PromptBuilder.userContent(kind: .say, screenshot: nil, transcript: "them: hi")
        #expect(c == [.text("Transcript of the last 3 minutes (them = other people, me = me):" + tail)])
        let c5 = PromptBuilder.userContent(kind: .say, screenshot: nil, transcript: "them: hi", minutes: 5)
        #expect(c5 == [.text("Transcript of the last 5 minutes (them = other people, me = me):" + tail)])
    }
}
