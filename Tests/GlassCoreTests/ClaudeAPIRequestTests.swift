import Testing
import Foundation
import Synchronization
@testable import GlassCore

/// Serves canned responses chosen by the request's x-api-key; never touches the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let hits = Mutex<Int>(0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hits.withLock { $0 += 1 }
        let key = request.value(forHTTPHeaderField: "x-api-key") ?? ""
        let (status, body): (Int, String)
        switch key {
        case "k-ok": (status, body) = (200, (try? fixtureText("text", "sse")) ?? "")
        case "k-401": (status, body) = (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
        case "k-truncated": (status, body) = (200, "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n")
        default: (status, body) = (500, "")
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                   headerFields: ["content-type": status == 200 ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: c)
    }
}

/// Records whether any request was attempted; used only by the missing-key test.
final class NeverProtocol: URLProtocol, @unchecked Sendable {
    static let attempted = Mutex<Bool>(false)
    override class func canInit(with request: URLRequest) -> Bool { attempted.withLock { $0 = true }; return false }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

struct ClaudeAPIRequestTests {
    private func request(_ messages: [ChatMessage], effort: Effort = .low) -> ModelRequest {
        ModelRequest(system: "You are Glass.", messages: messages, model: "claude-sonnet-5-5", effort: effort)
    }

    private func bodyObject(_ req: URLRequest) throws -> [String: Any] {
        let data = try #require(req.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func urlAndHeaders() throws {
        let req = try ClaudeAPIBackend.makeURLRequest(request([ChatMessage(role: .user, content: [.text("hi")])]), apiKey: "sk-test")
        #expect(req.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(req.httpMethod == "POST")
        #expect(req.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(req.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01,thinking-binding-controls-2026-08-01")
        #expect(req.value(forHTTPHeaderField: "content-type") == "application/json")
    }

    @Test func workspaceHeaderOnlyWhenSet() throws {
        var r = request([])
        #expect(try ClaudeAPIBackend.makeURLRequest(r, apiKey: "k").value(forHTTPHeaderField: "anthropic-workspace-id") == nil)
        r.workspaceID = "  wrkspc_abc \n"
        #expect(try ClaudeAPIBackend.makeURLRequest(r, apiKey: "k").value(forHTTPHeaderField: "anthropic-workspace-id") == "wrkspc_abc")
    }

