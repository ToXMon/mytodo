import Foundation
import Observation
import OpenSkyCore
import SwiftUI

@MainActor
@Observable
final class AppModel {
    var route: AppRoute = .onboarding(page: 1)
    var showDestructiveSheet = false
    var showOfflineDetail = false
    var showBrowser = false
    var showSettings = false

    private(set) var consentState: AIConsentState = .notAsked
    private(set) var edition = Edition.current
    private(set) var features = EditionFeatures.current
    private(set) var didBootstrap = false

    let consentStore = ConsentStore()
    let keyStore = SecureKeychainStore()
    let consentGate: AIConsentGate
    private(set) var session: SessionController!

    init() {
        let store = ConsentStore()
        let initial = store.loadConsent()
        consentGate = AIConsentGate(state: initial)
        consentState = initial
    }

    func bootstrap() async {
        guard !didBootstrap else { return }
        await GatewayFactory.seedMockKeysIfNeeded(store: keyStore)
        let gateway = GatewayFactory.makeMockGateway(consent: consentGate, keyStore: keyStore)
        let controller = SessionController(consentGate: consentGate, gateway: gateway)
        controller.onNeedsConsent = { [weak self] in
            self?.route = .consentGate(returnTo: .pendingCloudUtterance)
        }
        controller.onShowConfirmation = { [weak self] in
            self?.showDestructiveSheet = true
        }
        controller.start()
        session = controller
        creditBootstrap()
        restoreRoute()
        didBootstrap = true
    }

    private func creditBootstrap() {
        #if APPSTORE_EDITION
        Task { await session.credits.loadProducts() }
        #endif
    }

    private func restoreRoute() {
        if !consentStore.onboardingCompleted {
            route = .onboarding(page: 1)
            return
        }
        consentState = consentStore.loadConsent()
        if case .notAsked = consentState {
            route = .consentGate(returnTo: .permissions)
            return
        }
        if !consentStore.permissionsAnswered {
            route = .permissions(step: .microphone)
            return
        }
        route = .idle
    }

    // MARK: - Onboarding

    func continueOnboarding(from page: Int) {
        if page < 3 {
            route = .onboarding(page: page + 1)
        } else {
            route = .consentGate(returnTo: .permissions)
        }
    }

    func backOnboarding(from page: Int) {
        if page > 1 {
            route = .onboarding(page: page - 1)
        }
    }

    // MARK: - Consent

    func acceptConsent() async {
        await consentGate.accept()
        let state = await consentGate.state
        consentState = state
        consentStore.saveConsent(state)
        consentStore.onboardingCompleted = true
        await advanceAfterConsent(returnTo: currentConsentReturn())
    }

    func declineConsent() async {
        await consentGate.decline()
        let state = await consentGate.state
        consentState = state
        consentStore.saveConsent(state)
        consentStore.onboardingCompleted = true
        await advanceAfterConsent(returnTo: currentConsentReturn())
    }

    func revokeConsent() async {
        await consentGate.decline()
        let state = await consentGate.state
        consentState = state
        consentStore.saveConsent(state)
        await session.epoch.bump(.bargeIn)
        await session.actionGuard.invalidateAll()
    }

    private func currentConsentReturn() -> ConsentReturn {
        if case .consentGate(let ret) = route {
            return ret
        }
        return .idle
    }

    private func advanceAfterConsent(returnTo: ConsentReturn) async {
        switch returnTo {
        case .permissions:
            if consentStore.permissionsAnswered {
                route = .idle
            } else {
                route = .permissions(step: .microphone)
            }
        case .idle:
            route = .idle
        case .pendingCloudUtterance:
            route = .session
            await session.resumePendingCloudIfAny()
        }
    }

    // MARK: - Permissions

    func answerPermission(allow: Bool) async {
        guard case .permissions(let step) = route else { return }
        if allow {
            _ = await session.voice.requestPermissions()
        }
        if let next = PermissionStep(rawValue: step.rawValue + 1) {
            route = .permissions(step: next)
        } else {
            consentStore.permissionsAnswered = true
            route = .idle
        }
    }

    // MARK: - Session

    func enterSession() async {
        route = .session
        await session.beginSharingSession()
    }

    func leaveSession() async {
        await session.stopSharingSession()
        route = .idle
    }

    func confirmDestructive() async {
        showDestructiveSheet = false
        await session.confirmDestructive()
    }

    func cancelDestructive() async {
        showDestructiveSheet = false
        await session.cancelConfirmation(reason: "user")
    }
}
