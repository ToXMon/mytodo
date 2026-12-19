import XCTest
@testable import OpenSky

final class SingleFlightLockTests: XCTestCase {
    func testSecondCallIsSkippedWhileInFlight() async {
        let lock = SingleFlightLock()
        await withTaskGroup(of: Int?.self) { group in
            group.addTask {
                await lock.runIfIdle {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    return 1
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 20_000_000)
                return await lock.runIfIdle { 2 }
            }
            var values: [Int?] = []
            for await value in group {
                values.append(value)
            }
            XCTAssertTrue(values.contains(1))
            XCTAssertTrue(values.contains(nil))
        }
    }
}
