import SwiftUI

/// The tasmi screen: one ayah on the page, a mic, and a mark under every
/// word as the reader recites. It never shows a guessed result — a word is
/// only marked when the matcher is sure, and the review list at the end is
/// what the reader takes to their next sitting.
struct TasmiView: View {
    @StateObject private var session = TasmiSession()
    @Environment(\.dismiss) private var dismiss

    private let gold = Color(red: 0.79, green: 0.64, blue: 0.36)
    private let green = Color(red: 0.04, green: 0.42, blue: 0.31)
    private let ivory = Color(red: 0.97, green: 0.95, blue: 0.91)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .trailing, spacing: 18) {
                    picker
                    ayahCard
                    controls
                    if let message = session.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    if !session.heard.isEmpty {
                        heardLine
                    }
                    if session.phase == .finished || session.isComplete {
                        review
                    }
                }
                .padding(20)
            }
            .background(ivory.ignoresSafeArea())
            .navigationTitle("التسميع")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("إغلاق") { session.stopListening(); dismiss() }
                }
            }
            .task {
                await session.loadSurahList()
                await session.loadAyah()
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - Picker

    private var picker: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(session.surahNames, id: \.number) { item in
                    Button("\(item.number). \(item.name)") {
                        Task { await session.select(surah: item.number) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(currentSurahName)
                        .font(.headline)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(green.opacity(0.12), in: Capsule())
            }
            .disabled(session.surahNames.isEmpty)

            Stepper(value: Binding(
                get: { session.ayah },
                set: { newValue in
                    session.ayah = min(max(1, newValue), max(1, session.ayahCount))
                    Task { await session.loadAyah() }
                }
            ), in: 1...max(1, session.ayahCount)) {
                Text("آية \(session.ayah) من \(max(1, session.ayahCount))")
                    .font(.subheadline)
            }
            Spacer(minLength: 0)
        }
    }

    private var currentSurahName: String {
        session.surahNames.first { $0.number == session.surah }?.name ?? "اختر سورة"
    }

    // MARK: - Ayah

    private var ayahCard: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Text(attributedAyah)
                .font(.system(size: 27, weight: .regular))
                .lineSpacing(12)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
            ProgressView(value: session.progressFraction)
                .tint(green)
        }
        .padding(18)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(gold.opacity(0.35)))
    }

    /// Colored word by word: the word under the mic, then what was right,
    /// what was wrong, and what was left out.
    private var attributedAyah: AttributedString {
        var out = AttributedString()
        for (index, word) in session.words.enumerated() {
            var piece = AttributedString(word.display + " ")
            switch session.marks[safe: index] ?? .correct {
            case .correct:
                piece.foregroundColor = index < session.cursor ? green : .primary
            case .wrong:
                piece.foregroundColor = Color(red: 0.72, green: 0.16, blue: 0.16)
            case .skipped:
                piece.foregroundColor = Color(red: 0.55, green: 0.45, blue: 0.25)
                piece.underlineStyle = .single
            }
            if index == session.cursor, session.phase == .listening {
                piece.backgroundColor = gold.opacity(0.28)
            }
            out += piece
        }
        if session.words.isEmpty {
            return AttributedString("جارٍ تحميل نص الآية…")
        }
        return out
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                if session.phase == .listening || session.phase == .preparing {
                    session.stopListening()
                } else {
                    session.start()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: micSymbol)
                    Text(micTitle)
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(session.phase == .listening ? Color(red: 0.72, green: 0.16, blue: 0.16) : green,
                            in: Capsule())
                .foregroundStyle(.white)
            }
            .disabled(session.words.isEmpty || session.phase == .preparing)

            Button {
                session.startOver()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.headline)
                    .padding(14)
                    .background(green.opacity(0.12), in: Circle())
            }
            .disabled(session.words.isEmpty)
            .accessibilityLabel("ابدأ من جديد")
        }
    }

    private var micSymbol: String {
        session.phase == .listening ? "stop.fill" : "mic.fill"
    }

    private var micTitle: String {
        switch session.phase {
        case .listening: return "إيقاف"
        case .preparing: return "بنجهّز المايك…"
        case .finished: return "سمّع تاني"
        case .idle: return "ابدأ التسميع"
        }
    }

    private var heardLine: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text("اللي اتسمع")
                .font(.caption).foregroundStyle(.secondary)
            Text(session.heard)
                .font(.footnote)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // MARK: - Review

    private var review: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Text(session.review.isEmpty ? "تمام، الآية اتقالت كاملة." : "محتاجة مراجعة")
                .font(.headline)
                .foregroundStyle(session.review.isEmpty ? green : .primary)
            if !session.review.isEmpty {
                ForEach(session.review, id: \.index) { item in
                    HStack(spacing: 8) {
                        Text(item.mark == .skipped ? "اتخطّت" : "غلط")
                            .font(.caption2)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background((item.mark == .skipped ? gold : Color(red: 0.72, green: 0.16, blue: 0.16)).opacity(0.18),
                                        in: Capsule())
                        Text(item.word).font(.body)
                        Spacer(minLength: 0)
                    }
                }
                Text("الآيات اللي محتاجة إعادة بتتسجل في المراجعة، مش هنا.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
