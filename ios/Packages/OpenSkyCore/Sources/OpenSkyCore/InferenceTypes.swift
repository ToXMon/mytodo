// Wire types shared by the gateway and both providers.
import Foundation

// MARK: - JSON

/// A strict JSON value. Booleans never decode as numbers or the reverse.
public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self {
            return fields[key]
        }
        return nil
    }

    public var stringValue: String? {
        if case .string(let value) = self {
            return value
        }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self {
            return value
        }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self {
            return value
        }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self {
            return value
        }
        return nil
    }
}

// MARK: - Transport and keys

public enum ProviderID: String, Sendable, Equatable, Hashable {
    case surplusIntelligence
    case akashML
}

public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data
    public var timeout: TimeInterval

    public init(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data,
        timeout: TimeInterval
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// Case-insensitive header lookup.
    public func header(_ name: String) -> String? {
        let wanted = name.lowercased()
        for (key, value) in headers where key.lowercased() == wanted {
            return value
        }
        return nil
    }
}

/// The only errors a transport should throw. They carry no request data.
public enum TransportError: Error, Equatable, Sendable {
    case timeout
    case connection
}

/// All network I/O goes through this. Tests inject a mock; the app injects
/// `URLSessionTransport` or its own streaming implementation.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// Supplies API keys at call time. Keys are never hard-coded and never logged.
public protocol APIKeyProvider: Sendable {
    func apiKey(for provider: ProviderID) async throws -> String
}

// MARK: - Requests

public struct ChatMessage: Sendable, Equatable, Encodable {
    public enum Role: String, Sendable, Equatable, Encodable {
        case system
        case user
        case assistant
    }

    public enum Part: Sendable, Equatable {
        case text(String)
        /// A downscaled screen frame as a `data:` URL.
        case image(dataURL: String)
    }

    public let role: Role
    public let parts: [Part]

    public init(role: Role, parts: [Part]) {
        self.role = role
        self.parts = parts
    }

    public init(role: Role, text: String) {
        self.init(role: role, parts: [.text(text)])
    }

    /// True for anything that can hold a screen frame or a user transcript:
    /// every user-role message and every image.
    public var carriesUserData: Bool {
        if role == .user {
            return true
        }
        for part in parts {
            if case .image = part {
                return true
            }
        }
        return false
    }

    private enum CodingKeys: String, CodingKey {
        case role
        case content
    }

    private enum PartKeys: String, CodingKey {
        case type
        case text
        case imageURL = "image_url"
    }

    private enum ImageKeys: String, CodingKey {
        case url
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        if parts.count == 1, case .text(let text) = parts[0] {
            try container.encode(text, forKey: .content)
            return
        }
        var list = container.nestedUnkeyedContainer(forKey: .content)
        for part in parts {
            var item = list.nestedContainer(keyedBy: PartKeys.self)
            switch part {
            case .text(let text):
                try item.encode("text", forKey: .type)
                try item.encode(text, forKey: .text)
            case .image(let dataURL):
                try item.encode("image_url", forKey: .type)
                var image = item.nestedContainer(keyedBy: ImageKeys.self, forKey: .imageURL)
                try image.encode(dataURL, forKey: .url)
            }
        }
    }
}

/// The only tool shape this package can emit: an OpenAI JSON-schema function
/// tool. The `type` is fixed to "function" when encoding, so
/// `computer_20241022`, `text_editor_20241022` and `bash_20241022` cannot be
/// represented.
public struct FunctionTool: Sendable, Equatable, Encodable {
    public let name: String
    public let description: String
    /// A JSON Schema object.
    public let parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case function
    }

    private enum FunctionKeys: String, CodingKey {
        case name
        case description
        case parameters
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("function", forKey: .type)
        var function = container.nestedContainer(keyedBy: FunctionKeys.self, forKey: .function)
        try function.encode(name, forKey: .name)
        try function.encode(description, forKey: .description)
        try function.encode(parameters, forKey: .parameters)
    }
}

