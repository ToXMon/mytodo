import Foundation

/// At most one capture-and-send operation in flight (CAP-09).
public actor SingleFlightLock {
    private var inFlight = false

    public init() {}

    public var isInFlight: Bool { inFlight }

    /// Runs `operation` if nothing is in flight. Returns nil when skipped.
    @discardableResult
    public func runIfIdle<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async rethrows -> T? {
        guard !inFlight else { return nil }
        inFlight = true
        defer { inFlight = false }
        return try await operation()
    }
}
