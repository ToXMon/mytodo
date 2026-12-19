// App Store compliance: edition flags (Guideline 3.1.1), the blocking AI
// consent gate (Guideline 5.1.2(i)) and the Keychain storage protocol.
import Foundation

// MARK: - Editions

/// The shipping edition. The app target chooses it at launch from its own
/// `APPSTORE_EDITION` / `OPENSOURCE_EDITION` compile flags via `bootstrap(_:)`.
/// OpenSkyCore itself is built once; edition-gated UI and StoreKit live in the app.
public enum Edition: String, Sendable, Equatable, CaseIterable {
    case appStore
    case openSource

    private static let lock = NSLock()
    // Locked around every read/write; `nonisolated(unsafe)` satisfies Swift 6.
    nonisolated(unsafe) private static var _current: Edition = {
        #if APPSTORE_EDITION
        return .appStore
        #elseif OPENSOURCE_EDITION
        return .openSource
        #else
        return .openSource
        #endif
    }()

    public static var current: Edition {
        lock.lock()
        defer { lock.unlock() }
        return _current
    }

    /// Call once from the app entry point so `Edition.current` matches the app
    /// target's compile-time edition, even when the package was built without
    /// those flags (Xcode does not forward them into local Swift packages).
    public static func bootstrap(_ edition: Edition) {
        lock.lock()
        _current = edition
        lock.unlock()
    }
}

public struct EditionFeatures: Sendable, Equatable {
    /// Free on-device mode (Tier 0).
    public let freeOnDeviceMode: Bool
    /// User-entered Surplus Intelligence and AkashML API keys (BYOK).
    public let bringYourOwnKeys: Bool
    /// Keyless x402 Base USDC rail and any crypto UI.
    public let x402CryptoRail: Bool
    /// StoreKit IAP credit packs.
    public let storeKitCreditPacks: Bool
    /// Paid inference is served through the backend proxy.
    public let backendProxy: Bool
    /// Optional local or private server URL.
    public let customServerURL: Bool
    /// Server-backed account deletion hook.
    public let accountDeletion: Bool

    public static func features(for edition: Edition) -> EditionFeatures {
        switch edition {
        case .appStore:
            return EditionFeatures(
                freeOnDeviceMode: true,
                bringYourOwnKeys: false,
                x402CryptoRail: false,
                storeKitCreditPacks: true,
                backendProxy: true,
                customServerURL: true,
                accountDeletion: true
            )
        case .openSource:
            return EditionFeatures(
                freeOnDeviceMode: true,
                bringYourOwnKeys: true,
                x402CryptoRail: true,
                storeKitCreditPacks: false,
                backendProxy: false,
                customServerURL: true,
                accountDeletion: false
            )
        }
    }

    public static var current: EditionFeatures {
        features(for: Edition.current)
    }
}

// MARK: - AI consent gate

/// What the blocking, tap-to-accept consent sheet must show. It is a sheet
/// with an explicit Accept button, never a dismissible banner.
public struct AIConsentDisclosure: Sendable, Equatable {
    public struct Recipient: Sendable, Equatable {
        public let name: String
        public let detail: String
    }

    /// Bump when the recipients or the data change. Consent given for an
    /// older version no longer permits cloud calls.
    public let version: Int
    public let recipients: [Recipient]
    public let dataTransmitted: [String]

    public static let current = AIConsentDisclosure(
        version: 1,
        recipients: [
            Recipient(name: "Surplus Intelligence", detail: "ZDR providers"),
            Recipient(name: "AkashML", detail: "managed non-community open-weight models"),
        ],
        dataTransmitted: [
            "downscaled screenshots",
            "text and transcripts",
        ]
    )
}

public enum AIConsentState: Sendable, Equatable, Codable {
    case notAsked
    case declined
    case accepted(disclosureVersion: Int, at: Date)

    public func permitsCloudCalls(for disclosure: AIConsentDisclosure) -> Bool {
        if case .accepted(let version, _) = self {
            return version == disclosure.version
        }
        return false
    }
}

/// Holds the consent state. `InferenceGateway` calls `requireAccepted()`
/// before every cloud turn, so no cloud call is possible without consent.
/// Persisting the state between launches belongs to the app target.
public actor AIConsentGate {
    public let disclosure: AIConsentDisclosure
    private var current: AIConsentState

    public init(
        state: AIConsentState = .notAsked,
        disclosure: AIConsentDisclosure = .current
    ) {
        self.current = state
        self.disclosure = disclosure
    }

    public var state: AIConsentState { current }

    /// Call only from the consent sheet's Accept button.
    public func accept(at date: Date = Date()) {
        current = .accepted(disclosureVersion: disclosure.version, at: date)
    }

    public func decline() {
        current = .declined
    }

    public func revoke() {
        current = .notAsked
    }

    public func requireAccepted() throws {
        guard current.permitsCloudCalls(for: disclosure) else {
            throw InferenceError.consentRequired
        }
    }
}

// MARK: - Keychain

public enum KeychainItem: String, Sendable, Equatable, Hashable, CaseIterable {
    case surplusAPIKey = "surplus-intelligence-api-key"
    case akashMLAPIKey = "akashml-api-key"
}

/// Secret storage. The real implementation (Security framework, iOS Keychain,
/// not synchronizable) lives in the app target. Secrets must never be written
/// to UserDefaults, App Group plists or Shortcuts.
public protocol KeychainStore: Sendable {
    func read(_ item: KeychainItem) async throws -> String?
    func write(_ value: String, for item: KeychainItem) async throws
    func delete(_ item: KeychainItem) async throws
}

/// Test double. Not for production use.
public actor InMemoryKeychainStore: KeychainStore {
    private var items: [KeychainItem: String] = [:]

    public init() {}

    public func read(_ item: KeychainItem) async throws -> String? {
        items[item]
    }

    public func write(_ value: String, for item: KeychainItem) async throws {
        items[item] = value
    }

    public func delete(_ item: KeychainItem) async throws {
        items[item] = nil
    }
}

public struct MissingAPIKeyError: Error, Equatable, Sendable {
    public let provider: ProviderID
}

/// BYOK: reads the user's own keys from the Keychain. The App Store app target
/// must not present key-entry UI (CMP-05); it uses a proxy key provider instead.
/// The type stays in the package so a single OpenSkyCore binary works for both
/// app schemes (Xcode does not rebuild the package per edition flag).
public struct KeychainAPIKeyProvider: APIKeyProvider {
    private let store: any KeychainStore

    public init(store: any KeychainStore) {
        self.store = store
    }

    public func apiKey(for provider: ProviderID) async throws -> String {
        let item: KeychainItem
        switch provider {
        case .surplusIntelligence:
            item = .surplusAPIKey
        case .akashML:
            item = .akashMLAPIKey
        }
        guard let key = try await store.read(item), !key.isEmpty else {
            throw MissingAPIKeyError(provider: provider)
        }
        return key
    }
}
