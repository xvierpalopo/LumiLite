import Foundation

public enum MediaSource: String, Equatable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Apple Music"
    case none = "None"
}

public enum PlaybackState: String, Equatable, Sendable {
    case playing
    case paused
    case stopped
}

public struct NowPlayingTrack: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    public var artworkURL: URL?
    public var source: MediaSource

    public init(
        title: String,
        artist: String,
        album: String = "",
        duration: TimeInterval = 0,
        artworkURL: URL? = nil,
        source: MediaSource
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = max(0, duration)
        self.artworkURL = artworkURL
        self.source = source
    }

    public var identityKey: String {
        "\(source.rawValue)|\(artist.lowercased())|\(title.lowercased())|\(Int(duration.rounded()))"
    }
}

public struct NowPlayingState: Equatable, Sendable {
    public var track: NowPlayingTrack?
    public var playbackState: PlaybackState
    public var anchorPosition: TimeInterval
    public var anchorDate: Date

    public init(
        track: NowPlayingTrack? = nil,
        playbackState: PlaybackState = .stopped,
        anchorPosition: TimeInterval = 0,
        anchorDate: Date = Date()
    ) {
        self.track = track
        self.playbackState = playbackState
        self.anchorPosition = max(0, anchorPosition)
        self.anchorDate = anchorDate
    }

    public func interpolatedPosition(at now: Date = Date()) -> TimeInterval {
        guard let track else { return 0 }
        let raw: TimeInterval
        if playbackState == .playing {
            raw = anchorPosition + max(0, now.timeIntervalSince(anchorDate))
        } else {
            raw = anchorPosition
        }
        if track.duration > 0 {
            return min(max(0, raw), track.duration)
        }
        return max(0, raw)
    }
}
