import Foundation
import AVFoundation
import Speech

/// What the reciting screen needs from a speech engine: a stream of recognized
/// words with times, and a way to stop cleanly.
protocol TasmiEngineDelegate: AnyObject {
    func tasmiEngine(_ engine: TasmiSpeechEngine, didHear tokens: [TasmiToken])
    func tasmiEngine(_ engine: TasmiSpeechEngine, didFail reason: String)
    func tasmiEngineDidStop(_ engine: TasmiSpeechEngine)
}

/// On-device speech capture for tasmi.
///
/// Design notes that matter for a reader's experience:
/// - Nothing leaves the phone: `requiresOnDeviceRecognition` is on and the request
///   refuses to run without the Arabic on-device asset.
/// - The mic is only open while a session is running, and the audio session is
///   handed back to the recitation player the moment we stop, so playback is not
///   interrupted or ducked.
/// - Recognition is restarted in short windows. Apple ends a request on its own
///   after roughly a minute of speech; restarting keeps the word stream flowing and
///   lets the matcher keep its own monotonic pointer.
final class TasmiSpeechEngine {

    weak var delegate: TasmiEngineDelegate?

    /// Locale of the recitation text. Arabic is the only language the app recites.
    private let locale = Locale(identifier: "ar-SA")
    /// A window shorter than this is not worth restarting for.
    private let minimumWindow: TimeInterval = 2.0

    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?
    private var startedAt: Date?
    private var lastReportedCount = 0
    private var isRunning = false
    private var previousSession: AVAudioSession.Category?
    private var previousMode: AVAudioSession.Mode?

    // MARK: - Permissions

    /// Asks for microphone and speech permission. Both are required; the caller shows
    /// the app's own explanation before this is called.
    static func requestPermission(completion: @escaping (Bool, String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                DispatchQueue.main.async { completion(false, "التسميع محتاج إذن التعرّف على الكلام من الإعدادات.") }
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    completion(granted, granted ? nil : "التسميع محتاج إذن الميكروفون من الإعدادات.")
                }
            }
        }
    }

    /// True when the Arabic on-device model is installed. Without it the feature must
    /// say so instead of silently sending audio to a server.
    static var isOnDeviceArabicAvailable: Bool {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "ar-SA")) else { return false }
        return r.supportsOnDeviceRecognition
    }

    // MARK: - Session

    func start() {
        guard !isRunning else { return }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            delegate?.tasmiEngine(self, didFail: "التعرّف على الكلام العربي مش متاح على الجهاز ده.")
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            delegate?.tasmiEngine(self, didFail: "نزّل حزمة العربية للتعرّف على الكلام من إعدادات الآيفون الأول.")
            return
        }
        self.recognizer = recognizer
        do {
            try activateSession()
            try beginWindow()
            isRunning = true
            startedAt = Date()
            scheduleWindowRestart()
        } catch {
            stop()
            delegate?.tasmiEngine(self, didFail: "مش قادر أفتح الميكروفون: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard isRunning || task != nil else { return }
        isRunning = false
        restartTimer?.invalidate(); restartTimer = nil
        endWindow()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        restoreSession()
        delegate?.tasmiEngineDidStop(self)
    }

    // MARK: - Internals

    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        previousSession = session.category
        previousMode = session.mode
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .allowBluetooth])
        try session.setActive(true, options: [])
    }

    private func restoreSession() {
        let session = AVAudioSession.sharedInstance()
        if let mode = previousMode { try? session.setMode(mode) }
        if let category = previousSession { try? session.setCategory(category, options: []) }
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        previousSession = nil
        previousMode = nil
    }

    private func beginWindow() throws {
        endWindow()
        let input = audioEngine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw NSError(domain: "Tasmi", code: 1, userInfo: [NSLocalizedDescriptionKey: "مدخل الصوت مش جاهز"]) }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        self.request = request
        lastReportedCount = 0

        if !audioEngine.isRunning {
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
                request.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()
        }

        task = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let tokens = self.tokens(from: result.bestTranscription, since: self.lastReportedCount)
                if !tokens.isEmpty {
                    self.lastReportedCount = result.bestTranscription.segments.count
                    self.delegate?.tasmiEngine(self, didHear: tokens)
                }
            }
            if error != nil, self.isRunning {
                // A window ending is normal; restart it and keep going.
                self.scheduleImmediateRestart()
            }
        }
    }

    private func endWindow() {
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }

    private func scheduleWindowRestart() {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in
            guard let self, self.isRunning else { return }
            self.restartWindow()
        }
    }

    private func scheduleImmediateRestart() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.isRunning else { return }
            self.restartWindow()
        }
    }

    private func restartWindow() {
        guard let startedAt else { return }
        // Never restart a window that has only just opened; that would loop on a bad mic.
        if Date().timeIntervalSince(startedAt) < minimumWindow { return }
        self.startedAt = Date()
        do {
            try beginWindow()
        } catch {
            delegate?.tasmiEngine(self, didFail: "انقطع الميكروفون. اقفل التسميع وابدأه تاني.")
            stop()
        }
    }

    /// Converts Apple's segments into the engine-agnostic tokens the matcher eats.
    private func tokens(from transcription: SFTranscription, since index: Int) -> [TasmiToken] {
        let segments = transcription.segments
        guard segments.count > index else { return [] }
        return segments[index...].map {
            TasmiToken(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
        }
    }
}
