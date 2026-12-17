import Foundation
import XCTest
@testable import OpenSkyCore

final class AkashMLProviderTests: XCTestCase {
    private let modelsJSON = """
        {"object":"list","data":[
          {"id":"openai/gpt-oss-20b","data_policy":{"hosting":"managed","zdr":true,"container_isolation":true}},
          {"id":"Qwen/Qwen4-35B-A3B","data_policy":{"hosting":"managed"}},
          {"id":"mock-community/hermes-8b","data_policy":{"hosting":"community","zdr":false,"container_isolation":false}},
          {"id":"no-policy/model"},
          {"id":"odd/model","data_policy":{"hosting":"partner"}},
          {"id":"odd/string-policy","data_policy":"managed"},
          {"id":"leaky/model","data_policy":{"hosting":"managed","zdr":false}},
          {"id":"shared/model","data_policy":{"hosting":"managed","container_isolation":false}},
          {"data_policy":{"hosting":"managed"}}
        ]}
        """

    private func communityCatalog(_ model: AkashModel) -> AkashModelCatalog {
        AkashModelCatalog(policies: [model.rawValue: .communityHosted])
    }

    func testDefaultBaseURLModelIDsAndReasoningEffort() {
        XCTAssertEqual(AkashMLProvider.defaultBaseURL, "https://api.akashml.com/v1")
        XCTAssertEqual(AkashModel.gptOSS20B.rawValue, "openai/gpt-oss-20b")
        XCTAssertEqual(AkashModel.qwen4.rawValue, "Qwen/Qwen4-35B-A3B")
        XCTAssertEqual(AkashModel.qwen38.rawValue, "Qwen/Qwen3.8-27B")
        XCTAssertEqual(AkashModel.glm53.rawValue, "zai-org/GLM-5.3")
        XCTAssertEqual(AkashModel.gptOSS20B.reasoningEffort, "low")
        XCTAssertNil(AkashModel.qwen4.reasoningEffort)
        XCTAssertNil(AkashModel.qwen38.reasoningEffort)
        XCTAssertNil(AkashModel.glm53.reasoningEffort)
    }

    // MARK: - Catalog

    func testCatalogParsesDataPolicyAndFailsClosed() throws {
        let catalog = try AkashModelCatalog(modelsResponse: Data(modelsJSON.utf8))
        XCTAssertEqual(catalog.policy(for: "openai/gpt-oss-20b"), .managed)
        XCTAssertEqual(catalog.policy(for: "Qwen/Qwen4-35B-A3B"), .managed)
        XCTAssertEqual(catalog.policy(for: "mock-community/hermes-8b"), .communityHosted)
        XCTAssertEqual(catalog.policy(for: "no-policy/model"), .unknown)
        XCTAssertEqual(catalog.policy(for: "odd/model"), .unknown)
        XCTAssertEqual(catalog.policy(for: "odd/string-policy"), .unknown)
        XCTAssertEqual(catalog.policy(for: "leaky/model"), .communityHosted)
        XCTAssertEqual(catalog.policy(for: "shared/model"), .communityHosted)
        XCTAssertEqual(catalog.policy(for: "never-listed/model"), .unknown)
        XCTAssertEqual(catalog.policies.count, 8)
    }

    func testMalformedCatalogThrows() {
        XCTAssertThrowsError(try AkashModelCatalog(modelsResponse: Data("nope".utf8)))
        XCTAssertThrowsError(try AkashModelCatalog(modelsResponse: Data("{\"data\":{}}".utf8)))
        XCTAssertThrowsError(try AkashModelCatalog(modelsResponse: Data("{}".utf8)))
    }

    // MARK: - Community-Hosted hard block

