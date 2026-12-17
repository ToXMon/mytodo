// Server-sent events parsing for streamed chat completions.
import Foundation

public enum SSEEvent: Sendable, Equatable {
    /// The joined `data:` lines of one event.
    case data(String)
    /// The `data: [DONE]` sentinel.
    case done
}

/// Incremental SSE parser. Feed it network buffers of any size: lines and
/// multi-byte characters may be split anywhere. Lines end in LF or CRLF.
/// Comment and keep-alive lines (starting with ":") and the `event`, `id`
/// and `retry` fields are ignored.
public struct SSEParser: Sendable {
    private var pending: [UInt8] = []
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(_ chunk: Data) -> [SSEEvent] {
        pending.append(contentsOf: chunk)
        var events: [SSEEvent] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            var line = Array(pending[0..<newline])
            pending.removeSubrange(0...newline)
            if line.last == 0x0D {
                line.removeLast()
            }
            process(String(decoding: line, as: UTF8.self), into: &events)
        }
        return events
    }

    /// Call once at end of stream to flush an event with no trailing blank line.
    public mutating func finish() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !pending.isEmpty {
            var line = pending
            pending = []
            if line.last == 0x0D {
                line.removeLast()
            }
            process(String(decoding: line, as: UTF8.self), into: &events)
        }
        dispatch(into: &events)
        return events
    }

    private mutating func process(_ line: String, into events: inout [SSEEvent]) {
        if line.isEmpty {
            dispatch(into: &events)
            return
        }
        if line.hasPrefix(":") {
            return
        }
        guard line.hasPrefix("data:") else {
            return
        }
        var value = line.dropFirst(5)
        if value.hasPrefix(" ") {
            value = value.dropFirst()
        }
        dataLines.append(String(value))
    }

    private mutating func dispatch(into events: inout [SSEEvent]) {
        guard !dataLines.isEmpty else {
            return
        }
        let payload = dataLines.joined(separator: "\n")
        dataLines = []
        events.append(payload == "[DONE]" ? .done : .data(payload))
    }
}

/// Folds chat-completion chunks into text, tool calls and the final usage.
struct ChatStreamAccumulator {
    private(set) var text = ""
    private(set) var usage: TokenUsage?
    private(set) var chunkCount = 0
    private var partialCalls: [Int: PartialToolCall] = [:]

    var toolCalls: [ToolCall] {
        var calls: [ToolCall] = []
        for index in partialCalls.keys.sorted() {
            if let call = partialCalls[index] {
                calls.append(ToolCall(id: call.id, name: call.name, arguments: call.arguments))
            }
        }
        return calls
    }

    mutating func consume(_ payload: String) throws {
        let chunk: StreamChunk
        do {
            chunk = try JSONDecoder().decode(StreamChunk.self, from: Data(payload.utf8))
        } catch {
            throw InferenceError.malformedResponse
        }
        chunkCount += 1
        for choice in chunk.choices ?? [] {
            if let content = choice.delta?.content {
                text += content
            }
            for delta in choice.delta?.toolCalls ?? [] {
                let index = delta.index ?? 0
                var call = partialCalls[index] ?? PartialToolCall()
                if let id = delta.id {
                    call.id = id
                }
                if let name = delta.function?.name {
                    call.name += name
                }
                if let arguments = delta.function?.arguments {
                    call.arguments += arguments
                }
                partialCalls[index] = call
            }
        }
        // The usage chunk arrives last, with an empty `choices` array.
        if let usage = chunk.usage {
            let prompt = usage.promptTokens ?? 0
            let completion = usage.completionTokens ?? 0
            self.usage = TokenUsage(
                promptTokens: prompt,
                completionTokens: completion,
                totalTokens: usage.totalTokens ?? (prompt + completion),
                cachedPromptTokens: usage.promptTokensDetails?.cachedTokens
            )
        }
    }
}

private struct PartialToolCall {
    var id = ""
    var name = ""
    var arguments = ""
}

private struct StreamChunk: Decodable {
    let choices: [StreamChoice]?
    let usage: StreamUsage?
}

private struct StreamChoice: Decodable {
    let delta: StreamDelta?
}

private struct StreamDelta: Decodable {
    let content: String?
    let toolCalls: [StreamToolCallDelta]?

    private enum CodingKeys: String, CodingKey {
        case content
        case toolCalls = "tool_calls"
    }
}

private struct StreamToolCallDelta: Decodable {
    let index: Int?
    let id: String?
    let function: StreamFunctionDelta?
}

private struct StreamFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

private struct StreamUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
    let promptTokensDetails: StreamUsageDetails?

    private enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case promptTokensDetails = "prompt_tokens_details"
    }
}

private struct StreamUsageDetails: Decodable {
    let cachedTokens: Int?

    private enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
    }
}