public struct InferenceRequest: Sendable, Equatable {
    public var messages: [ChatMessage]
    public var tools: [FunctionTool]
    public var maxTokens: Int?

    public init(messages: [ChatMessage], tools: [FunctionTool] = [], maxTokens: Int? = nil) {
        self.messages = messages
        self.tools = tools
        self.maxTokens = maxTokens
    }

    public var carriesUserData: Bool {
        messages.contains(where: { $0.carriesUserData })
    }
}

/// The chat-completions body. It has no `store` and no
/// `prompt_cache_retention` property, so neither can be sent.
struct ChatCompletionBody: Encodable {
    struct StreamOptions: Encodable {
        let includeUsage: Bool

        private enum CodingKeys: String, CodingKey {
            case includeUsage = "include_usage"
        }
    }

    struct SurplusRouteOptions: Encodable {
        let maxLatencyMs: Int

        private enum CodingKeys: String, CodingKey {
            case maxLatencyMs = "max_latency_ms"
        }
    }

    let model: String
    let messages: [ChatMessage]
    let tools: [FunctionTool]?
    let maxTokens: Int?
    let reasoningEffort: String?
    let siRoute: SurplusRouteOptions?
    let stream: Bool
    let streamOptions: StreamOptions

    private enum CodingKeys: String, CodingKey {
        case model
        case messages
        case tools
        case maxTokens = "max_tokens"
        case reasoningEffort = "reasoning_effort"
        case siRoute = "si_route"
        case stream
        case streamOptions = "stream_options"
    }

    init(
        request: InferenceRequest,
        model: String,
        reasoningEffort: String?,
        maxLatencyMs: Int?
    ) {
        self.model = model
        self.messages = request.messages
        self.tools = request.tools.isEmpty ? nil : request.tools
        self.maxTokens = request.maxTokens
        self.reasoningEffort = reasoningEffort
        if let maxLatencyMs {
            self.siRoute = SurplusRouteOptions(maxLatencyMs: maxLatencyMs)
        } else {
            self.siRoute = nil
        }
        self.stream = true
        self.streamOptions = StreamOptions(includeUsage: true)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

// MARK: - Responses

public struct ToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    /// The raw JSON arguments string. Pass it to `ActionGuard.review`.
    public let arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct TokenUsage: Sendable, Equatable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let cachedPromptTokens: Int?

    public init(
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int,
        cachedPromptTokens: Int? = nil
    ) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.cachedPromptTokens = cachedPromptTokens
    }
}

/// Response telemetry headers. Holds no prompt text, transcripts or frames.
public struct ResponseTelemetry: Sendable, Equatable {
    public let buyerCostMicro: Int?
    public let servedBy: String?
    public let attempts: Int?
    public let inferenceID: String?

    public init(buyerCostMicro: Int?, servedBy: String?, attempts: Int?, inferenceID: String?) {
        self.buyerCostMicro = buyerCostMicro
        self.servedBy = servedBy
        self.attempts = attempts
        self.inferenceID = inferenceID
    }

    /// Parses `x-si-buyer-cost-micro`, `x-si-served-by`, `x-si-attempts` and
    /// `Inference-Id`. Header names are matched case-insensitively.
    public init(response: HTTPResponse) {
        func text(_ name: String) -> String? {
            guard let value = response.header(name)?
                .trimmingCharacters(in: .whitespaces), !value.isEmpty else {
                return nil
            }
            return value
        }
        self.buyerCostMicro = text("x-si-buyer-cost-micro").flatMap { Int($0) }
        self.servedBy = text("x-si-served-by")
        self.attempts = text("x-si-attempts").flatMap { Int($0) }
        self.inferenceID = text("Inference-Id")
    }
}

/// One provider's answer to one request.
struct CompletionPayload: Sendable, Equatable {
    let text: String
    let toolCalls: [ToolCall]
    let usage: TokenUsage?
    let telemetry: ResponseTelemetry
    let status: Int
}

