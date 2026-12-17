import Foundation

public struct LRCLIBRecord: Codable, Equatable, Sendable {
    public let id: Int
    public let trackName: String?
    public let artistName: String?
    public let duration: Double?
    public let syncedLyrics: String?
    public let plainLyrics: String?

    public init(
        id: Int,
        trackName: String?,
        artistName: String?,
        duration: Double?,
        syncedLyrics: String?,
        plainLyrics: String?
    ) {
        self.id = id
        self.trackName = trackName
        self.artistName = artistName
        self.duration = duration
        self.syncedLyrics = syncedLyrics
        self.plainLyrics = plainLyrics
    }

    public var hasNonEmptySyncedLyrics: Bool {
        guard let syncedLyrics else { return false }
        return !syncedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public actor LRCLIBClient {
    public static let defaultMaxMemoryCacheEntries = 64

    private let session: URLSession
    private let maxMemoryCacheEntries: Int
    private var memoryCache: [String: LyricsResult] = [:]
    private var memoryCacheOrder: [String] = []
    private let cacheDirectory: URL?

    public var memoryCacheCount: Int { memoryCache.count }

    public init(session: URLSession = .shared, maxMemoryCacheEntries: Int = LRCLIBClient.defaultMaxMemoryCacheEntries) {
        self.session = session
        self.maxMemoryCacheEntries = max(1, maxMemoryCacheEntries)
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let dir = caches.appendingPathComponent("com.lumilite.app/lyrics", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.cacheDirectory = dir
        } else {
            self.cacheDirectory = nil
        }
    }

    public func fetchLyrics(title: String, artist: String, duration: TimeInterval) async -> LyricsResult? {
        let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }

        let key = Self.cacheKey(artist: rawArtist, title: rawTitle)
        if let cached = memoryCache[key] {
            touchMemoryCacheKey(key)
            return cached
        }
        if let diskCached = loadFromDisk(key: key) {
            storeInMemoryCache(diskCached, forKey: key)
            return diskCached
        }

        let cleanTitle = TrackNormalizer.normalizeTitle(rawTitle)
        let cleanArtist = TrackNormalizer.normalizeArtist(rawArtist)
        var fallbackPlain: LRCLIBRecord?

        // 1. Direct GET with raw track/artist/duration
        if let direct = await requestGet(trackName: rawTitle, artistName: rawArtist, duration: duration) {
            if direct.hasNonEmptySyncedLyrics {
                return storeAndReturn(record: direct, fallbackTitle: rawTitle, fallbackArtist: rawArtist, key: key)
            }
            fallbackPlain = fallbackPlain ?? direct
        }

        // 2. Direct GET with normalized title/artist if different
        if cleanTitle != rawTitle || cleanArtist != rawArtist {
            if let normalized = await requestGet(trackName: cleanTitle, artistName: cleanArtist, duration: duration) {
                if normalized.hasNonEmptySyncedLyrics {
                    return storeAndReturn(record: normalized, fallbackTitle: rawTitle, fallbackArtist: rawArtist, key: key)
                }
                fallbackPlain = fallbackPlain ?? normalized
            }
        }

        // 3. Parallel fallback search queries
        async let byFields = requestSearch(trackName: cleanTitle, artistName: rawArtist)
        async let byQuery = requestSearch(query: "\(rawArtist) \(cleanTitle)".trimmingCharacters(in: .whitespaces))
        let combined = await (byFields + byQuery)

        if let best = Self.selectBestSearchCandidate(combined, targetDuration: duration, tolerance: 8.0) {
            return storeAndReturn(record: best, fallbackTitle: rawTitle, fallbackArtist: rawArtist, key: key)
        }

        if let plainRecord = fallbackPlain ?? combined.first(where: { !($0.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }) {
            return storeAndReturn(record: plainRecord, fallbackTitle: rawTitle, fallbackArtist: rawArtist, key: key)
        }

        return nil
    }

    public static func selectBestSearchCandidate(
        _ candidates: [LRCLIBRecord],
        targetDuration: TimeInterval,
        tolerance: TimeInterval = 8.0
    ) -> LRCLIBRecord? {
        var seenIDs = Set<Int>()
        let unique = candidates.filter { seenIDs.insert($0.id).inserted }
        let synced = unique.filter { $0.hasNonEmptySyncedLyrics }
        guard !synced.isEmpty else { return nil }

        guard targetDuration > 0 else {
            return synced.first
        }

        let withinTolerance = synced.compactMap { record -> (LRCLIBRecord, Double)? in
            guard let dur = record.duration else { return nil }
            let diff = abs(dur - targetDuration)
            guard diff <= tolerance else { return nil }
            return (record, diff)
        }

        return withinTolerance.min(by: { $0.1 < $1.1 })?.0
    }

    private func requestGet(trackName: String, artistName: String, duration: TimeInterval) async -> LRCLIBRecord? {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "track_name", value: trackName),
            URLQueryItem(name: "artist_name", value: artistName)
        ]
        if duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        components?.queryItems = items
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(LRCLIBRecord.self, from: data)
    }

