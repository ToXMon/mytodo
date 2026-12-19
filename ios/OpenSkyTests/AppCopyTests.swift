import XCTest
@testable import OpenSky
import OpenSkyCore

final class AppCopyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        #if APPSTORE_EDITION
        Edition.bootstrap(.appStore)
        #else
        Edition.bootstrap(.openSource)
        #endif
    }

    func testConsentCopyNamesBothProviders() {
        XCTAssertTrue(AppCopy.Consent.surplusName.contains("Surplus Intelligence"))
        XCTAssertTrue(AppCopy.Consent.surplusName.contains("ZDR"))
        XCTAssertTrue(AppCopy.Consent.akashName.contains("AkashML"))
        XCTAssertTrue(AppCopy.Consent.akashName.contains("managed non-community"))
        XCTAssertEqual(AppCopy.Consent.title, "Allow cloud AI?")
        XCTAssertEqual(AppCopy.Consent.allowCloudAI, "Allow cloud AI")
        XCTAssertEqual(AppCopy.Consent.useOnDeviceOnly, "Use on-device only")
    }

    func testEditionCompileFlagMatchesCore() {
        #if APPSTORE_EDITION
        XCTAssertEqual(Edition.current, .appStore)
        XCTAssertFalse(EditionFeatures.current.bringYourOwnKeys)
        XCTAssertTrue(EditionFeatures.current.storeKitCreditPacks)
        XCTAssertTrue(EditionFeatures.current.accountDeletion)
        #else
        XCTAssertEqual(Edition.current, .openSource)
        XCTAssertTrue(EditionFeatures.current.bringYourOwnKeys)
        XCTAssertFalse(EditionFeatures.current.storeKitCreditPacks)
        #endif
    }
}
