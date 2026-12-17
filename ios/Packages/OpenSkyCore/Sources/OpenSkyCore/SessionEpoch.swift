// Ports the `epoch` cancellation counter of saadkamal/opensky app/main.js
// (commit 555e011, MIT): every model turn captures the counter when it starts
// and its result is dropped if the counter moved before it returned.
import Foundation

/// Thrown by `SessionEpoch.run` when the user took over while a turn was in flight.
public struct StaleEpochError: Error, Equatable, Sendable {
    public let started: UInt64
    public let current: UInt64
}

/// Monotonic anti-ghosting counter. Bump it on touch, scroll, barge-in or stop.
public actor SessionEpoch {
    public enum BumpReason: String, Sendable {
        case touch
        case scroll
        case bargeIn
        case stop
    }

    private var value: UInt64 = 0
    private var reason: BumpReason?

    public init() {}

    public var current: UInt64 { value }
    public var lastBumpReason: BumpReason? { reason }

    /// Invalidates every in-flight turn. Returns the new epoch.
    @discardableResult
    public func bump(_ reason: BumpReason) -> UInt64 {
        value += 1
        self.reason = reason
        return value
    }

    public func isCurrent(_ token: UInt64) -> Bool {
        token == value
    }

    /// Runs `operation` and returns its value, or nil if the epoch moved
    /// while it ran. The actor is free during the operation, so `bump` can
    /// interleave.
    public func runIfCurrent<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T? {
        let token = value
        let result = try await operation()
        return token == value ? result : nil
    }

    /// Like `runIfCurrent`, but throws `StaleEpochError` instead of returning nil.
    public func run<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        let token = value
        let result = try await operation()
        guard token == value else {
            throw StaleEpochError(started: token, current: value)
        }
        return result
    }
}