    func testCommunityModelIsBlockedForTranscripts() async {
        let transport = MockTransport([Fixtures.ok()])
        let provider = Fixtures.akash(transport, catalog: communityCatalog(.qwen4))
        await expectError(
            InferenceError.communityHostedModelBlocked(model: "Qwen/Qwen4-35B-A3B", policy: .communityHosted)
        ) {
            try await provider.complete(Fixtures.userRequest(), model: .qwen4)
        }
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty, "a blocked request must not reach the network")
    }

    func testCommunityModelIsBlockedForScreenFrames() async {
        let transport = MockTransport([Fixtures.ok()])
        let provider = Fixtures.akash(transport, catalog: communityCatalog(.qwen38))
        await expectError(
            InferenceError.communityHostedModelBlocked(model: "Qwen/Qwen3.8-27B", policy: .communityHosted)
        ) {
            try await provider.complete(Fixtures.frameRequest(), model: .qwen38)
        }
        // A frame is user data whatever role carries it.
        let systemFrame = InferenceRequest(messages: [
            ChatMessage(role: .system, parts: [.image(dataURL: "data:image/jpeg;base64,AAAA")])
        ])
        XCTAssertTrue(systemFrame.carriesUserData)
        await expectError(
            InferenceError.communityHostedModelBlocked(model: "Qwen/Qwen3.8-27B", policy: .communityHosted)
        ) {
            try await provider.complete(systemFrame, model: .qwen38)
        }
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty)
    }

    func testUnknownPolicyIsBlocked() async {
        let transport = MockTransport([Fixtures.ok()])
        // The catalog is loaded but does not list the model.
        let provider = Fixtures.akash(transport, catalog: AkashModelCatalog())
        await expectError(
            InferenceError.communityHostedModelBlocked(model: "zai-org/GLM-5.3", policy: .unknown)
        ) {
            try await provider.complete(Fixtures.userRequest(), model: .glm53)
        }
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty)
    }

    func testMissingCatalogIsFetchedOnceThenEnforced() async throws {
        let models = HTTPResponse(status: 200, body: Data(modelsJSON.utf8))
        let transport = MockTransport([.response(models), Fixtures.ok()])
        let provider = Fixtures.akash(transport, catalog: nil)
        let payload = try await provider.complete(Fixtures.userRequest(), model: .qwen4)
        XCTAssertEqual(payload.text, "Hello")

        let sent = await transport.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0].method, "GET")
        XCTAssertEqual(sent[0].url.absoluteString, "https://akash.test/v1/models")
        XCTAssertEqual(sent[1].method, "POST")
        XCTAssertEqual(sent[1].url.absoluteString, "https://akash.test/v1/chat/completions")

        // GLM-5.3 is not in the fetched metadata: blocked, and no new request.
        await expectError(
            InferenceError.communityHostedModelBlocked(model: "zai-org/GLM-5.3", policy: .unknown)
        ) {
            try await provider.complete(Fixtures.userRequest(), model: .glm53)
        }
        let after = await transport.requests
        XCTAssertEqual(after.count, 2)
    }

    func testUnreadableMetadataIsBlocked() async {
        for reply in [
            Fixtures.status(500),
            MockTransport.Reply.failure(.timeout),
            MockTransport.Reply.response(HTTPResponse(status: 200, body: Data("garbage".utf8))),
        ] {
            let transport = MockTransport([reply, Fixtures.ok()])
            let provider = Fixtures.akash(transport, catalog: nil)
            await expectError(
                InferenceError.communityHostedModelBlocked(model: "Qwen/Qwen4-35B-A3B", policy: .unknown)
            ) {
                try await provider.complete(Fixtures.userRequest(), model: .qwen4)
            }
            let sent = await transport.requests
            XCTAssertEqual(sent.map { $0.method }, ["GET"], "only the metadata fetch may be sent")
        }
    }

    func testRefreshCatalogUpdatesKnownPolicy() async throws {
        let models = HTTPResponse(status: 200, body: Data(modelsJSON.utf8))
        let transport = MockTransport([.response(models)])
        let provider = Fixtures.akash(transport, catalog: nil)
        let before = await provider.knownPolicy(for: .gptOSS20B)
        XCTAssertEqual(before, .unknown)
        try await provider.refreshCatalog()
        let after = await provider.knownPolicy(for: .gptOSS20B)
        XCTAssertEqual(after, .managed)
        let unlisted = await provider.knownPolicy(for: .qwen38)
        XCTAssertEqual(unlisted, .unknown)
    }

    func testRequestWithoutUserDataIsNotBlocked() async throws {
        let transport = MockTransport([Fixtures.ok()])
        let provider = Fixtures.akash(transport, catalog: communityCatalog(.qwen4))
        XCTAssertFalse(Fixtures.syntheticRequest().carriesUserData)
        let payload = try await provider.complete(Fixtures.syntheticRequest(), model: .qwen4)
        XCTAssertEqual(payload.text, "Hello")
        let sent = await transport.requests
        XCTAssertEqual(sent.count, 1)
    }

    // MARK: - Request shape

    func testManagedModelRequestShape() async throws {
        let transport = MockTransport([Fixtures.ok(), Fixtures.ok()])
        let provider = Fixtures.akash(transport)
        _ = try await provider.complete(Fixtures.userRequest(tools: [ActionSchema.tool]), model: .gptOSS20B)
        _ = try await provider.complete(Fixtures.frameRequest(), model: .qwen4)
        let sent = await transport.requests
        XCTAssertEqual(sent.count, 2)

        XCTAssertEqual(sent[0].url.absoluteString, "https://akash.test/v1/chat/completions")
        XCTAssertEqual(sent[0].method, "POST")
        XCTAssertEqual(sent[0].headers["Authorization"], "Bearer test-key-akashML")
        XCTAssertEqual(sent[0].headers["Content-Type"], "application/json")
        let first = try Fixtures.json(sent[0].body)
        XCTAssertEqual(first["model"]?.stringValue, "openai/gpt-oss-20b")
        XCTAssertEqual(first["reasoning_effort"]?.stringValue, "low")
        XCTAssertEqual(first["stream"]?.boolValue, true)
        XCTAssertEqual(first["stream_options"]?["include_usage"]?.boolValue, true)
        XCTAssertNil(first["si_route"])
        XCTAssertEqual(first["tools"]?.arrayValue?.first?["type"]?.stringValue, "function")
        let raw = Fixtures.text(sent[0].body)
        for forbidden in ["computer_20241022", "text_editor_20241022", "bash_20241022", "\"store\"", "prompt_cache_retention"] {
            XCTAssertFalse(raw.contains(forbidden), forbidden)
        }

        let second = try Fixtures.json(sent[1].body)
        XCTAssertEqual(second["model"]?.stringValue, "Qwen/Qwen4-35B-A3B")
        XCTAssertNil(second["reasoning_effort"])
    }

    func testProductionEndpointAndInjectableBase() async throws {
        let transport = MockTransport([Fixtures.ok(), Fixtures.ok()])
        let production = AkashMLProvider(transport: transport, keys: StaticKeys(), catalog: Fixtures.managedCatalog)
        _ = try await production.complete(Fixtures.userRequest(), model: .qwen4)
        let mock = Fixtures.akash(transport, base: "http://127.0.0.1:8787/akash/v1/")
        _ = try await mock.complete(Fixtures.userRequest(), model: .qwen4)
        let sent = await transport.requests
        XCTAssertEqual(sent[0].url.absoluteString, "https://api.akashml.com/v1/chat/completions")
        XCTAssertEqual(sent[1].url.absoluteString, "http://127.0.0.1:8787/akash/v1/chat/completions")
    }
}
