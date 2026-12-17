import Foundation
import XCTest
@testable import OpenSkyCore

/// The control on the left half is "Next"; the one on the right half is "Send".
private func sendOrNext(_ point: NormalizedPoint) -> String? {
    point.x < 0.5 ? "Next" : "Send"
}

final class ActionGuardTests: XCTestCase {
    private func validate(_ json: String) throws -> [AgentAction] {
        try ActionSchema.validate(json: Data(json.utf8))
    }

    private func assertRejects(
        _ json: String,
        _ expected: ActionGuardError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try validate(json), file: file, line: line) { error in
            XCTAssertEqual(error as? ActionGuardError, expected, file: file, line: line)
        }
    }

    private func batch(count: Int) -> String {
        let items = Array(repeating: "{\"action\":\"wait\"}", count: count).joined(separator: ",")
        return "{\"actions\":[\(items)]}"
    }

    // MARK: - Schema

    func testValidBatchDecodesEveryActionType() throws {
        let json = """
            {"actions":[
              {"action":"tap","x":0.5,"y":0.25},
              {"action":"double_tap","x":0,"y":1},
              {"action":"long_press","x":1,"y":0},
              {"action":"scroll","dy":-600},
              {"action":"type","text":"hello"},
              {"action":"open","text":"Safari"},
              {"action":"label","text":"Here","x":0.1,"y":0.2},
              {"action":"box","x":0.5,"y":0.5,"w":0.5,"h":0.25}
            ]}
            """
        let actions = try validate(json)
        XCTAssertEqual(actions.count, 8)
        XCTAssertEqual(actions[0], .tap(try XCTUnwrap(NormalizedPoint(x: 0.5, y: 0.25))))
        XCTAssertEqual(actions[1], .doubleTap(try XCTUnwrap(NormalizedPoint(x: 0, y: 1))))
        XCTAssertEqual(actions[2], .longPress(try XCTUnwrap(NormalizedPoint(x: 1, y: 0))))
        XCTAssertEqual(actions[3], .scroll(dy: -600))
        XCTAssertEqual(actions[4], .type(text: "hello"))
        XCTAssertEqual(actions[5], .open(.browser))
        XCTAssertEqual(actions[6], .label(text: "Here", at: try XCTUnwrap(NormalizedPoint(x: 0.1, y: 0.2))))
        XCTAssertEqual(
            actions[7],
            .box(try XCTUnwrap(NormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.25)))
        )
        XCTAssertEqual(try validate("{\"actions\":[{\"action\":\"wait\"}]}"), [.wait])
    }

    func testBatchCapIsEight() throws {
        XCTAssertEqual(ActionSchema.maxActionsPerBatch, 8)
        XCTAssertEqual(try validate(batch(count: 8)).count, 8)
        assertRejects(batch(count: 9), .invalidBatchSize(9))
        assertRejects(batch(count: 50), .invalidBatchSize(50))
        assertRejects("{\"actions\":[]}", .invalidBatchSize(0))
    }

    func testMalformedEnvelopeIsRejected() {
        assertRejects("not json", .invalidJSON)
        assertRejects("", .invalidJSON)
        assertRejects("[]", .invalidSchema)
        assertRejects("{}", .missingField("actions"))
        assertRejects("{\"actions\":{}}", .invalidSchema)
        assertRejects("{\"actions\":[\"tap\"]}", .invalidSchema)
        assertRejects("{\"actions\":[{\"action\":\"wait\"}],\"confirmed\":true}", .unknownField("confirmed"))
    }

    func testUnknownActionTypesAreRejected() {
        assertRejects("{\"actions\":[{\"action\":\"swipe_to_pay\"}]}", .unsupportedAction("swipe_to_pay"))
        assertRejects("{\"actions\":[{\"action\":\"click\",\"x\":0.5,\"y\":0.5}]}", .unsupportedAction("click"))
        assertRejects("{\"actions\":[{\"action\":\"press\",\"text\":\"enter\"}]}", .unsupportedAction("press"))
        assertRejects("{\"actions\":[{\"action\":\"computer_20241022\"}]}", .unsupportedAction("computer_20241022"))
        assertRejects("{\"actions\":[{\"x\":0.5,\"y\":0.5}]}", .missingField("action"))
        assertRejects("{\"actions\":[{\"action\":7}]}", .missingField("action"))
    }

    func testUnknownAndMissingFieldsAreRejected() {
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":0.5,\"y\":0.5,\"confirmed\":true}]}", .unknownField("confirmed"))
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":0.5,\"y\":0.5,\"text\":\"Send\"}]}", .unknownField("text"))
        assertRejects("{\"actions\":[{\"action\":\"wait\",\"seconds\":5}]}", .unknownField("seconds"))
        assertRejects("{\"actions\":[{\"action\":\"scroll\",\"dy\":5,\"x\":0.5}]}", .unknownField("x"))
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":0.5}]}", .missingField("y"))
        assertRejects("{\"actions\":[{\"action\":\"tap\"}]}", .missingField("x"))
        assertRejects("{\"actions\":[{\"action\":\"scroll\"}]}", .missingField("dy"))
        assertRejects("{\"actions\":[{\"action\":\"type\"}]}", .missingField("text"))
        assertRejects("{\"actions\":[{\"action\":\"box\",\"x\":0.1,\"y\":0.1,\"w\":0.1}]}", .missingField("h"))
    }

    func testCoordinatesMustBeNormalized() {
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":-0.01,\"y\":0.5}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":0.5,\"y\":1.01}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":500,\"y\":400}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":\"0.5\",\"y\":0.5}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":true,\"y\":0.5}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"tap\",\"x\":null,\"y\":0.5}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"label\",\"text\":\"a\",\"x\":2,\"y\":0.5}]}", .invalidPosition)
        // NaN, Infinity and overflowing literals are not JSON numbers in [0,1].
        XCTAssertThrowsError(try validate("{\"actions\":[{\"action\":\"tap\",\"x\":NaN,\"y\":0.5}]}"))
        XCTAssertThrowsError(try validate("{\"actions\":[{\"action\":\"tap\",\"x\":Infinity,\"y\":0.5}]}"))
        XCTAssertThrowsError(try validate("{\"actions\":[{\"action\":\"tap\",\"x\":1e999,\"y\":0.5}]}"))
    }

    func testNormalizedPointRejectsNonFiniteAndOutOfRange() {
        XCTAssertNil(NormalizedPoint(x: .nan, y: 0.5))
        XCTAssertNil(NormalizedPoint(x: 0.5, y: .nan))
        XCTAssertNil(NormalizedPoint(x: .infinity, y: 0.5))
        XCTAssertNil(NormalizedPoint(x: 0.5, y: -Double.infinity))
        XCTAssertNil(NormalizedPoint(x: -0.0001, y: 0.5))
        XCTAssertNil(NormalizedPoint(x: 0.5, y: 1.0001))
        XCTAssertNotNil(NormalizedPoint(x: 0, y: 0))
        XCTAssertNotNil(NormalizedPoint(x: 1, y: 1))
    }

    func testMappingToViewport() throws {
        let viewport = try XCTUnwrap(ViewportSize(width: 400, height: 800))
        let middle = try XCTUnwrap(NormalizedPoint(x: 0.5, y: 0.25))
        XCTAssertEqual(middle.mapped(to: viewport), ViewportPoint(x: 200, y: 200))
        let origin = try XCTUnwrap(NormalizedPoint(x: 0, y: 0))
        XCTAssertEqual(origin.mapped(to: viewport), ViewportPoint(x: 0, y: 0))
        // 1.0 stays inside the viewport.
        let corner = try XCTUnwrap(NormalizedPoint(x: 1, y: 1))
        XCTAssertEqual(corner.mapped(to: viewport), ViewportPoint(x: 399, y: 799))

        let rect = try XCTUnwrap(NormalizedRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25))
        XCTAssertEqual(rect.mapped(to: viewport), ViewportRect(x: 100, y: 400, width: 200, height: 200))

        XCTAssertNil(ViewportSize(width: 0, height: 800))
        XCTAssertNil(ViewportSize(width: -1, height: 800))
        XCTAssertNil(ViewportSize(width: .nan, height: 800))
        XCTAssertNil(ViewportSize(width: 400, height: .infinity))
    }

    func testRegionsMustStayInsideTheUnitSquare() {
        XCTAssertNotNil(NormalizedRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertNil(NormalizedRect(x: 0.6, y: 0, width: 0.5, height: 0.5))
        XCTAssertNil(NormalizedRect(x: 0, y: 0.6, width: 0.5, height: 0.5))
        XCTAssertNil(NormalizedRect(x: 0, y: 0, width: 0, height: 0.5))
        XCTAssertNil(NormalizedRect(x: 0, y: 0, width: 0.5, height: -0.1))
        XCTAssertNil(NormalizedRect(x: 0, y: 0, width: .nan, height: 0.5))
        XCTAssertNil(NormalizedRect(x: 0, y: 0, width: .infinity, height: 0.5))
        assertRejects("{\"actions\":[{\"action\":\"box\",\"x\":0.6,\"y\":0,\"w\":0.5,\"h\":0.5}]}", .invalidRegion)
        assertRejects("{\"actions\":[{\"action\":\"box\",\"x\":0,\"y\":0,\"w\":0,\"h\":0.5}]}", .invalidRegion)
        assertRejects("{\"actions\":[{\"action\":\"box\",\"x\":1.5,\"y\":0,\"w\":0.1,\"h\":0.1}]}", .invalidPosition)
        assertRejects("{\"actions\":[{\"action\":\"box\",\"x\":0,\"y\":0,\"w\":\"1\",\"h\":0.1}]}", .invalidPosition)
    }

    func testScrollTextAndAppRules() throws {
        XCTAssertEqual(try validate("{\"actions\":[{\"action\":\"scroll\",\"dy\":3000}]}"), [.scroll(dy: 3000)])
        assertRejects("{\"actions\":[{\"action\":\"scroll\",\"dy\":3001}]}", .invalidScroll)
        assertRejects("{\"actions\":[{\"action\":\"scroll\",\"dy\":-3001}]}", .invalidScroll)
        assertRejects("{\"actions\":[{\"action\":\"scroll\",\"dy\":1.5}]}", .invalidScroll)
        assertRejects("{\"actions\":[{\"action\":\"scroll\",\"dy\":\"600\"}]}", .invalidScroll)
        assertRejects("{\"actions\":[{\"action\":\"type\",\"text\":\"\"}]}", .invalidText)
        assertRejects("{\"actions\":[{\"action\":\"type\",\"text\":5}]}", .invalidText)
        let long = String(repeating: "a", count: ActionSchema.maxTextLength + 1)
        assertRejects("{\"actions\":[{\"action\":\"type\",\"text\":\"\(long)\"}]}", .invalidText)
        assertRejects("{\"actions\":[{\"action\":\"open\",\"text\":\"Terminal\"}]}", .unsupportedApp("Terminal"))
    }

    func testToolDefinitionIsAFunctionToolWithTheCap() throws {
        let encoded = try JSONEncoder().encode(ActionSchema.tool)
        let json = try Fixtures.json(encoded)
        XCTAssertEqual(json["type"]?.stringValue, "function")
        XCTAssertEqual(json["function"]?["name"]?.stringValue, "ios_actions")
        let actions = json["function"]?["parameters"]?["properties"]?["actions"]
        XCTAssertEqual(actions?["maxItems"]?.numberValue, 8)
        XCTAssertEqual(actions?["minItems"]?.numberValue, 1)
    }

    // MARK: - Destructive classification

    private func point() throws -> NormalizedPoint {
        try XCTUnwrap(NormalizedPoint(x: 0.5, y: 0.5))
    }

    func testDestructiveTargetsRequirePhysicalConfirmation() throws {
        let tap = AgentAction.tap(try point())
        let labels = [
            "Send": "send", "Send message": "send", "Delete": "delet", "Delete account": "delet",
            "Pay now": "pay", "Payment": "pay", "Buy": "buy", "Purchase": "purchas",
            "Place order": "order", "Submit": "submit", "Remove item": "remov",
            "Transfer funds": "transfer", "Post": "post", "Confirm": "confirm",
        ]
        for (label, keyword) in labels {
            XCTAssertEqual(
                DestructiveClassifier.classify(tap, targetLabel: label),
                .requiresPhysicalConfirmation(.destructiveTarget(keyword: keyword)),
                label
            )
        }
        XCTAssertEqual(
            DestructiveClassifier.classify(.doubleTap(try point()), targetLabel: "DELETE"),
            .requiresPhysicalConfirmation(.destructiveTarget(keyword: "delet"))
        )
        XCTAssertEqual(
            DestructiveClassifier.classify(.longPress(try point()), targetLabel: "Send"),
            .requiresPhysicalConfirmation(.destructiveTarget(keyword: "send"))
        )
    }

    func testUnknownTargetsRequirePhysicalConfirmation() throws {
        let tap = AgentAction.tap(try point())
        XCTAssertEqual(
            DestructiveClassifier.classify(tap, targetLabel: nil),
            .requiresPhysicalConfirmation(.unknownTarget)
        )
        XCTAssertEqual(
            DestructiveClassifier.classify(tap, targetLabel: ""),
            .requiresPhysicalConfirmation(.unknownTarget)
        )
        XCTAssertEqual(
            DestructiveClassifier.classify(tap, targetLabel: "  >> "),
            .requiresPhysicalConfirmation(.unknownTarget)
        )
    }

    func testBenignActionsAreAllowed() throws {
        let tap = AgentAction.tap(try point())
        for label in ["Next", "Search", "Open menu", "Back", "Show details"] {
            XCTAssertEqual(DestructiveClassifier.classify(tap, targetLabel: label), .allowed, label)
        }
        XCTAssertEqual(DestructiveClassifier.classify(.scroll(dy: 600), targetLabel: nil), .allowed)
        XCTAssertEqual(DestructiveClassifier.classify(.open(.mail), targetLabel: nil), .allowed)
        XCTAssertEqual(DestructiveClassifier.classify(.wait, targetLabel: nil), .allowed)
        XCTAssertEqual(DestructiveClassifier.classify(.type(text: "hello"), targetLabel: nil), .allowed)
        XCTAssertEqual(
            DestructiveClassifier.classify(.type(text: "hello\n"), targetLabel: nil),
            .requiresPhysicalConfirmation(.submitsText)
        )
    }

    // MARK: - Confirmation cannot be bypassed

    private let twoTaps = Data(
        "{\"actions\":[{\"action\":\"tap\",\"x\":0.1,\"y\":0.1},{\"action\":\"tap\",\"x\":0.9,\"y\":0.9}]}".utf8
    )

    func testAllowedActionNeedsNoConfirmation() async throws {
        let actionGuard = ActionGuard()
        let reviewed = try await actionGuard.review(json: twoTaps, targetLabel: { point in sendOrNext(point) })
        XCTAssertEqual(reviewed.map { $0.verdict }, [
            .allowed,
            .requiresPhysicalConfirmation(.destructiveTarget(keyword: "send")),
        ])
        let permit = try await actionGuard.authorize(reviewed[0])
        XCTAssertEqual(permit.action, reviewed[0].action)
    }

    func testDestructiveActionWithoutConfirmationIsRefused() async throws {
        let actionGuard = ActionGuard()
        let reviewed = try await actionGuard.review(json: twoTaps, targetLabel: { point in sendOrNext(point) })
        await expectError(ActionGuardError.confirmationRequired) {
            try await actionGuard.authorize(reviewed[1])
        }
        await expectError(ActionGuardError.confirmationRequired) {
            try await actionGuard.authorize(reviewed[1], confirmation: nil)
        }
    }

    func testDestructiveActionWithPhysicalConfirmationIsAuthorizedOnce() async throws {
        let actionGuard = ActionGuard()
        let reviewed = try await actionGuard.review(json: twoTaps, targetLabel: { point in sendOrNext(point) })
        let send = reviewed[1]
        let confirmation = await PhysicalConfirmation(userTappedConfirmFor: send)
        let permit = try await actionGuard.authorize(send, confirmation: confirmation)
        XCTAssertEqual(permit.action, send.action)
        // "Allow once": the same review cannot be replayed.
        await expectError(ActionGuardError.staleReview) {
            try await actionGuard.authorize(send, confirmation: confirmation)
        }
    }

    func testConfirmationForAnotherActionIsRefused() async throws {
        let actionGuard = ActionGuard()
        let json = Data(
            "{\"actions\":[{\"action\":\"tap\",\"x\":0.8,\"y\":0.1},{\"action\":\"tap\",\"x\":0.9,\"y\":0.9}]}".utf8
        )
        let reviewed = try await actionGuard.review(json: json, targetLabel: { point in sendOrNext(point) })
        let confirmation = await PhysicalConfirmation(userTappedConfirmFor: reviewed[0])
        await expectError(ActionGuardError.confirmationMismatch) {
            try await actionGuard.authorize(reviewed[1], confirmation: confirmation)
        }
    }

    func testUnresolvedTapsAlwaysNeedConfirmation() async throws {
        let actionGuard = ActionGuard()
        let reviewed = try await actionGuard.review(json: twoTaps)
        XCTAssertEqual(reviewed.map { $0.verdict }, [
            .requiresPhysicalConfirmation(.unknownTarget),
            .requiresPhysicalConfirmation(.unknownTarget),
        ])
    }

    func testNewBatchAndInvalidationMakeOldReviewsStale() async throws {
        let actionGuard = ActionGuard()
        let first = try await actionGuard.review(json: twoTaps, targetLabel: { point in sendOrNext(point) })
        let second = try await actionGuard.review(json: twoTaps, targetLabel: { point in sendOrNext(point) })
        await expectError(ActionGuardError.staleReview) {
            try await actionGuard.authorize(first[0])
        }
        await actionGuard.invalidateAll()
        await expectError(ActionGuardError.staleReview) {
            try await actionGuard.authorize(second[0])
        }
    }

    func testInvalidBatchIsRejectedByReview() async {
        let actionGuard = ActionGuard()
        let json = Data("{\"actions\":[{\"action\":\"tap\",\"x\":7,\"y\":0.1}]}".utf8)
        await expectError(ActionGuardError.invalidPosition) {
            try await actionGuard.review(json: json)
        }
    }
}
