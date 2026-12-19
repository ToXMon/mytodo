import Foundation
import XCTest
@testable import OpenSkyCore

final class ComplianceConfigTests: XCTestCase {
    // MARK: - Editions

    func testAppStoreEditionFeatures() {
        let features = EditionFeatures.features(for: .appStore)
        XCTAssertTrue(features.freeOnDeviceMode)
        XCTAssertFalse(features.bringYourOwnKeys, "no raw third-party BYOK unlock wall")
        XCTAssertFalse(features.x402CryptoRail, "no crypto, USDC or x402 UI")
        XCTAssertTrue(features.storeKitCreditPacks)
        XCTAssertTrue(features.backendProxy)
        XCTAssertTrue(features.customServerURL)
        XCTAssertTrue(features.accountDeletion)
    }

    func testOpenSourceEditionFeatures() {
        let features = EditionFeatures.features(for: .openSource)
        XCTAssertTrue(features.freeOnDeviceMode)
        XCTAssertTrue(features.bringYourOwnKeys)
        XCTAssertTrue(features.x402CryptoRail)
        XCTAssertFalse(features.storeKitCreditPacks)
        XCTAssertFalse(features.backendProxy)
        XCTAssertTrue(features.customServerURL)
        XCTAssertFalse(features.accountDeletion)
    }

    func testCurrentEditionFollowsTheCompileTimeFlag() {
        #if APPSTORE_EDITION
        Edition.bootstrap(.appStore)
        XCTAssertEqual(Edition.current, .appStore)
        #else
        Edition.bootstrap(.openSource)
        XCTAssertEqual(Edition.current, .openSource)
        #endif
        XCTAssertEqual(EditionFeatures.current, EditionFeatures.features(for: Edition.current))
    }

    func testBootstrapOverridesPackageDefault() {
        Edition.bootstrap(.appStore)
        XCTAssertEqual(Edition.current, .appStore)
        Edition.bootstrap(.openSource)
        XCTAssertEqual(Edition.current, .openSource)
        #if APPSTORE_EDITION
        Edition.bootstrap(.appStore)
        #else
        Edition.bootstrap(.openSource)
        #endif
    }

    func testExactlyOneEditionFlagIsDefined() {
        var defined = 0
        #if APPSTORE_EDITION
        defined += 1
        #endif
        #if OPENSOURCE_EDITION
        defined += 1
        #endif
        XCTAssertEqual(defined, 1)
    }

    // MARK: - Consent

    func testDisclosureNamesRecipientsAndData() {
        let disclosure = AIConsentDisclosure.current
        XCTAssertEqual(disclosure.recipients, [
            AIConsentDisclosure.Recipient(name: "Surplus Intelligence", detail: "ZDR providers"),
            AIConsentDisclosure.Recipient(name: "AkashML", detail: "managed non-community open-weight models"),
        ])
        XCTAssertEqual(disclosure.dataTransmitted, ["downscaled screenshots", "text and transcripts"])
        XCTAssertGreaterThanOrEqual(disclosure.version, 1)
    }

    func testOnlyAcceptanceOfTheCurrentDisclosurePermitsCloudCalls() {
        let disclosure = AIConsentDisclosure.current
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(AIConsentState.notAsked.permitsCloudCalls(for: disclosure))
        XCTAssertFalse(AIConsentState.declined.permitsCloudCalls(for: disclosure))
        XCTAssertFalse(
            AIConsentState.accepted(disclosureVersion: disclosure.version + 1, at: date)
                .permitsCloudCalls(for: disclosure)
        )
        XCTAssertTrue(
            AIConsentState.accepted(disclosureVersion: disclosure.version, at: date)
                .permitsCloudCalls(for: disclosure)
        )
    }

    func testConsentGateTransitions() async throws {
        let gate = AIConsentGate()
        let initial = await gate.state
        XCTAssertEqual(initial, .notAsked)
        await expectError(InferenceError.consentRequired) {
            try await gate.requireAccepted()
        }

        await gate.decline()
        await expectError(InferenceError.consentRequired) {
            try await gate.requireAccepted()
        }

        let date = Date(timeIntervalSince1970: 42)
        await gate.accept(at: date)
        let accepted = await gate.state
        XCTAssertEqual(accepted, .accepted(disclosureVersion: AIConsentDisclosure.current.version, at: date))
        try await gate.requireAccepted()

        await gate.revoke()
        await expectError(InferenceError.consentRequired) {
            try await gate.requireAccepted()
        }
    }

    func testConsentStateRoundTripsThroughCodable() throws {
        let states: [AIConsentState] = [
            .notAsked,
            .declined,
            .accepted(disclosureVersion: 1, at: Date(timeIntervalSince1970: 1000)),
        ]
        for state in states {
            let data = try JSONEncoder().encode(state)
            XCTAssertEqual(try JSONDecoder().decode(AIConsentState.self, from: data), state)
        }
    }

    // MARK: - Keychain

    func testInMemoryKeychainStore() async throws {
        let store = InMemoryKeychainStore()
        let empty = try await store.read(.surplusAPIKey)
        XCTAssertNil(empty)
        try await store.write("sk-test-1", for: .surplusAPIKey)
        try await store.write("sk-test-2", for: .surplusAPIKey)
        let stored = try await store.read(.surplusAPIKey)
        XCTAssertEqual(stored, "sk-test-2")
        let other = try await store.read(.akashMLAPIKey)
        XCTAssertNil(other)
        try await store.delete(.surplusAPIKey)
        let deleted = try await store.read(.surplusAPIKey)
        XCTAssertNil(deleted)
    }

    func testKeychainAPIKeyProviderReadsBYOKKeys() async throws {
        let store = InMemoryKeychainStore()
        let keys = KeychainAPIKeyProvider(store: store)
        await expectError(MissingAPIKeyError(provider: .surplusIntelligence)) {
            try await keys.apiKey(for: .surplusIntelligence)
        }
        try await store.write("surplus-key", for: .surplusAPIKey)
        try await store.write("", for: .akashMLAPIKey)
        let surplus = try await keys.apiKey(for: .surplusIntelligence)
        XCTAssertEqual(surplus, "surplus-key")
        await expectError(MissingAPIKeyError(provider: .akashML)) {
            try await keys.apiKey(for: .akashML)
        }
    }

    func testMissingKeyStopsTheTurnWithoutSendingAnything() async throws {
        let transport = MockTransport([Fixtures.ok()])
        let keys = KeychainAPIKeyProvider(store: InMemoryKeychainStore())
        let gateway = InferenceGateway(
            surplus: SurplusIntelligenceProvider(
                baseURL: URL(string: Fixtures.surplusBase),
                transport: transport,
                keys: keys
            ),
            akash: AkashMLProvider(
                baseURL: URL(string: Fixtures.akashBase),
                transport: transport,
                keys: keys,
                catalog: Fixtures.managedCatalog
            ),
            consent: AIConsentGate(state: Fixtures.acceptedConsent)
        )
        await expectError(MissingAPIKeyError(provider: .surplusIntelligence)) {
            try await gateway.complete(Fixtures.userRequest(), tier: .triage)
        }
        let sent = await transport.requests
        XCTAssertTrue(sent.isEmpty)
    }
}
