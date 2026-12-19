import ActivityKit
import Foundation

/// Live Activity controller. ActivityKit update/end are not MainActor-isolated;
/// we keep a local handle and hop off the main actor for those calls.
final class SharingActivityController: @unchecked Sendable {
    private let lock = NSLock()
    private var activity: Activity<SharingActivityAttributes>?
    private var startedAt: Date?

    @MainActor
    func start(sessionID: String, subState: SharingSubState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        let start = Date()
        let attributes = SharingActivityAttributes(sessionID: sessionID)
        let state = SharingActivityAttributes.ContentState(
            statusLine: subState.statusLine,
            subState: subState.rawValue,
            startedAt: start
        )
        do {
            let created = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: nil),
                pushType: nil
            )
            lock.lock()
            activity = created
            startedAt = start
            lock.unlock()
        } catch {
            lock.lock()
            activity = nil
            startedAt = nil
            lock.unlock()
        }
    }

    func update(_ subState: SharingSubState) {
        lock.lock()
        let current = activity
        let start = startedAt
        lock.unlock()
        guard let current, let start else { return }
        let state = SharingActivityAttributes.ContentState(
            statusLine: subState.statusLine,
            subState: subState.rawValue,
            startedAt: start
        )
        Task {
            await current.update(.init(state: state, staleDate: nil))
        }
    }

    func end() {
        lock.lock()
        let current = activity
        let start = startedAt ?? Date()
        activity = nil
        startedAt = nil
        lock.unlock()
        guard let current else { return }
        let finalState = SharingActivityAttributes.ContentState(
            statusLine: "Stopped",
            subState: "stopped",
            startedAt: start
        )
        Task {
            await current.end(.init(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
    }
}
