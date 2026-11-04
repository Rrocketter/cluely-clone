import Testing
@testable import GlassCore

@Suite struct QuestionDetectorTests {
    @Test func questions() {
        #expect(QuestionDetector.isQuestion("So what's your experience with Kubernetes?"))
        #expect(QuestionDetector.isQuestion("Walk me through your last project"))
        #expect(QuestionDetector.isQuestion("Tell me about a time you failed"))
        #expect(QuestionDetector.isQuestion("Can you explain recursion"))
        // Accepted false positive: starts with an opener and has 4+ words.
        #expect(QuestionDetector.isQuestion("What a great day it is today"))
    }

    @Test func nonQuestions() {
        #expect(!QuestionDetector.isQuestion("Why?"))
        #expect(!QuestionDetector.isQuestion("I think that's great."))
        #expect(!QuestionDetector.isQuestion("how are you"))
        #expect(!QuestionDetector.isQuestion("That sounds great."))
        #expect(!QuestionDetector.isQuestion("Whatever you think is fine by me"))
    }

    @Test func lastSentenceOfMergedLine() {
        #expect(QuestionDetector.isQuestion("Thanks for joining us today. Tell me about yourself"))
        #expect(!QuestionDetector.isQuestion("Thanks for joining us today. Okay that is fine."))
    }

    @Test func normalized() {
        #expect(QuestionDetector.normalized("  So,  What's your   name?! ") == "so what's your name")
    }
}
