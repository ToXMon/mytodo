import Foundation
import XCTest
@testable import OpenSkyCore

final class InferenceGatewayTests: XCTestCase {
    private func model(of request: HTTPRequest) throws -> String? {
        try Fixtures.json(request.body)["model"]?.stringValue
    }

    // MARK: - Consent gate

    func testCloudCallBeforeConsentThrowsAndSendsNothing() async {
        let states: [AIConsentState] = [
            .notAsked,
            .declined,
            // Consent given for an older disclosure no longer counts.
            .accepted(disclosureVersion: AIConsentDisclosure.current.version - 1, at: Date()),
        ]
        for state in states {
            let transport = MockTransport([Fixtures.ok()])
            let gateway = Fixtures.gateway(transport, consent: state)
            for tier in CloudTier.allCases {
                await expectError(InferenceError.consentRequired) {
                    try await gateway.complete(Fixtures.userRequest(), tier: tier)
                }
            }
            let sent = await transport.requests
            XCTAssertTrue(sent.isEmpty, "no transport call before consent")
        }
    }

    func testCloudCallWorksAfterAcceptAndStopsAfterRevoke() async throws {
        let transport = MockTransport([Fixtures.ok()])
        let consent = AIConsentGate()
        let gateway = InferenceGateway(
            surplus: Fixtures.surplus(transport),
            akash: Fixtures.akash(transport),
            consent: consent
        )
        await expectError(InferenceError.consentRequired) {
            try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        }
        await consent.accept()
        let result = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        XCTAssertEqual(result.text, "Hello")
        await consent.revoke()
        await expectError(InferenceError.consentRequired) {
            try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        }
        let sent = await transport.requests
        XCTAssertEqual(sent.count, 1)
    }

    // MARK: - Tier 0

