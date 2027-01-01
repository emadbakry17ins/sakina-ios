import Foundation

/// The ayah text a tasmi session compares against.
///
/// Same source the page itself reads (`api.alquran.cloud`, `quran-uthmani`),
/// so a word the reader sees here is the word the mushaf shows. The whole
/// mushaf is kept on disk after the first successful load: a session then
/// works with no connection at all, which is the point of tasmi offline.
actor TasmiTextStore {
    static let shared = TasmiTextStore()

    private struct Surah {
        let number: Int
        let name: String
        let ayahs: [String]
    }

    private var surahs: [Surah]?
    private var loadTask: Task<[Surah], Error>?

    private static let source = URL(string: "https://api.alquran.cloud/v1/quran/quran-uthmani")!

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory,
                                           in: .userDomainMask)[0]
        return dir.appendingPathComponent("tasmi-mushaf-uthmani.json")
    }

    /// Surah names in mushaf order, once the text is available.
    func surahNames() async throws -> [(number: Int, name: String)] {
        try await loaded().map { (number: $0.number, name: $0.name) }
    }

    /// One ayah, exactly as the mushaf prints it (no normalizing here: the
    /// matcher does that on its own copy, the reader keeps the real text).
    func ayah(surah: Int, ayah: Int) async throws -> String {
        let all = try await loaded()
        guard let s = all.first(where: { $0.number == surah }),
              ayah >= 1, ayah <= s.ayahs.count else {
            throw TasmiTextError.noSuchAyah
        }
        return s.ayahs[ayah - 1]
    }

    func ayahCount(surah: Int) async throws -> Int {
        let all = try await loaded()
        return all.first(where: { $0.number == surah })?.ayahs.count ?? 0
    }

    // MARK: - Loading

    private func loaded() async throws -> [Surah] {
        if let surahs { return surahs }
        if let loadTask { return try await loadTask.value }
        let task = Task<[Surah], Error> { [weak self] in
            guard let self else { throw TasmiTextError.unavailable }
            return try await self.load()
        }
        loadTask = task
        do {
            let result = try await task.value
            surahs = result
            loadTask = nil
            return result
        } catch {
            loadTask = nil
            throw error
        }
    }

    private func load() async throws -> [Surah] {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let parsed = Self.parse(data), !parsed.isEmpty {
            return parsed
        }
        var request = URLRequest(url: Self.source)
        request.timeoutInterval = 25
        request.cachePolicy = .reloadRevalidatingCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let parsed = Self.parse(data), !parsed.isEmpty else {
            throw TasmiTextError.badResponse
        }
        // Best effort: a cache that cannot be written still leaves this
        // session working, it just needs the network again next time.
        try? data.write(to: Self.cacheURL, options: .atomic)
        return parsed
    }

    private static func parse(_ data: Data) -> [Surah]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["data"] as? [String: Any],
              let list = body["surahs"] as? [[String: Any]] else { return nil }
        var out: [Surah] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let number = item["number"] as? Int,
                  let name = item["name"] as? String,
                  let ayahs = item["ayahs"] as? [[String: Any]] else { continue }
            let texts = ayahs.compactMap { $0["text"] as? String }
            guard texts.count == ayahs.count, !texts.isEmpty else { continue }
            out.append(Surah(number: number, name: name, ayahs: texts))
        }
        return out
    }
}

enum TasmiTextError: LocalizedError {
    case unavailable
    case badResponse
    case noSuchAyah

    var errorDescription: String? {
        switch self {
        case .unavailable, .badResponse:
            return "تعذّر تحميل نص الآية. تحقّق من الاتصال وحاول مرة أخرى."
        case .noSuchAyah:
            return "لا توجد آية بهذا الرقم في السورة."
        }
    }
}
