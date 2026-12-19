import XCTest
@testable import OpenSky

final class FrameDeltaFilterTests: XCTestCase {
    func testIdenticalFramesAreDropped() {
        var filter = FrameDeltaFilter()
        let bytes = [UInt8](repeating: 40, count: 64)
        let signature = bytes.withUnsafeBytes { raw in
            FrameDeltaFilter.signature(width: 8, height: 8, bytes: raw, bytesPerRow: 8)
        }
        XCTAssertTrue(filter.shouldSend(signature))
        XCTAssertFalse(filter.shouldSend(signature))
        filter.reset()
        XCTAssertTrue(filter.shouldSend(signature))
    }

    func testDifferentChecksumIsSent() {
        var filter = FrameDeltaFilter()
        var a = [UInt8](repeating: 10, count: 64)
        var b = [UInt8](repeating: 200, count: 64)
        let sigA = a.withUnsafeBytes {
            FrameDeltaFilter.signature(width: 8, height: 8, bytes: $0, bytesPerRow: 8)
        }
        let sigB = b.withUnsafeBytes {
            FrameDeltaFilter.signature(width: 8, height: 8, bytes: $0, bytesPerRow: 8)
        }
        XCTAssertTrue(filter.shouldSend(sigA))
        XCTAssertTrue(filter.shouldSend(sigB))
    }
}
