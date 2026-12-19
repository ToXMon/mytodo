import XCTest
@testable import OpenSky

final class ModeBBridgeClientTests: XCTestCase {
    func testPlaintextWebSocketIsRefused() async {
        let client = ModeBBridgeClient()
        do {
            try await client.configure(hostURL: URL(string: "ws://example.com/bridge")!)
            XCTFail("expected plaintext refusal")
        } catch ModeBBridgeClient.BridgeError.plaintextRefused {
            // expected
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testSecureWebSocketIsAccepted() async throws {
        let client = ModeBBridgeClient()
        try await client.configure(hostURL: URL(string: "wss://example.com/bridge")!)
        try await client.connect()
        let result = try await client.invoke("freefall_observe")
        XCTAssertEqual(result["method"], "freefall_observe")
    }

    func testUnknownMethodIsRejected() async throws {
        let client = ModeBBridgeClient()
        try await client.configure(hostURL: URL(string: "wss://example.com/bridge")!)
        try await client.connect()
        do {
            _ = try await client.invoke("click_everywhere")
            XCTFail("expected unsupported method")
        } catch ModeBBridgeClient.BridgeError.unsupportedMethod {
            // expected
        }
    }
}
