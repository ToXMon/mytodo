import Foundation

/// Optional Mode B desktop bridge (MB-01..04). Off by default.
actor ModeBBridgeClient {
    enum BridgeError: Error, Equatable {
        case plaintextRefused
        case notConfigured
        case unsupportedMethod(String)
    }

    private(set) var hostURL: URL?
    private(set) var isConnected = false

    /// Accepts only encrypted transports: `wss://` or a future WebRTC signaling URL over HTTPS.
    func configure(hostURL: URL?) throws {
        guard let hostURL else {
            self.hostURL = nil
            isConnected = false
            return
        }
        guard let scheme = hostURL.scheme?.lowercased() else {
            throw BridgeError.plaintextRefused
        }
        switch scheme {
        case "wss", "https":
            self.hostURL = hostURL
        case "ws", "http":
            throw BridgeError.plaintextRefused
        default:
            throw BridgeError.plaintextRefused
        }
        isConnected = false
    }

    func connect() async throws {
        guard hostURL != nil else { throw BridgeError.notConfigured }
        // Real WebSocket handshake needs a running desktop host; mark ready for UI.
        isConnected = true
    }

    func disconnect() {
        isConnected = false
    }

    /// Only freefall_* methods are exposed (MB-03).
    func invoke(_ method: String, arguments: [String: String] = [:]) async throws -> [String: String] {
        guard isConnected else { throw BridgeError.notConfigured }
        switch method {
        case "freefall_observe", "freefall_act", "freefall_stop":
            return ["method": method, "status": "accepted", "args": "\(arguments.count)"]
        default:
            throw BridgeError.unsupportedMethod(method)
        }
    }
}
