import Foundation

/// One recognized word coming back from the speech engine, with the moment it was heard.
struct TasmiToken: Equatable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

/// A word of the ayah being recited, already split and normalized once.
struct TasmiAyahWord: Equatable {
    let display: String      // what the reader sees, untouched
    let normalized: String   // what we compare against
}

enum TasmiMark: Equatable {
    case correct
    case wrong          // a different word was said in its place
    case skipped        // the reader moved on without saying it
}

/// Where the reader is, and which words need a mark.
struct TasmiProgress: Equatable {
    var cursor: Int = 0                 // next ayah word we expect
    var marks: [TasmiMark] = []
    var lastHeardAt: TimeInterval = 0

    var isFinished: Bool { cursor >= marks.count }
}

/// Alignment of recognized speech to one ayah.
///
/// The rule that keeps the marker calm: a word is only called skipped once the
/// words that follow confirm it. A single odd token never paints the ayah red.
struct TasmiMatcher {

    let words: [TasmiAyahWord]
    /// How many words ahead a match may sit before we trust a skip.
    let lookahead: Int

    init(ayahText: String, lookahead: Int = 3) {
        self.words = TasmiMatcher.split(ayahText).map {
            TasmiAyahWord(display: $0, normalized: TasmiMatcher.normalize($0))
        }
        self.lookahead = lookahead
    }

    func initialProgress() -> TasmiProgress {
        TasmiProgress(cursor: 0, marks: Array(repeating: .correct, count: words.count), lastHeardAt: 0)
    }

    /// Feed a growing transcript. Returns the new progress; the caller keeps it.
    func consume(tokens: [TasmiToken], progress: TasmiProgress) -> TasmiProgress {
        var p = progress
        guard !words.isEmpty else { return p }
        for token in tokens {
            guard !p.isFinished else { break }
            let heard = TasmiMatcher.normalize(token.text)
            guard !heard.isEmpty else { continue }
            p.lastHeardAt = token.end

            if heard == words[p.cursor].normalized {
                p.marks[p.cursor] = .correct
                p.cursor += 1
                continue
            }
            if let jump = skipDistance(from: p.cursor, heard: heard) {
                for i in p.cursor..<(p.cursor + jump) { p.marks[i] = .skipped }
                p.cursor += jump
                p.marks[p.cursor] = .correct
                p.cursor += 1
                continue
            }
            p.marks[p.cursor] = .wrong
            p.cursor += 1
        }
        return p
    }

    /// How many words ahead `heard` matches, when the words in between were skipped.
    /// A jump is only trusted when it is short enough for a reader to swallow in one breath.
    private func skipDistance(from index: Int, heard: String) -> Int? {
        let limit = min(words.count - 1, index + lookahead + 1)
        guard index + 1 <= limit else { return nil }
        for candidate in (index + 1)...limit where words[candidate].normalized == heard {
            if candidate - index <= lookahead + 1 { return candidate - index }
        }
        return nil
    }

    // MARK: - Text handling

    /// Splits Arabic text into words, keeping the display form intact.
    static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\u{00A0}" })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    /// Strips everything that makes two spellings of the same word look different:
    /// harakat, tatweel, Quranic marks, and the alef/hamza/ta-marbuta variants.
    static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0610...0x061A, 0x064B...0x065F, 0x0670, 0x06D6...0x06ED, 0x0640:
                continue                                    // harakat, tatweel, Quranic marks
            case 0x0622, 0x0623, 0x0625, 0x0627, 0x0671:
                out.append("\u{0627}")                      // آ أ إ ا ٱ -> ا
            case 0x0649, 0x064A:
                out.append("\u{064A}")                      // ى -> ي
            case 0x0629:
                out.append("\u{0647}")                      // ة -> ه
            case 0x0624:
                out.append("\u{0648}")                      // ؤ -> و
            case 0x0626:
                out.append("\u{064A}")                      // ئ -> ي
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }
}

/// A tiny self-check the app can run in DEBUG to catch a broken normalizer
/// before it reaches a reader's ears.
enum TasmiSelfCheck {
    static func run() -> [String] {
        var failures: [String] = []
        func expect(_ condition: Bool, _ label: String) { if !condition { failures.append(label) } }

        expect(TasmiMatcher.normalize("ٱلْحَمْدُ") == TasmiMatcher.normalize("الحمد"), "harakat and alef wasla")
        expect(TasmiMatcher.normalize("رَحْمَةٌ") == TasmiMatcher.normalize("رحمه"), "ta marbuta")
        expect(TasmiMatcher.normalize("مُوسَى") == TasmiMatcher.normalize("موسي"), "alef maqsura")

        let m = TasmiMatcher(ayahText: "بسم الله الرحمن الرحيم")
        expect(m.words.count == 4, "word count")
        var p = m.initialProgress()
        p = m.consume(tokens: [TasmiToken(text: "بسم", start: 0, end: 0.5)], progress: p)
        expect(p.cursor == 1, "first word")
        p = m.consume(tokens: [TasmiToken(text: "الرحمن", start: 1, end: 1.5)], progress: p)
        expect(p.cursor == 3 && p.marks[1] == .skipped, "skip detection")
        p = m.consume(tokens: [TasmiToken(text: "الرحيم", start: 2, end: 2.4)], progress: p)
        expect(p.isFinished, "finish")
        return failures
    }
}
