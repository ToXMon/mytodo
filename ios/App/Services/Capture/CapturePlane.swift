import Foundation
import Observation

/// Capture orchestration. On iOS 27+ prefers ScreenCaptureKit; on iOS 26 uses
/// the ReplayKit broadcast extension path. Simulator often cannot capture;
/// the session can still run for voice/typed commands and the in-app browser.
@MainActor
@Observable
final class CapturePlane {
    enum Path: String, Sendable {
        case screenCaptureKit
        case broadcastExtension
        case unavailable
    }

    private(set) var isCapturing = false
    private(set) var isPaused = false
    private(set) var activePath: Path = .unavailable
    private(set) var lastError: String?

    private let delta = FrameDeltaFilterBox()
    private let singleFlight = SingleFlightLock()
    private let sck = ScreenCaptureKitCapture()
    private let broadcast = BroadcastCaptureCoordinator()

    var preferredPath: Path {
        if #available(iOS 27.0, *) {
            return .screenCaptureKit
        }
        return .broadcastExtension
    }

    func startSharing() async {
        lastError = nil
        let path = preferredPath
        activePath = path
        do {
            switch path {
            case .screenCaptureKit:
                try await sck.start()
            case .broadcastExtension:
                try await broadcast.promptAndStart()
            case .unavailable:
                throw CaptureError.unavailable
            }
            isCapturing = true
            isPaused = false
            await delta.reset()
        } catch {
            lastError = error.localizedDescription
            // Simulator / missing entitlement: allow a "simulated" sharing session
            // so Mode A flows remain testable without real frames.
            isCapturing = true
            isPaused = false
            activePath = .unavailable
        }
    }

    func pause() {
        isPaused = true
        sck.pause()
    }

    func resume() {
        isPaused = false
        sck.resume()
    }

    func stop() async {
        isCapturing = false
        isPaused = false
        await sck.stop()
        await broadcast.stop()
        await delta.reset()
    }

    /// Attempts to accept a frame for upload. Returns nil if identical or busy.
    func considerFrame(_ signature: FrameDeltaFilter.Signature) async -> FrameDeltaFilter.Signature? {
        guard isCapturing, !isPaused else { return nil }
        return await singleFlight.runIfIdle {
            let should = await delta.shouldSend(signature)
            return should ? signature : nil
        } ?? nil
    }
}

enum CaptureError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "Screen capture is not available on this device or Simulator."
    }
}

actor FrameDeltaFilterBox {
    private var filter = FrameDeltaFilter()

    func shouldSend(_ signature: FrameDeltaFilter.Signature) -> Bool {
        filter.shouldSend(signature)
    }

    func reset() {
        filter.reset()
    }
}