    private func requestSearch(trackName: String, artistName: String) async -> [LRCLIBRecord] {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: trackName),
            URLQueryItem(name: "artist_name", value: artistName)
        ]
        return await executeSearch(url: components?.url)
    }

    private func requestSearch(query: String) async -> [LRCLIBRecord] {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query)
        ]
        return await executeSearch(url: components?.url)
    }

    private func executeSearch(url: URL?) async -> [LRCLIBRecord] {
        guard let url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        return (try? JSONDecoder().decode([LRCLIBRecord].self, from: data)) ?? []
    }

    private func storeAndReturn(
        record: LRCLIBRecord,
        fallbackTitle: String,
        fallbackArtist: String,
        key: String
    ) -> LyricsResult {
        let lines = record.syncedLyrics.map { LRCParser.parse($0) } ?? []
        let result = LyricsResult(
            trackName: record.trackName ?? fallbackTitle,
            artistName: record.artistName ?? fallbackArtist,
            duration: record.duration,
            syncedLines: lines,
            plainLyrics: record.plainLyrics,
            fetchedAt: Date()
        )
        storeInMemoryCache(result, forKey: key)
        saveToDisk(result, key: key)
        return result
    }

    /// Deterministic cache insertion helper for unit tests verifying LRU eviction bounds.
    public func cacheResultForTesting(title: String, artist: String, result: LyricsResult) {
        let key = Self.cacheKey(artist: artist, title: title)
        storeInMemoryCache(result, forKey: key)
    }

    public func hasMemoryCached(title: String, artist: String) -> Bool {
        memoryCache[Self.cacheKey(artist: artist, title: title)] != nil
    }

    private func touchMemoryCacheKey(_ key: String) {
        if let idx = memoryCacheOrder.firstIndex(of: key) {
            memoryCacheOrder.remove(at: idx)
        }
        memoryCacheOrder.append(key)
    }

    private func storeInMemoryCache(_ result: LyricsResult, forKey key: String) {
        if memoryCache[key] != nil {
            memoryCache[key] = result
            touchMemoryCacheKey(key)
            return
        }
        while memoryCache.count >= maxMemoryCacheEntries, let oldest = memoryCacheOrder.first {
            memoryCacheOrder.removeFirst()
            memoryCache.removeValue(forKey: oldest)
        }
        memoryCache[key] = result
        memoryCacheOrder.append(key)
    }

    private static func cacheKey(artist: String, title: String) -> String {
        let raw = "\(artist.lowercased())|\(title.lowercased())"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.map(String.init).joined()
    }

    private func loadFromDisk(key: String) -> LyricsResult? {
        guard let dir = cacheDirectory else { return nil }
        let fileURL = dir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(LyricsResult.self, from: data)
    }

    private func saveToDisk(_ result: LyricsResult, key: String) {
        guard let dir = cacheDirectory else { return }
        let fileURL = dir.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(result) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
