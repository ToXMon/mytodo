import ActivityKit
import Foundation

public struct SharingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var statusLine: String
        public var subState: String
        public var startedAt: Date

        public init(statusLine: String, subState: String, startedAt: Date) {
            self.statusLine = statusLine
            self.subState = subState
            self.startedAt = startedAt
        }
    }

    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

public enum SharingSubState: String, Sendable, Codable, CaseIterable {
    case watching
    case listening
    case thinking
    case acting
    case needsYou
    case paused
    case offline
    case onDeviceOnly

    public var statusLine: String {
        switch self {
        case .watching: return "Sharing screen"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .acting: return "Acting in browser"
        case .needsYou: return "Waiting for your confirmation"
        case .paused: return "Paused. Nothing is being sent."
        case .offline: return "Offline. On-device commands only."
        case .onDeviceOnly: return "On-device only"
        }
    }
}
