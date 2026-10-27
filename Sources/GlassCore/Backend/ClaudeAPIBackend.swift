import Foundation

/// Streams from the Anthropic Messages API (`api.anthropic.com` only).
public struct ClaudeAPIBackend: ModelBackend {
    private let apiKey: @Sendable () -> String?
    private let session: URLSession

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let betas = "server-side-fallback-2026-07-01,thinking-binding-controls-2026-08-01"

    public init(apiKey: @escaping @Sendable () -> String?, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    public static func makeURLRequest(_ r: ModelRequest, apiKey: String) throws -> URLRequest {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BackendError.missingAPIKey
        }
        let body = JSONValue.obj([
            "model": .string(r.model),
            "max_tokens": .number(Double(r.maxTokens)),
            "stream": .bool(true),
            "system": .array([.obj([
                "type": .string("text"),
                "text": .string(r.system),
                "cache_control": .obj(["type": .string("ephemeral")]),
            ])]),
            "messages": .array(r.messages.map(encode)),
            // Automatic caching: the breakpoint follows the last cacheable block, so history is cached too.
            "cache_control": .obj(["type": .string("ephemeral")]),
            "thinking": .obj([
                "type": .string("adaptive"),
                "block_binding": .obj(["prefix_mismatch_behavior": .string("drop_block")]),
            ]),
            "output_config": .obj(["effort": .string(r.effort.rawValue)]),
            "fallbacks": .string("default"),
        ])
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue(betas, forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let workspace = r.workspaceID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !workspace.isEmpty { req.setValue(workspace, forHTTPHeaderField: "anthropic-workspace-id") }
        req.httpBody = Data(body.serialized.utf8)
        return req
    }

    private static func encode(_ m: ChatMessage) -> JSONValue {
        // User turns put images before text; assistant turns are replayed in original order.
        var blocks = m.content
        if m.role == .user {
            let images = blocks.filter { if case .imageJPEG = $0 { true } else { false } }
            let rest = blocks.filter { if case .imageJPEG = $0 { false } else { true } }
            blocks = images + rest
        }
        return .obj(["role": .string(m.role.rawValue), "content": .array(blocks.map(encode))])
    }

    private static func encode(_ b: ContentBlock) -> JSONValue {
        switch b {
        case .text(let s): .obj(["type": .string("text"), "text": .string(s)])
        case .imageJPEG(let d): .obj([
            "type": .string("image"),
            "source": .obj([
                "type": .string("base64"),
                "media_type": .string("image/jpeg"),
                "data": .string(d.base64EncodedString()),
            ]),
        ])
        case .raw(let v): v
        }
    }

    /// Maps a non-2xx response to a user-facing error.
    public static func errorMessage(status: Int, body: String) -> BackendError {
        let message: String
        switch status {
        case 401: message = "Invalid API key — check Settings › API key"
        case 429: message = "Rate limited — wait a moment and try again"
        case 500...599: message = "Anthropic API is overloaded or down; try again"
        default:
            let parsed = try? JSONValue(parsing: Data(body.utf8))
            message = parsed?["error"]?["message"]?.stringValue ?? "HTTP \(status)"
        }
        return .http(status: status, message: message)
    }

    public func stream(_ r: ModelRequest) -> AsyncThrowingStream<BackendEvent, Error> {
        let apiKey = self.apiKey
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let key = apiKey() else { throw BackendError.missingAPIKey }
                    let request = try Self.makeURLRequest(r, apiKey: key)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw BackendError.stream("No HTTP response from the Claude API")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 64 * 1024 { break }
                        }
                        throw Self.errorMessage(status: http.statusCode, body: String(decoding: body, as: UTF8.self))
                    }
                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        for event in try parser.feed(line: line) { continuation.yield(event) }
                    }
                    guard parser.isComplete else {
                        throw BackendError.stream("The Claude API response ended unexpectedly")
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
