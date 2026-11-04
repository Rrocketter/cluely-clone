import Foundation

public enum ContentBlock: Equatable, Sendable {
    case text(String)
    case imageJPEG(Data)
    /// An assistant block replayed verbatim (thinking with signature, redacted_thinking, text…).
    case raw(JSONValue)
}

public struct ChatMessage: Equatable, Sendable {
    public enum Role: String, Sendable { case user, assistant }
    public var role: Role
    public var content: [ContentBlock]
    public init(role: Role, content: [ContentBlock]) { self.role = role; self.content = content }
}

public struct ModelRequest: Sendable {
    public var system: String
    public var messages: [ChatMessage]
    public var model: String
    public var effort: Effort
    public var maxTokens: Int = 16000
    public var workspaceID: String = ""

    public init(system: String, messages: [ChatMessage], model: String, effort: Effort, maxTokens: Int = 16000, workspaceID: String = "") {
        self.system = system
        self.messages = messages
        self.model = model
        self.effort = effort
        self.maxTokens = maxTokens
        self.workspaceID = workspaceID
    }
}

public enum BackendEvent: Equatable, Sendable {
    case textDelta(String)
    /// `stopReason` is the API's `stop_reason` (e.g. "end_turn", "max_tokens") when known.
    case completed(assistant: ChatMessage, stopReason: String? = nil)
}

public enum BackendError: Error, Equatable, LocalizedError {
    case missingAPIKey
    case http(status: Int, message: String)
    case refused(String)
    case stream(String)
    case cliNotFound(String)
    case cliFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey: "No API key — add one in Settings › API key"
        case .http(_, let m), .refused(let m), .stream(let m), .cliNotFound(let m), .cliFailed(let m): m
        }
    }
}

public protocol ModelBackend: Sendable {
    func stream(_ r: ModelRequest) -> AsyncThrowingStream<BackendEvent, Error>
}
