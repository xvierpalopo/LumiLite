import Foundation

public struct LyricLine: Equatable, Sendable, Identifiable, Codable {
    public let id: Int
    public let time: TimeInterval
    public let text: String

    public init(id: Int, time: TimeInterval, text: String) {
        self.id = id
        self.time = time
        self.text = text
    }
}

public struct LyricsResult: Equatable, Sendable, Codable {
    public let trackName: String
    public let artistName: String
    public let duration: Double?
    public let syncedLines: [LyricLine]
    public let plainLyrics: String?
    public let fetchedAt: Date

    public init(
        trackName: String,
        artistName: String,
        duration: Double?,
        syncedLines: [LyricLine],
        plainLyrics: String?,
        fetchedAt: Date = Date()
    ) {
        self.trackName = trackName
        self.artistName = artistName
        self.duration = duration
        self.syncedLines = syncedLines
        self.plainLyrics = plainLyrics
        self.fetchedAt = fetchedAt
    }

    public var hasSyncedLyrics: Bool {
        !syncedLines.isEmpty
    }
}

public enum LyricsLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded(LyricsResult)
    case unavailable
}
