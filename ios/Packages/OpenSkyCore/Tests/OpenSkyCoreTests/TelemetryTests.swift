import Foundation
import XCTest
@testable import OpenSkyCore

final class TelemetryTests: XCTestCase {
    func testParsesAllTelemetryHeaders() {
        let response = HTTPResponse(status: 200, headers: [
            "x-si-buyer-cost-micro": "4521",
            "x-si-served-by": "zdr-seller-3",
            "x-si-attempts": "2",
            "Inference-Id": "inf_01HXYZ",
        ])
        XCTAssertEqual(
            ResponseTelemetry(response: response),
            ResponseTelemetry(buyerCostMicro: 4521, servedBy: "zdr-seller-3", attempts: 2, inferenceID: "inf_01HXYZ")
        )
    }

    func testHeaderNamesAreCaseInsensitive() {
        let response = HTTPResponse(status: 200, headers: [
            "X-SI-Buyer-Cost-Micro": " 10 ",
            "X-Si-Served-By": "seller",
            "X-SI-ATTEMPTS": "1",
            "inference-id": "inf_lower",
        ])
        XCTAssertEqual(
            ResponseTelemetry(response: response),
            ResponseTelemetry(buyerCostMicro: 10, servedBy: "seller", attempts: 1, inferenceID: "inf_lower")
        )
    }

    func testMissingAndInvalidHeadersBecomeNil() {
        XCTAssertEqual(
            ResponseTelemetry(response: HTTPResponse(status: 200)),
            ResponseTelemetry(buyerCostMicro: nil, servedBy: nil, attempts: nil, inferenceID: nil)
        )
        let response = HTTPResponse(status: 200, headers: [
            "x-si-buyer-cost-micro": "12.5",
            "x-si-served-by": "",
            "x-si-attempts": "many",
            "Inference-Id": "   ",
        ])
        XCTAssertEqual(
            ResponseTelemetry(response: response),
            ResponseTelemetry(buyerCostMicro: nil, servedBy: nil, attempts: nil, inferenceID: nil)
        )
    }

    func testAkashResponseKeepsInferenceIDOnly() {
        let response = HTTPResponse(status: 200, headers: ["Inference-Id": "inf_akash"])
        let telemetry = ResponseTelemetry(response: response)
        XCTAssertEqual(telemetry.inferenceID, "inf_akash")
        XCTAssertNil(telemetry.buyerCostMicro)
        XCTAssertNil(telemetry.servedBy)
        XCTAssertNil(telemetry.attempts)
    }

    func testErrorCodeParsing() {
        let coded = Data("{\"error\":{\"message\":\"m\",\"type\":\"not_found_error\",\"code\":\"zdr_unavailable\"}}".utf8)
        XCTAssertEqual(ChatCompletionExchange.errorCode(in: coded), "zdr_unavailable")
        let typed = Data("{\"error\":{\"message\":\"m\",\"type\":\"overloaded_error\"}}".utf8)
        XCTAssertEqual(ChatCompletionExchange.errorCode(in: typed), "overloaded_error")
        XCTAssertNil(ChatCompletionExchange.errorCode(in: Data("{}".utf8)))
        XCTAssertNil(ChatCompletionExchange.errorCode(in: Data("<html>".utf8)))
        XCTAssertNil(ChatCompletionExchange.errorCode(in: Data()))
    }

    func testRetryAfterParsing() {
        func retryAfter(_ value: String?) -> TimeInterval? {
            var headers: [String: String] = [:]
            if let value {
                headers["retry-after"] = value
            }
            return ChatCompletionExchange.retryAfter(in: HTTPResponse(status: 503, headers: headers))
        }
        XCTAssertEqual(retryAfter("30"), 30)
        XCTAssertEqual(retryAfter(" 1.5 "), 1.5)
        XCTAssertEqual(retryAfter("0"), 0)
        XCTAssertNil(retryAfter(nil))
        XCTAssertNil(retryAfter("-1"))
        XCTAssertNil(retryAfter("soon"))
        XCTAssertNil(retryAfter("nan"))
        XCTAssertNil(retryAfter("Wed, 21 Oct 2026 07:28:00 GMT"))
    }
}