public enum InferenceError: Error, Equatable, Sendable {
    /// The AI consent gate has not been accepted. No request was sent.
    case consentRequired
    case http(status: Int, code: String?, retryAfter: TimeInterval?)
    case timeout
    case transport
    case malformedResponse
    case invalidBaseURL
    /// AkashML refused locally: the model is Community-Hosted or its
    /// data-policy metadata is missing. No request was sent.
    case communityHostedModelBlocked(model: String, policy: AkashHostingPolicy)
    /// The route is inside a Retry-After window. No request was sent.
    case coolingDown(until: Date)
    /// Every step of the bounded route plan failed. Errors are in plan order.
    case allRoutesFailed([InferenceError])

    /// HTTP statuses that move a turn on to the tier's failover target.
    public static let failoverStatuses: Set<Int> = [404, 408, 429, 500, 502, 503, 504, 529]

    public var allowsFailover: Bool {
        switch self {
        case .http(let status, _, _):
            return Self.failoverStatuses.contains(status)
        case .timeout, .transport, .malformedResponse, .coolingDown:
            return true
        case .consentRequired, .invalidBaseURL, .communityHostedModelBlocked, .allRoutesFailed:
            return false
        }
    }

    public var retryAfter: TimeInterval? {
        if case .http(_, _, let retryAfter) = self {
            return retryAfter
        }
        return nil
    }
}

// MARK: - One request/response exchange

enum ChatCompletionExchange {
    static func endpoint(base: URL, path: String) throws -> URL {
        var text = base.absoluteString
        while text.hasSuffix("/") {
            text.removeLast()
        }
        guard let url = URL(string: text + path), url.scheme != nil, url.host != nil else {
            throw InferenceError.invalidBaseURL
        }
        return url
    }

    static func send(
        _ request: HTTPRequest,
        over transport: any HTTPTransport
    ) async throws -> CompletionPayload {
        let response = try await raw(request, over: transport)
        var parser = SSEParser()
        var accumulator = ChatStreamAccumulator()
        var events = parser.feed(response.body)
        events.append(contentsOf: parser.finish())
        eventLoop: for event in events {
            switch event {
            case .data(let payload):
                try accumulator.consume(payload)
            case .done:
                break eventLoop
            }
        }
        guard accumulator.chunkCount > 0 else {
            throw InferenceError.malformedResponse
        }
        return CompletionPayload(
            text: accumulator.text,
            toolCalls: accumulator.toolCalls,
            usage: accumulator.usage,
            telemetry: ResponseTelemetry(response: response),
            status: response.status
        )
    }

    /// Sends and maps every failure to `InferenceError`. Returns 2xx only.
    static func raw(
        _ request: HTTPRequest,
        over transport: any HTTPTransport
    ) async throws -> HTTPResponse {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as TransportError {
            switch error {
            case .timeout:
                throw InferenceError.timeout
            case .connection:
                throw InferenceError.transport
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw InferenceError.transport
        }
        guard (200..<300).contains(response.status) else {
            throw InferenceError.http(
                status: response.status,
                code: errorCode(in: response.body),
                retryAfter: retryAfter(in: response)
            )
        }
        return response
    }

    /// Reads `error.code` (or `error.type`) from an OpenAI-style error body.
    static func errorCode(in body: Data) -> String? {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: body),
              let error = root["error"] else {
            return nil
        }
        return error["code"]?.stringValue ?? error["type"]?.stringValue
    }

    /// Retry-After in delta-seconds. The HTTP-date form is not supported.
    static func retryAfter(in response: HTTPResponse) -> TimeInterval? {
        guard let text = response.header("Retry-After")?
            .trimmingCharacters(in: .whitespaces),
            let seconds = Double(text), seconds.isFinite, seconds >= 0 else {
            return nil
        }
        return seconds
    }
}
