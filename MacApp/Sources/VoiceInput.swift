import Foundation
import AVFoundation
import Speech

/// Real microphone voice input: AVAudioEngine captures PCM in memory only; SFSpeechRecognizer
/// defaults to on-device en-US. A speaking pause (isFinal or silence) finalizes the segment and
/// stops capture; clicking the mic again starts a new segment appended after the previous one.
/// The current segment may be revised by the system in real time (partial -> revision -> final),
/// but only replaces its own temporary tail, never overwriting typed text or earlier segments.
@MainActor
final class VoiceInput: ObservableObject {
    @Published var isRecording = false
    @Published var statusText = ""
    @Published var transcribed = ""
    @Published var voiceUpdateToken = 0

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var hasTap = false
    /// Temporary partial recognition for the current segment (revivable; cleared on finalize/stop);
    /// internal so selftest can inject a recognition state.
    var sessionPartial = ""
    /// Committed text for the current segment
    private var sessionCommitted = ""
    private var currentRequestID = 0
    private var consecutiveErrors = 0
    /// Stop reason: only a speaking pause appends a trailing comma; manual/submit/hide do not.
    enum StopReason {
        case pause
        case manual
        case submit
        case hide
    }

    /// Partial recognition callback: carries the full candidate of the current request.
    var onPartialHandler: ((String) -> Void)?
    /// Segment finalization callback: carries the final text and the stop reason.
    var onFinalHandler: ((String, StopReason) -> Void)?
    private let requestLock = NSLock()
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?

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

    /// User preference: prefer on-device recognition. Automatically falls back to Apple cloud
    /// recognition when the en-US on-device assets are not installed on this Mac.
    var onDeviceOnly: Bool = true
    /// Effective mode used by the current recognition request.
    @Published var usingOnDeviceRecognition = true

    /// Pure decision helper: on-device only when preferred AND supported by the installed locale assets.
    nonisolated static func shouldUseOnDeviceRecognition(preferOnDevice: Bool, supportsOnDevice: Bool) -> Bool {
        preferOnDevice && supportsOnDevice
    }

    func requestPermission() async -> Bool {
        let mic = await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .audio) { granted in cont.resume(returning: granted) }
        }
        let speech = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { st in cont.resume(returning: st == .authorized) }
        }
        return mic && speech
    }

    /// Pure logic: segment finalization for selftest, without needing a microphone.
    @discardableResult
    func commitFinalSegment(_ finalText: String, partial: String = "") -> String {
        let trim = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trim.isEmpty { sessionCommitted = trim }
        sessionPartial = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        transcribed = sessionCommitted + sessionPartial
        voiceUpdateToken += 1
        return transcribed
    }

    func start(
        baseText: String = "",
        onPartial: @escaping (String) -> Void,
        onFinal: @escaping (String, StopReason) -> Void
    ) throws {
        stop(reason: .manual)
        guard let recognizer, recognizer.isAvailable else { throw VoiceError.unavailable }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceError.permissionDenied("Microphone")
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw VoiceError.permissionDenied("Speech Recognition")
        }
        self.onPartialHandler = onPartial
        self.onFinalHandler = onFinal
        self.sessionCommitted = ""
        self.sessionPartial = ""
        self.transcribed = ""
        self.statusText = ""
        self.consecutiveErrors = 0

        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.requestLock.lock()
            let req = self.activeRequest
            self.requestLock.unlock()
            req?.append(buffer) // PCM stays in memory only, never written to disk
        }
        hasTap = true
        do {
            engine.prepare()
            try engine.start()
        } catch {
            node.removeTap(onBus: 0)
            hasTap = false
            onPartialHandler = nil
            onFinalHandler = nil
            throw VoiceError.engineStart(error.localizedDescription)
        }
        isRecording = true
        let useOnDevice = Self.shouldUseOnDeviceRecognition(
            preferOnDevice: onDeviceOnly, supportsOnDevice: recognizer.supportsOnDeviceRecognition)
        usingOnDeviceRecognition = useOnDevice
        statusText = useOnDevice
            ? "Dictating (pause finalizes the segment, on-device, never saved) · click the mic to stop manually"
            : "Dictating (pause finalizes the segment, Apple cloud recognition; audio stays in memory) · click the mic to stop manually"
        startRecognitionTask()
    }

    private func startRecognitionTask() {
        guard let recognizer, isRecording else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = Self.shouldUseOnDeviceRecognition(
            preferOnDevice: onDeviceOnly, supportsOnDevice: recognizer.supportsOnDeviceRecognition)
        requestLock.lock()
        activeRequest = req
        requestLock.unlock()
        self.request = req
        let rid = currentRequestID + 1
        currentRequestID = rid
        sessionPartial = ""
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor in
                guard self.isRecording, self.currentRequestID == rid else { return }
                if let result = result {
                    let text = result.bestTranscription.formattedString
                    self.sessionPartial = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.transcribed = self.sessionCommitted + self.sessionPartial
                    self.voiceUpdateToken += 1
                    if result.isFinal {
                        // Pause finalizes with the system's revised text (.pause adds the trailing comma).
                        self.consecutiveErrors = 0
                        self.stop(reason: .pause)
                        return
                    }
                    // Allow the system to revise the current segment (replaces its temporary tail only).
                    self.onPartialHandler?(text)
                }
                if error != nil {
                    let tail = self.sessionPartial
                    if !tail.isEmpty {
                        // Silence ended the request: treat as a speaking pause.
                        self.stop(reason: .pause)
                    } else {
                        self.consecutiveErrors += 1
                        if self.consecutiveErrors >= 2 {
                            self.statusText = "No speech recognized. Try again or type your prompt."
                            self.stop(reason: .manual)
                        } else {
                            self.restartRecognitionStream()
                        }
                    }
                } else {
                    self.consecutiveErrors = 0
                }
            }
        }
    }

    /// Retry only for empty errors before the user starts speaking.
    private func restartRecognitionStream() {
        guard isRecording else { return }
        currentRequestID += 1
        task?.cancel()
        task = nil
        requestLock.lock()
        activeRequest = nil
        requestLock.unlock()
        request?.endAudio()
        request = nil
        startRecognitionTask()
    }

    func stop(reason: StopReason = .manual) {
        guard isRecording || hasTap || task != nil else { return }
        isRecording = false
        currentRequestID += 1
        let tail = sessionPartial
        sessionPartial = ""
        if !tail.isEmpty { onFinalHandler?(tail, reason) }
        if engine.isRunning { engine.stop() }
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        task?.cancel()
        task = nil
        requestLock.lock()
        activeRequest = nil
        requestLock.unlock()
        request?.endAudio()
        request = nil
        let finalText = sessionCommitted.isEmpty ? tail : sessionCommitted
        if !finalText.isEmpty {
            statusText = "Segment added. Click the mic again to append another, or keep typing."
        }
        onPartialHandler = nil
        onFinalHandler = nil
        transcribed = finalText
        sessionCommitted = ""
    }
}
