// AkashML client with the Community-Hosted Models hard block.
import Foundation

public enum AkashHostingPolicy: String, Sendable, Equatable {
    /// Managed, non-community model: ZDR and container isolation.
    case managed
    /// "Community-Hosted Models": no ZDR, no container isolation (Terms 2.2).
    case communityHosted
    /// Metadata missing or unreadable. Treated like community-hosted.
    case unknown
}

/// Data-policy metadata for AkashML models, read from `GET {base}/models`.
///
/// Assumed shape (matches bridge/mock-gateway; reconcile with the real API):
/// `{"data":[{"id":"...","data_policy":{"hosting":"managed"|"community",
/// "zdr":true,"container_isolation":true}}]}`.
/// A model is `.managed` only when `hosting` is "managed" and neither `zdr`
/// nor `container_isolation` is false. Everything else fails closed.
public struct AkashModelCatalog: Sendable, Equatable {
    public private(set) var policies: [String: AkashHostingPolicy]

    public init(policies: [String: AkashHostingPolicy] = [:]) {
        self.policies = policies
    }

    public init(modelsResponse data: Data) throws {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let models = root["data"]?.arrayValue else {
            throw InferenceError.malformedResponse
        }
        var policies: [String: AkashHostingPolicy] = [:]
        for model in models {
            guard let id = model["id"]?.stringValue else {
                continue
            }
            policies[id] = Self.policy(from: model["data_policy"])
        }
        self.policies = policies
    }

    public func policy(for model: String) -> AkashHostingPolicy {
        policies[model] ?? .unknown
    }

    private static func policy(from metadata: JSONValue?) -> AkashHostingPolicy {
        guard let metadata, let hosting = metadata["hosting"]?.stringValue else {
            return .unknown
        }
        if hosting == "community" {
            return .communityHosted
        }
        guard hosting == "managed" else {
            return .unknown
        }
        if metadata["zdr"]?.boolValue == false || metadata["container_isolation"]?.boolValue == false {
            return .communityHosted
        }
        return .managed
    }
}

public actor AkashMLProvider {
    public static let defaultBaseURL = "https://api.akashml.com/v1"

    private let baseURL: URL?
    private let transport: any HTTPTransport
    private let keys: any APIKeyProvider
    private let timeout: TimeInterval
    private var catalog: AkashModelCatalog?

    /// `baseURL` is injectable so tests and CI can use the mock gateway,
    /// for example `http://127.0.0.1:8787/akash/v1`. Pass a `catalog` to
    /// skip the lazy `GET /models` fetch.
    public init(
        baseURL: URL? = URL(string: AkashMLProvider.defaultBaseURL),
        transport: any HTTPTransport,
        keys: any APIKeyProvider,
        catalog: AkashModelCatalog? = nil,
        timeout: TimeInterval = 30
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.keys = keys
        self.catalog = catalog
        self.timeout = timeout
    }

    /// Fetches model data-policy metadata. Call at launch and when stale.
    public func refreshCatalog() async throws {
        let request = try await makeHTTPRequest(path: "/models", method: "GET", body: Data())
        let response = try await ChatCompletionExchange.raw(request, over: transport)
        catalog = try AkashModelCatalog(modelsResponse: response.body)
    }

    /// The policy currently known for a model, without any network call.
    public func knownPolicy(for model: AkashModel) -> AkashHostingPolicy {
        catalog?.policy(for: model.rawValue) ?? .unknown
    }

    /// Internal on purpose: cloud calls are only reachable through
    /// `InferenceGateway`, which checks the consent gate first.
    func complete(_ request: InferenceRequest, model: AkashModel) async throws -> CompletionPayload {
        if request.carriesUserData {
            if catalog == nil {
                // One metadata fetch. If it fails the policy stays unknown
                // and the request below is refused.
                try? await refreshCatalog()
            }
            let policy = knownPolicy(for: model)
            guard policy == .managed else {
                throw InferenceError.communityHostedModelBlocked(model: model.rawValue, policy: policy)
            }
        }
        let body = ChatCompletionBody(
            request: request,
            model: model.rawValue,
            reasoningEffort: model.reasoningEffort,
            maxLatencyMs: nil
        )
        let httpRequest = try await makeHTTPRequest(
            path: "/chat/completions",
            method: "POST",
            body: try body.encoded()
        )
        return try await ChatCompletionExchange.send(httpRequest, over: transport)
    }

    private func makeHTTPRequest(path: String, method: String, body: Data) async throws -> HTTPRequest {
        guard let baseURL else {
            throw InferenceError.invalidBaseURL
        }
        let url = try ChatCompletionExchange.endpoint(base: baseURL, path: path)
        let key = try await keys.apiKey(for: .akashML)
        var headers = [
            "Authorization": "Bearer \(key)",
            "Accept": method == "GET" ? "application/json" : "text/event-stream",
        ]
        if method != "GET" {
            headers["Content-Type"] = "application/json"
        }
        return HTTPRequest(url: url, method: method, headers: headers, body: body, timeout: timeout)
    }
}
