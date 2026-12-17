import Foundation
import XCTest
@testable import OpenSkyCore

/// Scripted transport: replies are returned in order and every request is
/// recorded. No real network is ever touched.
actor MockTransport: HTTPTransport {
    enum Reply: Sendable {
        case response(HTTPResponse)
        case failure(TransportError)
    }

    private var replies: [Reply]
    private var recorded: [HTTPRequest] = []

    init(_ replies: [Reply] = []) {
        self.replies = replies
    }

    var requests: [HTTPRequest] { recorded }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        recorded.append(request)
        guard !replies.isEmpty else {
            throw TransportError.connection
        }
        switch replies.removeFirst() {
        case .response(let response):
            return response
        case .failure(let error):
            throw error
        }
    }
}

struct StaticKeys: APIKeyProvider {
    func apiKey(for provider: ProviderID) async throws -> String {
        "test-key-\(provider.rawValue)"
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_000_000)

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        value = value.addingTimeInterval(seconds)
    }
}

enum Fixtures {
    static let surplusBase = "https://surplus.test"
    static let akashBase = "https://akash.test/v1"
    static let surplusHost = "surplus.test"
    static let akashHost = "akash.test"

    static let acceptedConsent = AIConsentState.accepted(
        disclosureVersion: AIConsentDisclosure.current.version,
        at: Date(timeIntervalSince1970: 0)
    )

    static let managedCatalog = AkashModelCatalog(policies: [
        AkashModel.gptOSS20B.rawValue: .managed,
        AkashModel.qwen4.rawValue: .managed,
        AkashModel.qwen38.rawValue: .managed,
        AkashModel.glm53.rawValue: .managed,
    ])

    static let streamBody = """
        : keep-alive

        data: {"choices":[{"delta":{"role":"assistant","content":"Hel"}}]}

        data: {"choices":[{"delta":{"content":"lo"}}]}

        data: {"choices":[],"usage":{"prompt_tokens":11,"completion_tokens":2,"total_tokens":13}}

        data: [DONE]


        """

    static func ok(headers: [String: String] = [:]) -> MockTransport.Reply {
        .response(HTTPResponse(status: 200, headers: headers, body: Data(streamBody.utf8)))
    }

    static func status(
        _ status: Int,
        code: String? = nil,
        retryAfter: String? = nil
    ) -> MockTransport.Reply {
        var headers: [String: String] = [:]
        if let retryAfter {
            headers["Retry-After"] = retryAfter
        }
        var body = Data()
        if let code {
            body = Data("{\"error\":{\"message\":\"m\",\"type\":\"t\",\"code\":\"\(code)\"}}".utf8)
        }
        return .response(HTTPResponse(status: status, headers: headers, body: body))
    }

    /// A request that carries a user transcript.
    static func userRequest(tools: [FunctionTool] = []) -> InferenceRequest {
        InferenceRequest(
            messages: [
                ChatMessage(role: .system, text: "You are a helper."),
                ChatMessage(role: .user, text: "what is on my screen"),
            ],
            tools: tools
        )
    }

    /// A request that carries a screen frame.
    static func frameRequest() -> InferenceRequest {
        InferenceRequest(messages: [
            ChatMessage(
                role: .user,
                parts: [.text("where do I tap"), .image(dataURL: "data:image/jpeg;base64,AAAA")]
            )
        ])
    }

    /// A request with no user content at all.
    static func syntheticRequest() -> InferenceRequest {
        InferenceRequest(messages: [ChatMessage(role: .system, text: "ping")])
    }

    static func surplus(_ transport: MockTransport, base: String = surplusBase) -> SurplusIntelligenceProvider {
        SurplusIntelligenceProvider(baseURL: URL(string: base), transport: transport, keys: StaticKeys())
    }

    static func akash(
        _ transport: MockTransport,
        catalog: AkashModelCatalog? = managedCatalog,
        base: String = akashBase
    ) -> AkashMLProvider {
        AkashMLProvider(
            baseURL: URL(string: base),
            transport: transport,
            keys: StaticKeys(),
            catalog: catalog
        )
    }

    static func gateway(
        _ transport: MockTransport,
        consent: AIConsentState = acceptedConsent,
        catalog: AkashModelCatalog? = managedCatalog,
        clock: TestClock = TestClock()
    ) -> InferenceGateway {
        InferenceGateway(
            surplus: surplus(transport),
            akash: akash(transport, catalog: catalog),
            consent: AIConsentGate(state: consent),
            now: { clock.now() }
        )
    }

    static func json(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func text(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
    }
}

/// Asserts that an async operation throws exactly `expected`.
func expectError<Failure: Error & Equatable, Value>(
    _ expected: Failure,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ operation: () async throws -> Value
) async {
    do {
        _ = try await operation()
        XCTFail("Expected \(expected), but nothing was thrown", file: file, line: line)
    } catch let error as Failure {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("Expected \(expected), got \(error)", file: file, line: line)
    }
}
