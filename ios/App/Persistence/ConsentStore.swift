import Foundation
import OpenSkyCore

/// Persists `AIConsentState` in UserDefaults (non-secret). Keys never go here.
struct ConsentStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "ai.opensky.consent.state.v1"
    private let onboardingKey = "ai.opensky.onboarding.completed.v1"
    private let permissionsKey = "ai.opensky.permissions.answered.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadConsent() -> AIConsentState {
        guard let data = defaults.data(forKey: key) else { return .notAsked }
        return (try? JSONDecoder().decode(AIConsentState.self, from: data)) ?? .notAsked
    }

    func saveConsent(_ state: AIConsentState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }

    var onboardingCompleted: Bool {
        get { defaults.bool(forKey: onboardingKey) }
        nonmutating set { defaults.set(newValue, forKey: onboardingKey) }
    }

    var permissionsAnswered: Bool {
        get { defaults.bool(forKey: permissionsKey) }
        nonmutating set { defaults.set(newValue, forKey: permissionsKey) }
    }
}
