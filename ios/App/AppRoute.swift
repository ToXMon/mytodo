import Foundation

/// Top-level navigation destinations driven by the UX state machine.
enum AppRoute: Equatable, Sendable {
    case onboarding(page: Int)
    case consentGate(returnTo: ConsentReturn)
    case permissions(step: PermissionStep)
    case idle
    case session
}

enum ConsentReturn: Equatable, Sendable {
    case permissions
    case idle
    case pendingCloudUtterance
}

enum PermissionStep: Int, Equatable, Sendable, CaseIterable {
    case microphone
    case speech
    case screenSharing
}
