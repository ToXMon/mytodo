import Foundation
import XCTest
@testable import OpenSkyCore

final class SurplusIntelligenceProviderTests: XCTestCase {
    private let tool = FunctionTool(
        name: "ios_actions",
        description: "Act on the page",
        parameters: .object(["type": .string("object")])
    )

    private func built(
        for route: SurplusRoute,
        base: String = Fixtures.surplusBase,
        tools: [FunctionTool] = []
    ) async throws -> HTTPRequest {
        let provider = Fixtures.surplus(MockTransport(), base: base)
        return try await provider.makeRequest(Fixtures.userRequest(tools: tools), route: route)
    }

    private let allRoutes: [SurplusRoute] = [
        .triage(.gpt6Luna),
        .triage(.deepseekV41Flash),
        .ultraSpotVision(.glm53FlashX),
        .ultraSpotVision(.kimiK31Pro),
        .planning(.gpt62Astra),
        .planning(.claudeSonnet55),
    ]

    func testDefaultBaseURLAndModelIDs() {
        XCTAssertEqual(SurplusIntelligenceProvider.defaultBaseURL, "https://api.surplusintelligence.ai")
        XCTAssertEqual(SurplusTriageModel.gpt6Luna.rawValue, "gpt-6-luna")
        XCTAssertEqual(SurplusTriageModel.deepseekV41Flash.rawValue, "deepseek-v4.1-flash-1017")
        XCTAssertEqual(SurplusVisionModel.glm53FlashX.rawValue, "glm-5.3-flashx")
        XCTAssertEqual(SurplusVisionModel.kimiK31Pro.rawValue, "kimi-k3.1-pro")
        XCTAssertEqual(SurplusPlanningModel.gpt62Astra.rawValue, "gpt-6.2-astra")
        XCTAssertEqual(SurplusPlanningModel.claudeSonnet55.rawValue, "claude-sonnet-5.5")
    }

    func testProductionEndpointsMatchTheSpec() async throws {
        let provider = SurplusIntelligenceProvider(transport: MockTransport(), keys: StaticKeys())
        let triage = try await provider.makeRequest(Fixtures.userRequest(), route: .triage(.gpt6Luna))
        XCTAssertEqual(
            triage.url.absoluteString,
            "https://api.surplusintelligence.ai/zdr/min50/v1/chat/completions"
        )
        let vision = try await provider.makeRequest(Fixtures.userRequest(), route: .ultraSpotVision(.glm53FlashX))
        XCTAssertEqual(
            vision.url.absoluteString,
            "https://api.surplusintelligence.ai/zdr/min60/v1/chat/completions"
        )
        let planning = try await provider.makeRequest(Fixtures.userRequest(), route: .planning(.gpt62Astra))
        XCTAssertEqual(
            planning.url.absoluteString,
            "https://api.surplusintelligence.ai/zdr/min55/v1/chat/completions"
        )
    }

    func testMinimumDiscountFloorPerTier() {
        for model in SurplusTriageModel.allCases {
            XCTAssertEqual(SurplusRoute.triage(model).minDiscountFloor, 50)
        }
        for model in SurplusVisionModel.allCases {
            XCTAssertEqual(SurplusRoute.ultraSpotVision(model).minDiscountFloor, 60)
        }
        // Tier 3 is always /min55/.
        for model in SurplusPlanningModel.allCases {
            XCTAssertEqual(SurplusRoute.planning(model).minDiscountFloor, 55)
        }
    }

    func testEveryRouteUsesAZDRPathWithItsFloor() async throws {
        for route in allRoutes {
            let request = try await built(for: route)
            XCTAssertEqual(request.method, "POST")
            XCTAssertEqual(request.url.path, "/zdr/min\(route.minDiscountFloor)/v1/chat/completions")
            XCTAssertTrue(request.url.path.hasPrefix("/zdr/"), route.model)
        }
    }

    func testMandatoryHeaders() async throws {
        for route in allRoutes {
            let request = try await built(for: route)
            XCTAssertEqual(request.headers["X-SI-Route-Objective"], "latency")
            XCTAssertEqual(request.headers["X-SI-Mask-Secrets"], "on")
            XCTAssertEqual(request.headers["Content-Type"], "application/json")
            XCTAssertEqual(request.headers["Authorization"], "Bearer test-key-surplusIntelligence")
        }
    }

    func testBodyCarriesModelStreamingAndLatencyBudget() async throws {
        for route in allRoutes {
            let body = try Fixtures.json(try await built(for: route).body)
            XCTAssertEqual(body["model"]?.stringValue, route.model)
            XCTAssertEqual(body["stream"]?.boolValue, true)
            XCTAssertEqual(body["stream_options"]?["include_usage"]?.boolValue, true)
            XCTAssertNil(body["reasoning_effort"])
        }
        let triage = try Fixtures.json(try await built(for: .triage(.gpt6Luna)).body)
        XCTAssertEqual(triage["si_route"]?["max_latency_ms"]?.numberValue, 1500)
        let vision = try Fixtures.json(try await built(for: .ultraSpotVision(.kimiK31Pro)).body)
        XCTAssertEqual(vision["si_route"]?["max_latency_ms"]?.numberValue, 3500)
        let planning = try Fixtures.json(try await built(for: .planning(.claudeSonnet55)).body)
        XCTAssertNil(planning["si_route"])
    }

