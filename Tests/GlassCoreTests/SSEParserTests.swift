import Testing
import Foundation
@testable import GlassCore

func fixtureText(_ name: String, _ ext: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

struct SSEParserTests {
    private func run(_ fixture: String) throws -> [BackendEvent] {
        var parser = SSEParser()
        var events: [BackendEvent] = []
        for line in try fixtureText(fixture, "sse").components(separatedBy: "\n") {
            events += try parser.feed(line: line)
        }
        return events
    }

    /// The live API pads data lines with trailing spaces after the JSON object.
    @Test func trailingWhitespaceAfterJSONIsAccepted() throws {
        var parser = SSEParser()
        _ = try parser.feed(line: #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}  "#)
        let events = try parser.feed(line: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"OK"}}           "#)
        #expect(events == [.textDelta("OK")])
    }

    @Test func textDeltasInOrderThenCompleted() throws {
        let events = try run("text")
        #expect(events.count == 3)
        #expect(events[0] == .textDelta("Hello"))
        #expect(events[1] == .textDelta(", world"))
        guard case .completed(let msg, let stop) = events[2] else { Issue.record("no completed"); return }
        #expect(msg.role == .assistant)
        #expect(stop == "end_turn")
        #expect(msg.content.count == 1)
        guard case .raw(let block) = msg.content[0] else { Issue.record("not raw"); return }
        #expect(block.serialized == #"{"type":"text","text":"Hello, world"}"#)
    }

    @Test func thinkingIsHiddenAndReplayedVerbatim() throws {
        let events = try run("thinking")
        #expect(events.first == .textDelta("Answer: 42"))
        #expect(events.count == 2)
        guard case .completed(let msg, _) = events.last else { Issue.record("no completed"); return }
        let raws: [String] = msg.content.compactMap {
            if case .raw(let v) = $0 { return v.serialized } else { return nil }
        }
        #expect(raws == [
            #"{"type":"thinking","thinking":"Let me think about \"quotes\".","signature":"EqQBCkgIARABGAIiQ+sig=="}"#,
            #"{"type":"redacted_thinking","data":"EmwKAhgBEgy3va3pzix/LafPsn4aDFIT2Xlxh0L5L8rLVyIwxtE3rAFBa8cr3qpPkNRj2YfWXGmKDxH4mPnZ5sQ7vB5URj"}"#,
            #"{"type":"text","text":"Answer: 42"}"#,
        ])
        #expect(msg.content.count == 3)
    }

    @Test func maxTokensStopReasonSurfacesOnCompleted() throws {
        var p = SSEParser()
        _ = try p.feed(line: #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
        _ = try p.feed(line: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hal"}}"#)
        _ = try p.feed(line: #"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens","stop_sequence":null}}"#)
        let events = try p.feed(line: #"data: {"type":"message_stop"}"#)
        guard case .completed(_, let stop)? = events.first else { Issue.record("no completed"); return }
        #expect(stop == "max_tokens")
    }

    @Test func refusalThrows() throws {
        do { _ = try run("refusal"); Issue.record("expected throw") } catch let e as BackendError {
            guard case .refused = e else { Issue.record("wrong error \(e)"); return }
        }
    }

    @Test func errorEventThrowsStream() throws {
        #expect(throws: BackendError.stream("Overloaded")) { try run("error") }
    }

    @Test func pingBlankAndEventLinesIgnored() throws {
        var p = SSEParser()
        #expect(try p.feed(line: "") == [])
        #expect(try p.feed(line: "event: ping") == [])
        #expect(try p.feed(line: #"data: {"type":"ping"}"#) == [])
        #expect(try p.feed(line: ": comment") == [])
        #expect(p.isComplete == false)
    }

    @Test func malformedDataThrowsStream() {
        var p = SSEParser()
        #expect(throws: BackendError.self) { try p.feed(line: "data: {not json") }
    }

    @Test func hugeBlockIndexThrowsInsteadOfTrapping() {
        var p = SSEParser()
        let start = #"data: {"type":"content_block_start","index":1e300,"content_block":{"type":"text","text":""}}"#
        #expect(throws: BackendError.stream("Malformed content block from the Claude API")) { try p.feed(line: start) }
        var q = SSEParser()
        _ = try? q.feed(line: #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
        let delta = #"data: {"type":"content_block_delta","index":1.5,"delta":{"type":"text_delta","text":"x"}}"#
        #expect(throws: BackendError.stream("Malformed content delta from the Claude API")) { try q.feed(line: delta) }
    }
}

struct JSONValueTests {
    @Test func roundTripsByteForByte() throws {
        let text = try fixtureText("thinking_block", "json").trimmingCharacters(in: .whitespacesAndNewlines)
        let value = try JSONValue(parsing: Data(text.utf8))
        #expect(value.serialized == text)
    }

    @Test func preservesKeyOrder() throws {
        let v = try JSONValue(parsing: Data(#"{"b":1,"a":2}"#.utf8))
        #expect(v.serialized == #"{"b":1,"a":2}"#)
        #expect(v["a"] == .number(2))
    }

    @Test func notCodableSoOnlyOrderedSerializerExists() {
        #expect(!(JSONValue.self is any Encodable.Type))
        #expect(!(JSONValue.self is any Decodable.Type))
    }
}
