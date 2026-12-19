import AVFoundation
import Foundation
import Observation
import OpenSkyCore
import Speech

/// On-device voice plane (VOX-01..04). Prefers SpeechAnalyzer when available;
/// falls back to SFSpeechRecognizer. Audio never leaves the device.
@MainActor
@Observable
final class VoicePlane {
    private(set) var isListening = false
    private(set) var lastTranscript: String = ""
    private(set) var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    private(set) var microphoneGranted = false
    private(set) var whisperKitOptIn = false
    var isMutedForDestructiveSheet = false

    private let speech = SpeechTranscriber()
    private var silenceTask: Task<Void, Never>?
    private var onUtterance: ((String) -> Void)?

    var silenceMilliseconds: Int { SpeechEndpointing.silenceMilliseconds }

    func requestPermissions() async -> (mic: Bool, speech: Bool) {
        let mic = await requestMicrophone()
        microphoneGranted = mic
        let speechStatus = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        authorizationStatus = speechStatus
        return (mic, speechStatus == .authorized)
    }

    private func requestMicrophone() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    func startListening(onUtterance: @escaping (String) -> Void) {
        self.onUtterance = onUtterance
        guard !isMutedForDestructiveSheet else { return }
        isListening = true
        speech.start { [weak self] partial, isFinal in
            Task { @MainActor in
                guard let self, !self.isMutedForDestructiveSheet else { return }
                self.lastTranscript = partial
                self.scheduleEndpoint(partial: partial, isFinal: isFinal)
            }
        }
    }

    func stopListening() {
        isListening = false
        silenceTask?.cancel()
        silenceTask = nil
        speech.stop()
    }

    /// WhisperKit is never bundled; only downloaded after explicit opt-in (VOX-02).
    func setWhisperKitOptIn(_ enabled: Bool) {
        whisperKitOptIn = enabled
        // Download is intentionally not started here; Stage 4 keeps it lazy.
    }

    private func scheduleEndpoint(partial: String, isFinal: Bool) {
        silenceTask?.cancel()
        if isFinal {
            emitIfNeeded(partial)
            return
        }
        let ms = silenceMilliseconds
        silenceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            guard !Task.isCancelled else { return }
            self.emitIfNeeded(partial)
        }
    }

    private func emitIfNeeded(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastTranscript = ""
        onUtterance?(trimmed)
    }
}
