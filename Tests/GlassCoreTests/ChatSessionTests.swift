import Testing
import Foundation
@testable import GlassCore

struct ChatSessionTests {
    @Test func appendOnlyPreservesEarlierMessages() throws {
        var s = ChatSession(system: "sys")
        #expect(s.system == "sys")
        #expect(s.turnCount == 0)
        s.appendUser([.imageJPEG(Data([1, 2, 3])), .text("q1")])
        let thinking = try JSONValue(parsing: Data(#"{"type":"thinking","thinking":"t","signature":"s"}"#.utf8))
        let assistant = ChatMessage(role: .assistant, content: [.raw(thinking), .raw(.object([.init(key: "type", value: .string("text")), .init(key: "text", value: .string("a1"))]))])
        s.appendAssistant(assistant)
        let snapshot = s.messages
        s.appendUser([.text("q2")])
        #expect(Array(s.messages.prefix(2)) == snapshot)
        #expect(s.messages.count == 3)
        #expect(s.messages[1] == assistant)
        #expect(s.messages[2] == ChatMessage(role: .user, content: [.text("q2")]))
        #expect(s.turnCount == 2)
    }
}
