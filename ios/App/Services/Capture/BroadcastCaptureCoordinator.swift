import Foundation
import ReplayKit

/// iOS 26 ReplayKit Broadcast Upload Extension path (CAP-02).
@MainActor
final class BroadcastCaptureCoordinator {
    private let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))

    init() {
        picker.preferredExtension = "ai.opensky.app.BroadcastUpload"
        picker.showsMicrophoneButton = false
    }

    /// Presents the system broadcast picker. On Simulator this typically fails.
    func promptAndStart() async throws {
        // The system picker requires a user gesture and a real extension host.
        // For automated Simulator runs we surface unavailability.
        #if targetEnvironment(simulator)
        throw CaptureError.unavailable
        #else
        // Embedding RPSystemBroadcastPickerView is handled by SessionView.
        // Starting without the picker UI is not supported on stock iOS.
        throw CaptureError.unavailable
        #endif
    }

    func stop() async {
        // Broadcast ends when the user stops from Control Center or the extension.
    }

    var systemPicker: RPSystemBroadcastPickerView { picker }
}
