import Foundation
import SwiftUI

/// One tasmi sitting: the ayah the reader chose, the words it contains, and
/// the marks that come back from listening. The view observes this; nothing
/// here touches the recitation player, so a session can run beside a paused
/// mushaf page without disturbing it.
@MainActor
final class TasmiSession: ObservableObject {
    enum Phase: Equatable {
        case idle          // text loaded, mic closed
        case preparing     // permission / asset checks
        case listening
        case finished      // the ayah is complete, or the reader stopped
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var words: [TasmiAyahWord] = []
    @Published private(set) var marks: [TasmiMark] = []
    @Published private(set) var cursor: Int = 0
    @Published private(set) var heard: String = ""
    @Published private(set) var surahNames: [(number: Int, name: String)] = []
    @Published private(set) var ayahCount: Int = 7
    @Published var surah: Int = 1
    @Published var ayah: Int = 1
    @Published var message: String?

    private let engine = TasmiSpeechEngine()
    private var matcher: TasmiMatcher?
    private var progress = TasmiProgress()

    // MARK: - Text

    func loadSurahList() async {
        guard surahNames.isEmpty else { return }
        do {
            surahNames = try await TasmiTextStore.shared.surahNames()
            ayahCount = try await TasmiTextStore.shared.ayahCount(surah: surah)
        } catch {
            message = error.localizedDescription
        }
    }

    func loadAyah() async {
        stopListening()
        do {
            let text = try await TasmiTextStore.shared.ayah(surah: surah, ayah: ayah)
            let m = TasmiMatcher(ayahText: text)
            matcher = m
            words = m.words
            progress = m.initialProgress()
            marks = progress.marks
            cursor = progress.cursor
            heard = ""
            message = nil
            phase = .idle
            ayahCount = try await TasmiTextStore.shared.ayahCount(surah: surah)
        } catch {
            matcher = nil
            words = []
            marks = []
            message = error.localizedDescription
        }
    }

    func select(surah newSurah: Int) async {
        surah = newSurah
        ayah = 1
        await loadAyah()
    }

    // MARK: - Listening

    func start() {
        guard matcher != nil, phase != .listening else { return }
        guard TasmiSpeechEngine.isOnDeviceArabicAvailable else {
            message = "التسميع محتاج حزمة العربية للتعرّف على الكلام على الجهاز. نزّلها من إعدادات الآيفون ← التعرّف على الكلام، وبعدها ابدأ تاني."
            return
        }
        phase = .preparing
        message = nil
        TasmiSpeechEngine.requestPermission { [weak self] granted, reason in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.phase = .idle
                    self.message = reason ?? "الميكروفون مش متاح. اسمح لسكينة بالميكروفون والتعرّف على الكلام."
                    return
                }
                self.engine.delegate = self
                self.engine.start()
                self.phase = .listening
            }
        }
    }

    func stopListening() {
        engine.stop()
        if phase == .listening || phase == .preparing { phase = .finished }
    }

    func startOver() {
        guard let matcher else { return }
        stopListening()
        progress = matcher.initialProgress()
        marks = progress.marks
        cursor = progress.cursor
        heard = ""
        phase = .idle
    }

    // MARK: - Results

    /// Words that need another pass: said wrong, or skipped.
    var review: [(index: Int, word: String, mark: TasmiMark)] {
        marks.enumerated().compactMap { index, mark in
            guard mark != .correct, index < words.count else { return nil }
            return (index, words[index].display, mark)
        }
    }

    var isComplete: Bool { !words.isEmpty && cursor >= words.count }

    var progressFraction: Double {
        guard !words.isEmpty else { return 0 }
        return min(1, Double(cursor) / Double(words.count))
    }
}

extension TasmiSession: TasmiEngineDelegate {
    nonisolated func tasmiEngine(_ engine: TasmiSpeechEngine, didHear tokens: [TasmiToken]) {
        Task { @MainActor in
            guard let matcher else { return }
            progress = matcher.consume(tokens: tokens, progress: progress)
            marks = progress.marks
            cursor = progress.cursor
            let said = tokens.map(\.text).joined(separator: " ")
            if !said.isEmpty {
                heard = heard.isEmpty ? said : heard + " " + said
                if heard.count > 240 { heard = String(heard.suffix(240)) }
            }
            if progress.isFinished {
                stopListening()
                phase = .finished
            }
        }
    }

    nonisolated func tasmiEngine(_ engine: TasmiSpeechEngine, didFail reason: String) {
        Task { @MainActor in
            self.phase = .idle
            self.message = reason
        }
    }

    nonisolated func tasmiEngineDidStop(_ engine: TasmiSpeechEngine) {
        Task { @MainActor in
            if self.phase == .listening { self.phase = .finished }
        }
    }
}
