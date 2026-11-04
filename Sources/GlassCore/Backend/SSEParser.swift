import Foundation

/// Line-based parser for the Messages API SSE stream. Keys off each `data:` payload's
/// JSON `type`; `event:` lines, comments, blank lines and pings are ignored.
/// Each content block is rebuilt from its `content_block_start` object plus deltas so the
/// assistant turn can be replayed verbatim; unrecognized block types are kept as-is.
public struct SSEParser: Sendable {
    private struct Block: Sendable {
        var index: Int
        var members: [JSONValue.Member]

        mutating func append(_ text: String, to key: String) {
            if let n = members.firstIndex(where: { $0.key == key }) {
                if case .string(let old) = members[n].value { members[n].value = .string(old + text) }
                else { members[n].value = .string(text) }
            } else {
                members.append(.init(key: key, value: .string(text)))
            }
        }
    }

    private var blocks: [Block] = []
    private var stopReason: String?
    /// True once `message_stop` has been seen and `.completed` emitted.
    public private(set) var isComplete = false

    static let refusalMessage = "Claude declined to answer this request."

    public init() {}

    public mutating func feed(line rawLine: String) throws -> [BackendEvent] {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        guard line.hasPrefix("data:") else { return [] }
        var payload = line.dropFirst(5)
        if payload.first == " " { payload = payload.dropFirst() }
        guard !payload.isEmpty else { return [] }

        let json: JSONValue
        do { json = try JSONValue(parsing: Data(payload.utf8)) }
        catch { throw BackendError.stream("Malformed response from the Claude API") }

        switch json["type"]?.stringValue {
        case "content_block_start":
            guard let index = json["index"]?.numberValue.flatMap({ Int(exactly: $0) }),
                  case .object(let members)? = json["content_block"] else {
                throw BackendError.stream("Malformed content block from the Claude API")
            }
            blocks.append(Block(index: index, members: members))
            return []

        case "content_block_delta":
            guard let index = json["index"]?.numberValue.flatMap({ Int(exactly: $0) }), let delta = json["delta"],
                  let n = blocks.lastIndex(where: { $0.index == index }) else {
                throw BackendError.stream("Malformed content delta from the Claude API")
            }
            switch delta["type"]?.stringValue {
            case "text_delta":
                let text = delta["text"]?.stringValue ?? ""
                blocks[n].append(text, to: "text")
                return text.isEmpty ? [] : [.textDelta(text)]
            case "thinking_delta":
                blocks[n].append(delta["thinking"]?.stringValue ?? "", to: "thinking")
            case "signature_delta":
                blocks[n].append(delta["signature"]?.stringValue ?? "", to: "signature")
            default:
                break // citations_delta / input_json_delta intentionally ignored: no tools or citations are requested.
            }
            return []

        case "message_delta":
            let reason = json["delta"]?["stop_reason"]?.stringValue
            if reason == "refusal" {
                throw BackendError.refused(Self.refusalMessage)
            }
            if let reason { stopReason = reason }
            return []

        case "message_stop":
            isComplete = true
            let content = blocks.sorted { $0.index < $1.index }.map { ContentBlock.raw(.object($0.members)) }
            return [.completed(assistant: ChatMessage(role: .assistant, content: content), stopReason: stopReason)]

        case "error":
            throw BackendError.stream(json["error"]?["message"]?.stringValue ?? "The Claude API reported an error")

        default: // message_start, content_block_stop, ping, unknown
            return []
        }
    }
}