    @Test func systemIsCachedTextBlock() throws {
        let r = ModelRequest(system: "S", messages: [], model: "m", effort: .low)
        let req = try ClaudeAPIBackend.makeURLRequest(r, apiKey: "k")
        let body = String(decoding: try #require(req.httpBody), as: UTF8.self)
        #expect(body.contains(#""system":[{"type":"text","text":"S","cache_control":{"type":"ephemeral"}}]"#))
    }

    @Test func historyIsAutoCached() throws {
        let b = try bodyObject(try ClaudeAPIBackend.makeURLRequest(request([ChatMessage(role: .user, content: [.text("hi")])]), apiKey: "k"))
        let cache = try #require(b["cache_control"] as? [String: Any])
        #expect(cache.count == 1)
        #expect(cache["type"] as? String == "ephemeral")
    }

    @Test func bodyFields() throws {
        let req = try ClaudeAPIBackend.makeURLRequest(request([ChatMessage(role: .user, content: [.text("hi")])]), apiKey: "sk-test")
        let b = try bodyObject(req)
        #expect(b["stream"] as? Bool == true)
        #expect(b["model"] as? String == "claude-sonnet-5-5")
        #expect(b["max_tokens"] as? Int == 16000)
        let system = try #require(b["system"] as? [[String: Any]])
        #expect(system.count == 1)
        #expect(system[0]["text"] as? String == "You are Glass.")
        #expect(b["fallbacks"] as? String == "default")
        let thinking = try #require(b["thinking"] as? [String: Any])
        #expect(thinking["type"] as? String == "adaptive")
        let binding = try #require(thinking["block_binding"] as? [String: Any])
        #expect(binding["prefix_mismatch_behavior"] as? String == "drop_block")
        let output = try #require(b["output_config"] as? [String: Any])
        #expect(output["effort"] as? String == "low")
        let high = try bodyObject(try ClaudeAPIBackend.makeURLRequest(request([], effort: .high), apiKey: "k"))
        #expect((high["output_config"] as? [String: Any])?["effort"] as? String == "high")
    }

    @Test func imageEncodedBeforeText() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0x01])
        let req = try ClaudeAPIBackend.makeURLRequest(
            request([ChatMessage(role: .user, content: [.text("what is this?"), .imageJPEG(jpeg)])]), apiKey: "k")
        let b = try bodyObject(req)
        let msgs = try #require(b["messages"] as? [[String: Any]])
        #expect(msgs.count == 1)
        #expect(msgs[0]["role"] as? String == "user")
        let content = try #require(msgs[0]["content"] as? [[String: Any]])
        #expect(content.count == 2)
        #expect(content[0]["type"] as? String == "image")
        let source = try #require(content[0]["source"] as? [String: Any])
        #expect(source["type"] as? String == "base64")
        #expect(source["media_type"] as? String == "image/jpeg")
        #expect(source["data"] as? String == jpeg.base64EncodedString())
        #expect(content[1]["type"] as? String == "text")
        #expect(content[1]["text"] as? String == "what is this?")
    }

    @Test func rawBlockEmittedByteForByte() throws {
        let text = try fixtureText("thinking_block", "json").trimmingCharacters(in: .whitespacesAndNewlines)
        let block = try JSONValue(parsing: Data(text.utf8))
        let req = try ClaudeAPIBackend.makeURLRequest(request([
            ChatMessage(role: .user, content: [.text("q")]),
            ChatMessage(role: .assistant, content: [.raw(block)]),
            ChatMessage(role: .user, content: [.text("q2")]),
        ]), apiKey: "k")
        let body = String(decoding: try #require(req.httpBody), as: UTF8.self)
        #expect(body.contains(#""role":"assistant","content":["# + text + "]"))
    }

    @Test func emptyKeyThrows() {
        #expect(throws: BackendError.missingAPIKey) {
            try ClaudeAPIBackend.makeURLRequest(request([]), apiKey: "")
        }
    }

    @Test func missingKeyThrowsBeforeNetwork() async throws {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [NeverProtocol.self]
        let backend = ClaudeAPIBackend(apiKey: { nil }, session: URLSession(configuration: c))
        await #expect(throws: BackendError.missingAPIKey) {
            for try await _ in backend.stream(request([ChatMessage(role: .user, content: [.text("hi")])])) {}
        }
        #expect(NeverProtocol.attempted.withLock { $0 } == false)
    }

    @Test func streamsThroughStubbedSession() async throws {
        let backend = ClaudeAPIBackend(apiKey: { "k-ok" }, session: StubProtocol.session())
        var events: [BackendEvent] = []
        for try await e in backend.stream(request([ChatMessage(role: .user, content: [.text("hi")])])) { events.append(e) }
        #expect(events.prefix(2) == [.textDelta("Hello"), .textDelta(", world")])
        guard case .completed = events.last else { Issue.record("no completed"); return }
    }

    @Test func nonSuccessStatusMapsBodyToError() async throws {
        let backend = ClaudeAPIBackend(apiKey: { "k-401" }, session: StubProtocol.session())
        await #expect(throws: BackendError.http(status: 401, message: "Invalid API key — check Settings › API key")) {
            for try await _ in backend.stream(request([])) {}
        }
    }

    @Test func truncatedStreamThrows() async throws {
        let backend = ClaudeAPIBackend(apiKey: { "k-truncated" }, session: StubProtocol.session())
        await #expect(throws: BackendError.stream("The Claude API response ended unexpectedly")) {
            for try await _ in backend.stream(request([])) {}
        }
    }

    @Test func errorMapping() {
        #expect(ClaudeAPIBackend.errorMessage(status: 401, body: #"{"error":{"message":"invalid x-api-key"}}"#)
                == .http(status: 401, message: "Invalid API key — check Settings › API key"))
        guard case .http(429, let m429) = ClaudeAPIBackend.errorMessage(status: 429, body: "") else { Issue.record("429"); return }
        #expect(m429.contains("Rate limited"))
        for s in [500, 502, 503, 529] {
            #expect(ClaudeAPIBackend.errorMessage(status: s, body: "<html>")
                    == .http(status: s, message: "Anthropic API is overloaded or down; try again"))
        }
        #expect(ClaudeAPIBackend.errorMessage(status: 400, body: #"{"type":"error","error":{"type":"invalid_request_error","message":"max_tokens too large"}}"#)
                == .http(status: 400, message: "max_tokens too large"))
        #expect(ClaudeAPIBackend.errorMessage(status: 404, body: "nope") == .http(status: 404, message: "HTTP 404"))
    }

    @Test func errorDescriptionsAreUserFacing() {
        #expect(BackendError.http(status: 429, message: "Rate limited").errorDescription == "Rate limited")
        #expect(BackendError.stream("Overloaded").errorDescription == "Overloaded")
        #expect(BackendError.missingAPIKey.errorDescription?.isEmpty == false)
    }
}
