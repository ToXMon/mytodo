// Surplus Intelligence client. Every request goes to
// {base}/zdr/min{N}/v1/chat/completions: there is no code path that builds a
// Surplus URL without /zdr, so a 404 zdr_unavailable can only be answered by
// leaving Surplus for the tier's AkashML failover target.
import Foundation

public struct SurplusIntelligenceProvider: Sendable {
    public static let defaultBaseURL = "https://api.surplusintelligence.ai"

    private let baseURL: URL?
    private let transport: any HTTPTransport
    private let keys: any APIKeyProvider
    private let timeout: TimeInterval

    /// `baseURL` is injectable so tests and CI can use the mock gateway,
    /// for example `http://127.0.0.1:8787/surplus`.
    public init(
        baseURL: URL? = URL(string: SurplusIntelligenceProvider.defaultBaseURL),
        transport: any HTTPTransport,
        keys: any APIKeyProvider,
        timeout: TimeInterval = 30
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.keys = keys
        self.timeout = timeout
    }

    func makeRequest(_ request: InferenceRequest, route: SurplusRoute) async throws -> HTTPRequest {
        guard let baseURL else {
            throw InferenceError.invalidBaseURL
        }
        let url = try ChatCompletionExchange.endpoint(
            base: baseURL,
            path: "/zdr/min\(route.minDiscountFloor)/v1/chat/completions"
        )
        let body = ChatCompletionBody(
            request: request,
            model: route.model,
            reasoningEffort: nil,
            maxLatencyMs: route.maxLatencyMs
        )
        let key = try await keys.apiKey(for: .surplusIntelligence)
        return HTTPRequest(
            url: url,
            method: "POST",
            headers: [
                "Authorization": "Bearer \(key)",
                "Content-Type": "application/json",
                "Accept": "text/event-stream",
                "X-SI-Route-Objective": "latency",
                "X-SI-Mask-Secrets": "on",
            ],
            body: try body.encoded(),
            timeout: timeout
        )
    }

    /// Internal on purpose: cloud calls are only reachable through
    /// `InferenceGateway`, which checks the consent gate first.
    func complete(_ request: InferenceRequest, route: SurplusRoute) async throws -> CompletionPayload {
        let httpRequest = try await makeRequest(request, route: route)
        return try await ChatCompletionExchange.send(httpRequest, over: transport)
    }
}
