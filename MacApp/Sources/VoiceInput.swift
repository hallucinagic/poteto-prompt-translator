import Foundation
import AVFoundation
import Speech

/// Real microphone voice input: AVAudioEngine captures PCM in memory only; SFSpeechRecognizer
/// defaults to on-device en-US. Silent failures and simulated transcription are forbidden.
/// The callback emits cumulative text for the current session; the caller appends it to existing
/// input without overwriting or clearing anything.
@MainActor
final class VoiceInput: ObservableObject {
    @Published var isRecording = false
    @Published var statusText = ""
    @Published var transcribed = ""

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var hasTap = false
    private var sessionBase = ""

    enum VoiceError: LocalizedError {
        case permissionDenied(String)
        case unavailable
        case engineStart(String)
        var errorDescription: String? {
            switch self {
            case .permissionDenied(let s): return "Speech permission is disabled: \(s). Enable it in System Settings, or type your prompt instead."
            case .unavailable: return "On-device English speech recognition is unavailable on this Mac. Type your prompt or enable system Dictation instead."
            case .engineStart(let s): return "Could not start the microphone: \(s). Check microphone permission and try again."
            }
        }
    }

    var onDeviceOnly: Bool = true

    func requestPermission() async -> Bool {
        let mic = await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .audio) { granted in cont.resume(returning: granted) }
        }
        let speech = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { st in cont.resume(returning: st == .authorized) }
        }
        return mic && speech
    }

    func start(baseText: String = "", onText: @escaping (String) -> Void) throws {
        stop()
        guard let recognizer = recognizer, recognizer.isAvailable else { throw VoiceError.unavailable }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceError.permissionDenied("Microphone")
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw VoiceError.permissionDenied("Speech Recognition")
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = onDeviceOnly
        self.request = req
        self.sessionBase = baseText
        self.transcribed = ""
        self.statusText = ""

        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer) // PCM stays in memory, never written to disk
        }
        hasTap = true
        do {
            engine.prepare()
            try engine.start()
        } catch {
            node.removeTap(onBus: 0)
            hasTap = false
            throw VoiceError.engineStart(error.localizedDescription)
        }
        isRecording = true
        statusText = onDeviceOnly
            ? "Listening (on-device, audio is never saved) · click the mic again to stop"
            : "Listening (Apple cloud recognition) · click the mic again to stop"
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                Task { @MainActor in
                    // Ignore late callbacks arriving after stop (including empty results from endAudio).
                    guard self.isRecording else { return }
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.transcribed = text
                        onText(text)
                    }
                    if result.isFinal { self.stop() }
                }
            }
            if error != nil {
                Task { @MainActor in
                    guard self.isRecording else { return }
                    self.statusText = self.transcribed.isEmpty
                        ? "No speech recognized; try again or type your prompt"
                        : "Recognition finished; the text above has been kept"
                    self.stop()
                }
            }
        }
    }

    func stop() {
        // Clear the recording flag first so late callbacks cannot overwrite existing input.
        isRecording = false
        if engine.isRunning { engine.stop() }
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if !transcribed.isEmpty {
            statusText = "Voice transcript kept; keep typing or dictate again to append"
        }
    }
}
