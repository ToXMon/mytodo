import Foundation
import OpenSkyCore

enum GatewayFactory {
    /// Points providers at the local mock gateway. Never at live endpoints from tests.
    static func makeMockGateway(
        consent: AIConsentGate,
        keyStore: any KeychainStore,
        surplusBase: URL = URL(string: "http://127.0.0.1:8787/surplus")!,
        akashBase: URL = URL(string: "http://127.0.0.1:8787/akash/v1")!
    ) -> InferenceGateway {
        let transport = URLSessionTransport()
        let keys: any APIKeyProvider = makeKeys(store: keyStore)
        let surplus = SurplusIntelligenceProvider(
            baseURL: surplusBase,
            transport: transport,
            keys: keys
        )
        let akash = AkashMLProvider(
            baseURL: akashBase,
            transport: transport,
            keys: keys
        )
        return InferenceGateway(surplus: surplus, akash: akash, consent: consent)
    }

    private static func makeKeys(store: any KeychainStore) -> any APIKeyProvider {
        #if APPSTORE_EDITION
        return ProxyAPIKeyProvider()
        #else
        return KeychainAPIKeyProvider(store: store)
        #endif
    }

    /// Seeds mock keys into Keychain for Simulator DEBUG runs (OPENSOURCE only).
    static func seedMockKeysIfNeeded(store: any KeychainStore) async {
        #if OPENSOURCE_EDITION
        if (try? await store.read(.surplusAPIKey)) == nil {
            try? await store.write("mock-key", for: .surplusAPIKey)
        }
        if (try? await store.read(.akashMLAPIKey)) == nil {
            try? await store.write("mock-key", for: .akashMLAPIKey)
        }
        #endif
    }
}
