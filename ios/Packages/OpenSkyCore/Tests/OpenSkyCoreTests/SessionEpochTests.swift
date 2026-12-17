import XCTest
@testable import OpenSkyCore

final class SessionEpochTests: XCTestCase {
    private struct Boom: Error, Equatable {}

    func testBumpIsMonotonic() async {
        let epoch = SessionEpoch()
        let start = await epoch.current
        XCTAssertEqual(start, 0)
        let first = await epoch.bump(.touch)
        let second = await epoch.bump(.scroll)
        let third = await epoch.bump(.bargeIn)
        XCTAssertEqual([first, second, third], [1, 2, 3])
        let reason = await epoch.lastBumpReason
        XCTAssertEqual(reason, .bargeIn)
        let stale = await epoch.isCurrent(first)
        let fresh = await epoch.isCurrent(third)
        XCTAssertFalse(stale)
        XCTAssertTrue(fresh)
    }

    func testResultIsKeptWhenEpochDidNotMove() async throws {
        let epoch = SessionEpoch()
        let optional: Int? = try await epoch.runIfCurrent { 42 }
        XCTAssertEqual(optional, 42)
        let value: Int = try await epoch.run { 7 }
        XCTAssertEqual(value, 7)
    }

    func testResultIsDroppedWhenUserBargesInMidTurn() async throws {
        let epoch = SessionEpoch()
        let result: Int? = try await epoch.runIfCurrent {
            await epoch.bump(.bargeIn)
            return 42
        }
        XCTAssertNil(result)
        // A turn started after the bump is current again.
        let next: Int? = try await epoch.runIfCurrent { 1 }
        XCTAssertEqual(next, 1)
    }

    func testRunThrowsStaleEpochError() async {
        let epoch = SessionEpoch()
        await epoch.bump(.touch)
        await expectError(StaleEpochError(started: 1, current: 2)) {
            let value: Int = try await epoch.run {
                await epoch.bump(.scroll)
                return 1
            }
            return value
        }
    }

    func testOperationErrorsPropagate() async {
        let epoch = SessionEpoch()
        await expectError(Boom()) {
            let value: Int? = try await epoch.runIfCurrent { throw Boom() }
            return value
        }
    }

    func testStaleModelTurnIsDropped() async throws {
        let transport = MockTransport([Fixtures.ok()])
        let gateway = Fixtures.gateway(transport)
        let epoch = SessionEpoch()
        let result: InferenceResult? = try await epoch.runIfCurrent {
            let answer = try await gateway.complete(Fixtures.userRequest(), tier: .triage)
            // The user touched the screen while the model was answering.
            await epoch.bump(.touch)
            return answer
        }
        XCTAssertNil(result)
    }
}
