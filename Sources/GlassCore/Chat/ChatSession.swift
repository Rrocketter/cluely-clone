import Foundation

/// Append-only conversation: earlier messages are never mutated, so assistant turns
/// (with thinking signatures) replay verbatim on the next request.
public struct ChatSession: Sendable {
    public let system: String
    public private(set) var messages: [ChatMessage] = []

    public init(system: String) { self.system = system }

    public mutating func appendUser(_ c: [ContentBlock]) {
        messages.append(ChatMessage(role: .user, content: c))
    }

    public mutating func appendAssistant(_ m: ChatMessage) {
        messages.append(m)
    }

    /// Number of user turns.
    public var turnCount: Int { messages.filter { $0.role == .user }.count }
}