    func testForbiddenFieldsAreNeverEncoded() async throws {
        let allowed: Set<String> = [
            "model", "messages", "tools", "max_tokens", "si_route", "stream", "stream_options",
        ]
        for route in allRoutes {
            let request = try await built(for: route, tools: [tool])
            let raw = Fixtures.text(request.body)
            XCTAssertFalse(raw.contains("\"store\""), route.model)
            XCTAssertFalse(raw.contains("prompt_cache_retention"), route.model)
            guard case .object(let fields) = try Fixtures.json(request.body) else {
                XCTFail("Body is not a JSON object")
                return
            }
            XCTAssertNil(fields["store"])
            XCTAssertNil(fields["prompt_cache_retention"])
            XCTAssertTrue(Set(fields.keys).isSubset(of: allowed), "\(fields.keys.sorted())")
        }
    }

    func testOnlyFunctionToolsAreEncoded() async throws {
        let request = try await built(for: .planning(.gpt62Astra), tools: [tool, ActionSchema.tool])
        let raw = Fixtures.text(request.body)
        for forbidden in ["computer_20241022", "text_editor_20241022", "bash_20241022"] {
            XCTAssertFalse(raw.contains(forbidden), forbidden)
        }
        let body = try Fixtures.json(request.body)
        let tools = try XCTUnwrap(body["tools"]?.arrayValue)
        XCTAssertEqual(tools.count, 2)
        for encoded in tools {
            XCTAssertEqual(encoded["type"]?.stringValue, "function")
            XCTAssertNotNil(encoded["function"]?["name"]?.stringValue)
            XCTAssertNotNil(encoded["function"]?["parameters"])
        }
        // No tools means no `tools` key at all.
        let bare = try Fixtures.json(try await built(for: .triage(.gpt6Luna)).body)
        XCTAssertNil(bare["tools"])
    }

    func testFunctionToolTypeCannotBeChanged() throws {
        // A tool named like a provider-native tool is still a function tool.
        let odd = FunctionTool(name: "bash", description: "d", parameters: .object([:]))
        let json = try Fixtures.json(try JSONEncoder().encode(odd))
        XCTAssertEqual(json["type"]?.stringValue, "function")
        guard case .object(let fields) = json else {
            XCTFail("Tool is not a JSON object")
            return
        }
        XCTAssertEqual(Set(fields.keys), ["type", "function"])
    }

    func testMessagesEncodeTextAndFrames() async throws {
        let provider = Fixtures.surplus(MockTransport())
        let request = try await provider.makeRequest(Fixtures.frameRequest(), route: .ultraSpotVision(.glm53FlashX))
        let body = try Fixtures.json(request.body)
        let message = try XCTUnwrap(body["messages"]?.arrayValue?.first)
        XCTAssertEqual(message["role"]?.stringValue, "user")
        let parts = try XCTUnwrap(message["content"]?.arrayValue)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0]["type"]?.stringValue, "text")
        XCTAssertEqual(parts[0]["text"]?.stringValue, "where do I tap")
        XCTAssertEqual(parts[1]["type"]?.stringValue, "image_url")
        XCTAssertEqual(parts[1]["image_url"]?["url"]?.stringValue, "data:image/jpeg;base64,AAAA")

        let plain = try Fixtures.json(try await built(for: .triage(.gpt6Luna)).body)
        let system = try XCTUnwrap(plain["messages"]?.arrayValue?.first)
        XCTAssertEqual(system["content"]?.stringValue, "You are a helper.")
    }

    func testBaseURLIsInjectableForTheMockGateway() async throws {
        let withPrefix = try await built(for: .triage(.gpt6Luna), base: "http://127.0.0.1:8787/surplus")
        XCTAssertEqual(
            withPrefix.url.absoluteString,
            "http://127.0.0.1:8787/surplus/zdr/min50/v1/chat/completions"
        )
        let trailingSlash = try await built(for: .planning(.gpt62Astra), base: "http://127.0.0.1:8787/surplus/")
        XCTAssertEqual(
            trailingSlash.url.absoluteString,
            "http://127.0.0.1:8787/surplus/zdr/min55/v1/chat/completions"
        )
    }

    func testMissingBaseURLFailsWithoutNetwork() async {
        let transport = MockTransport()
        let provider = SurplusIntelligenceProvider(baseURL: nil, transport: transport, keys: StaticKeys())
        await expectError(InferenceError.invalidBaseURL) {
            try await provider.complete(Fixtures.userRequest(), route: .triage(.gpt6Luna))
        }
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty)
    }

    func testCompleteParsesTheStream() async throws {
        let transport = MockTransport([Fixtures.ok(headers: ["x-si-served-by": "seller-1"])])
        let provider = Fixtures.surplus(transport)
        let payload = try await provider.complete(Fixtures.userRequest(), route: .triage(.gpt6Luna))
        XCTAssertEqual(payload.text, "Hello")
        XCTAssertEqual(payload.usage, TokenUsage(promptTokens: 11, completionTokens: 2, totalTokens: 13))
        XCTAssertEqual(payload.telemetry.servedBy, "seller-1")
        XCTAssertEqual(payload.status, 200)
    }
}