    func testTierZeroNeedsNoConsentAndNoNetwork() async {
        let transport = MockTransport()
        let gateway = Fixtures.gateway(transport, consent: .notAsked)
        let scroll = await gateway.shortCircuit("scroll down")
        XCTAssertEqual(scroll, .webView(.scrollBy(dy: 600)))
        await gateway.localCommandCompleted(.webView(.scrollBy(dy: 600)))
        let more = await gateway.shortCircuit("a little more")
        XCTAssertEqual(more, .webView(.scrollBy(dy: 200)))
        let freeForm = await gateway.shortCircuit("what is on my screen")
        XCTAssertNil(freeForm)
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty)
    }

    // MARK: - Route plans

    func testRoutePlansMatchTheSpec() {
        let router = TieredRouter()
        XCTAssertEqual(router.plan(for: .triage), [.surplus(.triage(.gpt6Luna)), .akash(.gptOSS20B)])
        XCTAssertEqual(
            router.plan(for: .triage, options: RoutingOptions(triageModel: .deepseekV41Flash)),
            [.surplus(.triage(.deepseekV41Flash)), .akash(.gptOSS20B)]
        )
        XCTAssertEqual(router.plan(for: .vision), [.akash(.qwen4)])
        XCTAssertEqual(
            router.plan(for: .vision, options: RoutingOptions(precisionGrounding: true)),
            [.akash(.qwen38)]
        )
        XCTAssertEqual(
            router.plan(for: .vision, options: RoutingOptions(ultraSpotVision: .glm53FlashX)),
            [.surplus(.ultraSpotVision(.glm53FlashX)), .akash(.qwen4)]
        )
        XCTAssertEqual(
            router.plan(for: .vision, options: RoutingOptions(ultraSpotVision: .kimiK31Pro)),
            [.surplus(.ultraSpotVision(.kimiK31Pro)), .akash(.qwen4)]
        )
        XCTAssertEqual(router.plan(for: .planning), [.surplus(.planning(.gpt62Astra)), .akash(.glm53)])
        XCTAssertEqual(
            router.plan(for: .planning, options: RoutingOptions(planningModel: .claudeSonnet55)),
            [.surplus(.planning(.claudeSonnet55)), .akash(.glm53)]
        )
        for tier in CloudTier.allCases {
            XCTAssertLessThanOrEqual(router.plan(for: tier).count, TieredRouter.maxAttempts)
        }
    }

    func testEachTierUsesItsPrimary() async throws {
        let transport = MockTransport([Fixtures.ok(), Fixtures.ok(), Fixtures.ok(), Fixtures.ok(), Fixtures.ok()])
        let gateway = Fixtures.gateway(transport)
        let triage = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        let vision = try await gateway.complete(Fixtures.frameRequest(), tier: .vision)
        let precise = try await gateway.complete(
            Fixtures.frameRequest(),
            tier: .vision,
            options: RoutingOptions(precisionGrounding: true)
        )
        let ultraSpot = try await gateway.complete(
            Fixtures.frameRequest(),
            tier: .vision,
            options: RoutingOptions(ultraSpotVision: .kimiK31Pro)
        )
        let planning = try await gateway.complete(Fixtures.userRequest(), tier: .planning)

        XCTAssertEqual(triage.servedBy, .surplus(.triage(.gpt6Luna)))
        XCTAssertEqual(vision.servedBy, .akash(.qwen4))
        XCTAssertEqual(precise.servedBy, .akash(.qwen38))
        XCTAssertEqual(ultraSpot.servedBy, .surplus(.ultraSpotVision(.kimiK31Pro)))
        XCTAssertEqual(planning.servedBy, .surplus(.planning(.gpt62Astra)))
        XCTAssertTrue(triage.failedAttempts.isEmpty)

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.absoluteString }, [
            "https://surplus.test/zdr/min50/v1/chat/completions",
            "https://akash.test/v1/chat/completions",
            "https://akash.test/v1/chat/completions",
            "https://surplus.test/zdr/min60/v1/chat/completions",
            "https://surplus.test/zdr/min55/v1/chat/completions",
        ])
        XCTAssertEqual(try model(of: sent[0]), "gpt-6-luna")
        XCTAssertEqual(try model(of: sent[1]), "Qwen/Qwen4-35B-A3B")
        XCTAssertEqual(try model(of: sent[2]), "Qwen/Qwen3.8-27B")
        XCTAssertEqual(try model(of: sent[3]), "kimi-k3.1-pro")
        XCTAssertEqual(try model(of: sent[4]), "gpt-6.2-astra")
    }

    // MARK: - Failover

    func testTierOneFailsOverToAkashOnEveryFailoverStatus() async throws {
        XCTAssertEqual(InferenceError.failoverStatuses, [404, 408, 429, 500, 502, 503, 504, 529])
        for status in InferenceError.failoverStatuses.sorted() {
            let transport = MockTransport([Fixtures.status(status), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport)
            let result = try await gateway.complete(Fixtures.userRequest(), tier: .triage)

            XCTAssertEqual(result.servedBy, .akash(.gptOSS20B), "status \(status)")
            XCTAssertEqual(result.failedAttempts, [
                FailedAttempt(
                    step: .surplus(.triage(.gpt6Luna)),
                    error: .http(status: status, code: nil, retryAfter: nil)
                )
            ])
            let sent = await transport.requests
            XCTAssertEqual(sent.count, 2, "status \(status)")
            XCTAssertEqual(sent[1].url.absoluteString, "https://akash.test/v1/chat/completions")
            let body = try Fixtures.json(sent[1].body)
            XCTAssertEqual(body["model"]?.stringValue, "openai/gpt-oss-20b")
            XCTAssertEqual(body["reasoning_effort"]?.stringValue, "low")
        }
    }

    func testTierThreeFailsOverToGLMOnEveryFailoverStatus() async throws {
        for status in InferenceError.failoverStatuses.sorted() {
            let transport = MockTransport([Fixtures.status(status), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport)
            let result = try await gateway.complete(Fixtures.userRequest(), tier: .planning)

            XCTAssertEqual(result.servedBy, .akash(.glm53), "status \(status)")
            let sent = await transport.requests
            XCTAssertEqual(sent.count, 2)
            XCTAssertEqual(sent[0].url.path, "/zdr/min55/v1/chat/completions")
            let body = try Fixtures.json(sent[1].body)
            XCTAssertEqual(body["model"]?.stringValue, "zai-org/GLM-5.3")
            XCTAssertNil(body["reasoning_effort"])
        }
    }

    func testUltraSpotVisionFailsOverToTheAkashBackbone() async throws {
        let transport = MockTransport([Fixtures.status(503), Fixtures.ok()])
        let gateway = Fixtures.gateway(transport)
        let result = try await gateway.complete(
            Fixtures.frameRequest(),
            tier: .vision,
            options: RoutingOptions(ultraSpotVision: .glm53FlashX)
        )
        XCTAssertEqual(result.servedBy, .akash(.qwen4))
        let sent = await transport.requests
        XCTAssertEqual(sent[0].url.path, "/zdr/min60/v1/chat/completions")
        XCTAssertEqual(try model(of: sent[1]), "Qwen/Qwen4-35B-A3B")
    }

    func testTimeoutAndConnectionErrorsFailOver() async throws {
        let cases: [(TransportError, InferenceError)] = [(.timeout, .timeout), (.connection, .transport)]
        for (failure, expected) in cases {
            let transport = MockTransport([.failure(failure), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport)
            let result = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
            XCTAssertEqual(result.servedBy, .akash(.gptOSS20B))
            XCTAssertEqual(result.failedAttempts.map { $0.error }, [expected])
            let sent = await transport.requests
            XCTAssertEqual(sent.count, 2)
        }
    }

    func testMalformedStreamFailsOver() async throws {
        let empty = MockTransport.Reply.response(HTTPResponse(status: 200, body: Data("<html>".utf8)))
        let transport = MockTransport([empty, Fixtures.ok()])
        let gateway = Fixtures.gateway(transport)
        let result = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        XCTAssertEqual(result.servedBy, .akash(.gptOSS20B))
        XCTAssertEqual(result.failedAttempts.map { $0.error }, [.malformedResponse])
    }

    func testClientErrorsDoNotFailOver() async {
        for status in [400, 401, 403, 422] {
            let transport = MockTransport([Fixtures.status(status, code: "invalid_request"), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport)
            await expectError(InferenceError.http(status: status, code: "invalid_request", retryAfter: nil)) {
                try await gateway.complete(Fixtures.userRequest(), tier: .triage)
            }
            let sent = await transport.requests
            XCTAssertEqual(sent.count, 1, "status \(status)")
        }
    }

    // MARK: - ZDR is fail-closed

    func testZDRUnavailableNeverRetriesSurplusWithoutZDR() async throws {
        for code in ["zdr_unavailable", "no_sellers_for_model"] {
            let transport = MockTransport([Fixtures.status(404, code: code), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport)
            let result = try await gateway.complete(Fixtures.userRequest(), tier: .triage)

            XCTAssertEqual(result.servedBy, .akash(.gptOSS20B))
            XCTAssertEqual(result.failedAttempts.map { $0.error }, [
                .http(status: 404, code: code, retryAfter: nil)
            ])
            let sent = await transport.requests
            let surplus = sent.filter { $0.url.host == Fixtures.surplusHost }
            XCTAssertEqual(surplus.count, 1, "Surplus is tried once and never again")
            for request in surplus {
                XCTAssertTrue(request.url.path.hasPrefix("/zdr/min"))
                XCTAssertEqual(request.headers["X-SI-Mask-Secrets"], "on")
            }
            XCTAssertEqual(sent.last?.url.host, Fixtures.akashHost)
        }
    }

    func testEverySurplusRequestIsZDRAcrossAllTiersAndFailures() async throws {
        let transport = MockTransport([
            Fixtures.status(404, code: "zdr_unavailable"), Fixtures.ok(),
            Fixtures.status(404, code: "zdr_unavailable"), Fixtures.ok(),
            Fixtures.status(404, code: "zdr_unavailable"), Fixtures.ok(),
        ])
        let gateway = Fixtures.gateway(transport)
        _ = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        _ = try await gateway.complete(
            Fixtures.frameRequest(),
            tier: .vision,
            options: RoutingOptions(ultraSpotVision: .glm53FlashX)
        )
        _ = try await gateway.complete(Fixtures.userRequest(), tier: .planning)

        let sent = await transport.requests
        XCTAssertEqual(sent.count, 6)
        let surplusPaths = sent.filter { $0.url.host == Fixtures.surplusHost }.map { $0.url.path }
        XCTAssertEqual(surplusPaths, [
            "/zdr/min50/v1/chat/completions",
            "/zdr/min60/v1/chat/completions",
            "/zdr/min55/v1/chat/completions",
        ])
    }

    // MARK: - Bounded attempts and Retry-After

    func testAttemptsAreBoundedWhenEverythingFails() async {
        let transport = MockTransport(Array(repeating: Fixtures.status(503), count: 10))
        let gateway = Fixtures.gateway(transport)
        let failure = InferenceError.http(status: 503, code: nil, retryAfter: nil)
        await expectError(InferenceError.allRoutesFailed([failure, failure])) {
            try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        }
        let sent = await transport.requests
        XCTAssertEqual(sent.count, TieredRouter.maxAttempts)
    }

    func testSingleStepTierIsTriedOnce() async {
        for status in [504, 529] {
            let transport = MockTransport(Array(repeating: Fixtures.status(status), count: 10))
            let gateway = Fixtures.gateway(transport)
            await expectError(
                InferenceError.allRoutesFailed([.http(status: status, code: nil, retryAfter: nil)])
            ) {
                try await gateway.complete(Fixtures.frameRequest(), tier: .vision)
            }
            let sent = await transport.requests
            XCTAssertEqual(sent.count, 1, "status \(status)")
        }
    }

    func testRetryAfterIsRespectedOnLaterTurns() async throws {
        let clock = TestClock()
        let transport = MockTransport([
            Fixtures.status(503, code: "minimum_discount_supply_cooldown", retryAfter: "30"),
            Fixtures.ok(),
            Fixtures.ok(),
            Fixtures.ok(),
        ])
        let gateway = Fixtures.gateway(transport, clock: clock)
        let cooldown = InferenceError.http(
            status: 503,
            code: "minimum_discount_supply_cooldown",
            retryAfter: 30
        )

        let first = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        XCTAssertEqual(first.servedBy, .akash(.gptOSS20B))
        XCTAssertEqual(first.failedAttempts.map { $0.error }, [cooldown])

        // 10 s later Surplus is still cooling down: it is skipped, not retried.
        clock.advance(by: 10)
        let second = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        XCTAssertEqual(second.servedBy, .akash(.gptOSS20B))
        XCTAssertEqual(second.failedAttempts.map { $0.error }, [
            .coolingDown(until: Date(timeIntervalSince1970: 1_000_030))
        ])
        var sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.host }, [Fixtures.surplusHost, Fixtures.akashHost, Fixtures.akashHost])

        // After the window Surplus is used again.
        clock.advance(by: 21)
        let third = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        XCTAssertEqual(third.servedBy, .surplus(.triage(.gpt6Luna)))
        sent = await transport.requests
        XCTAssertEqual(sent.count, 4)
        XCTAssertEqual(sent[3].url.host, Fixtures.surplusHost)
    }

    func testCooldownOnTheOnlyStepSendsNothing() async {
        let clock = TestClock()
        let transport = MockTransport([Fixtures.status(429, code: "rate_limit_exceeded", retryAfter: "5"), Fixtures.ok()])
        let gateway = Fixtures.gateway(transport, clock: clock)
        await expectError(
            InferenceError.allRoutesFailed([.http(status: 429, code: "rate_limit_exceeded", retryAfter: 5)])
        ) {
            try await gateway.complete(Fixtures.frameRequest(), tier: .vision)
        }
        await expectError(
            InferenceError.allRoutesFailed([.coolingDown(until: Date(timeIntervalSince1970: 1_000_005))])
        ) {
            try await gateway.complete(Fixtures.frameRequest(), tier: .vision)
        }
        let sent = await transport.requests
        XCTAssertEqual(sent.count, 1)
    }

    // MARK: - AkashML block through the gateway

    func testFailoverToCommunityHostedModelIsRefused() async {
        let catalogs: [(AkashModelCatalog, AkashHostingPolicy)] = [
            (AkashModelCatalog(policies: [AkashModel.gptOSS20B.rawValue: .communityHosted]), .communityHosted),
            (AkashModelCatalog(), .unknown),
        ]
        for (catalog, policy) in catalogs {
            let transport = MockTransport([Fixtures.status(503), Fixtures.ok()])
            let gateway = Fixtures.gateway(transport, catalog: catalog)
            await expectError(
                InferenceError.communityHostedModelBlocked(model: "openai/gpt-oss-20b", policy: policy)
            ) {
                try await gateway.complete(Fixtures.userRequest(), tier: .triage)
            }
            let sent = await transport.requests
            XCTAssertEqual(sent.map { $0.url.host }, [Fixtures.surplusHost], "nothing may reach AkashML")
        }
    }

    // MARK: - Results and telemetry

    func testResultCarriesTextToolCallsUsageAndTelemetry() async throws {
        let stream = """
            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"ios_actions","arguments":"{\\"actions\\":"}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"[{\\"action\\":\\"wait\\"}]}"}}]}}]}

            data: {"choices":[],"usage":{"prompt_tokens":100,"completion_tokens":20,"total_tokens":120,"prompt_tokens_details":{"cached_tokens":80}}}

            data: [DONE]

            """
        let headers = [
            "x-si-buyer-cost-micro": "1234",
            "x-si-served-by": "seller-7",
            "x-si-attempts": "2",
            "Inference-Id": "inf_abc",
        ]
        let transport = MockTransport([
            .response(HTTPResponse(status: 200, headers: headers, body: Data(stream.utf8)))
        ])
        let gateway = Fixtures.gateway(transport)
        let result = try await gateway.complete(Fixtures.userRequest(tools: [ActionSchema.tool]), tier: .planning)

        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.toolCalls, [
            ToolCall(id: "call_1", name: "ios_actions", arguments: "{\"actions\":[{\"action\":\"wait\"}]}")
        ])
        XCTAssertEqual(
            result.usage,
            TokenUsage(promptTokens: 100, completionTokens: 20, totalTokens: 120, cachedPromptTokens: 80)
        )
        let telemetry = ResponseTelemetry(
            buyerCostMicro: 1234,
            servedBy: "seller-7",
            attempts: 2,
            inferenceID: "inf_abc"
        )
        XCTAssertEqual(result.telemetry, telemetry)

        // The tool call arguments go straight into the action guard.
        let actions = try ActionSchema.validate(json: Data(result.toolCalls[0].arguments.utf8))
        XCTAssertEqual(actions, [.wait])

        let records = await gateway.recentTelemetry
        XCTAssertEqual(records, [
            TelemetryRecord(
                tier: .planning,
                provider: .surplusIntelligence,
                model: "gpt-6.2-astra",
                status: 200,
                usage: result.usage,
                telemetry: telemetry
            )
        ])
    }

    func testTelemetryLogIsBounded() async throws {
        let count = InferenceGateway.telemetryCapacity + 5
        let transport = MockTransport(Array(repeating: Fixtures.ok(), count: count))
        let gateway = Fixtures.gateway(transport)
        for _ in 0..<count {
            _ = try await gateway.complete(Fixtures.frameRequest(), tier: .vision)
        }
        let records = await gateway.recentTelemetry
        XCTAssertEqual(records.count, InferenceGateway.telemetryCapacity)
    }
}
