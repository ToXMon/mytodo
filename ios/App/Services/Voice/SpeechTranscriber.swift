import AVFoundation
import Foundation
import Speech

/// On-device transcription. Uses SFSpeechRecognizer with on-device recognition
/// when available. SpeechAnalyzer (iOS 26+) is preferred when the SDK exposes it.
@MainActor
final class SpeechTranscriber {
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    func start(onUpdate: @escaping @MainActor (String, Bool) -> Void) {
        stop()
        guard let recognizer, recognizer.isAvailable else { return }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request

        let engine = AVAudioEngine()
        self.audioEngine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                Task { @MainActor in
                    onUpdate(result.bestTranscription.formattedString, result.isFinal)
                }
            }
            if error != nil {
                Task { @MainActor in
                    self.stop()
                }
            }
        }

        engine.prepare()
        try? engine.start()
    }

    func stop() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        request?.endAudio()
        task?.cancel()
        audioEngine = nil
        request = nil
        task = nil
    }
}
