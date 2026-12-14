import AppKit
import Foundation
import Observation

@MainActor
@Observable
public final class NowPlayingMonitor {
    public private(set) var state = NowPlayingState()
    public private(set) var lyricsState: LyricsLoadState = .idle
    public private(set) var currentPosition: TimeInterval = 0
    public private(set) var activeLyricIndex: Int? = nil
    public private(set) var artworkImage: NSImage? = nil
    public private(set) var dominantHue: Double? = nil

    public var isExpanded: Bool = false {
        didSet {
            guard oldValue != isExpanded else { return }
            reconcileSyncTimer()
        }
    }

    public var isLyricsSyncEnabled: Bool = true {
        didSet {
            guard oldValue != isLyricsSyncEnabled else { return }
            reconcileSyncTimer()
        }
    }

    public var lyricOffsetSeconds: TimeInterval = 0.35 {
        didSet {
            guard abs(oldValue - lyricOffsetSeconds) > 0.0001 else { return }
            updateActiveLyric(at: currentPosition)
        }
    }

    public var onTrackStarted: ((NowPlayingTrack) -> Void)?

    public var hasActiveSyncTimer: Bool {
        syncTimer != nil
    }

    public var activeLyricLine: LyricLine? {
        guard let idx = activeLyricIndex,
              case .loaded(let result) = lyricsState,
              idx >= 0, idx < result.syncedLines.count else {
            return nil
        }
        return result.syncedLines[idx]
    }

    private let lyricsClient: LRCLIBClient
    private let appleScriptQueue = DispatchQueue(label: "com.lumilite.applescript", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []
    private var syncTimer: Timer?
    private var lyricsDebounceTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var artworkCache: [URL: (NSImage, Double?)] = [:]
    private var lastFetchedTrackKey: String?
    private var lastControlDate: Date = .distantPast
    private var isStarted = false

    private let driftThreshold: TimeInterval = 0.6
    private let controlGracePeriod: TimeInterval = 1.5

    public init(lyricsClient: LRCLIBClient = LRCLIBClient()) {
        self.lyricsClient = lyricsClient
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let center = DistributedNotificationCenter.default()
        let spotifyObserver = center.addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            Task { @MainActor [weak self] in
                self?.handleNotification(source: .spotify, userInfo: info)
            }
        }

        let musicObserver = center.addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            Task { @MainActor [weak self] in
                self?.handleNotification(source: .appleMusic, userInfo: info)
            }
        }

        observers = [spotifyObserver, musicObserver]
        hydrateIfRunning()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        let center = DistributedNotificationCenter.default()
        for observer in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
        stopSyncTimer()
        lyricsDebounceTask?.cancel()
        lyricsDebounceTask = nil
        artworkTask?.cancel()
        artworkTask = nil
    }

    public func seek(to seconds: TimeInterval) {
        guard let track = state.track, track.source != .none else { return }
        let clamped = min(max(0, seconds), max(track.duration, 0))
        lastControlDate = Date()
        let formatted = String(format: "%.2f", clamped)
        let command = track.source == .spotify
            ? "tell application \"Spotify\" to set player position to \(formatted)"
            : "tell application \"Music\" to set player position to \(formatted)"
        runAppleScript(command, bundleID: bundleID(for: track.source))

        state.anchorPosition = clamped
        state.anchorDate = Date()
        currentPosition = clamped
        updateActiveLyric(at: clamped)
    }

    /// Deterministic state injection helper for unit testing lyrics sync timer lifecycle.
    public func applyStateForTesting(state: NowPlayingState, lyrics: LyricsLoadState = .idle) {
        self.state = state
        self.lyricsState = lyrics
        self.currentPosition = state.anchorPosition
        self.updateActiveLyric(at: state.anchorPosition)
        self.reconcileSyncTimer()
    }

    public func togglePlayPause() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        let command = source == .spotify
            ? "tell application \"Spotify\" to playpause"
            : "tell application \"Music\" to playpause"
        runAppleScript(command, bundleID: bundleID(for: source))

        // Optimistic toggle
        if state.playbackState == .playing {
            let pos = state.interpolatedPosition()
            state.anchorPosition = pos
            state.anchorDate = Date()
            state.playbackState = .paused
            currentPosition = pos
            reconcileSyncTimer()
        } else if state.playbackState == .paused {
            state.anchorDate = Date()
            state.playbackState = .playing
            reconcileSyncTimer()
        }
    }

    public func nextTrack() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        let command = source == .spotify
            ? "tell application \"Spotify\" to next track"
            : "tell application \"Music\" to next track"
        runAppleScript(command, bundleID: bundleID(for: source))
    }

    public func previousTrack() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        let command = source == .spotify
            ? "tell application \"Spotify\" to previous track"
            : "tell application \"Music\" to previous track"
        runAppleScript(command, bundleID: bundleID(for: source))
    }

    private func handleNotification(source: MediaSource, userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo else { return }

        let rawState = (info["Player State"] as? String ?? "").lowercased()
        let playbackState: PlaybackState
        switch rawState {
        case "playing": playbackState = .playing
        case "paused": playbackState = .paused
        default: playbackState = .stopped
        }

        if playbackState == .stopped {
            state = NowPlayingState(track: nil, playbackState: .stopped, anchorPosition: 0, anchorDate: Date())
            currentPosition = 0
            activeLyricIndex = nil
            lyricsState = .idle
            artworkImage = nil
            dominantHue = nil
            lastFetchedTrackKey = nil
            reconcileSyncTimer()
            return
        }

        let title = (info["Name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (info["Artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (info["Album"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let rawDuration = (info["Duration"] as? NSNumber)?.doubleValue
            ?? (info["Total Time"] as? NSNumber)?.doubleValue
            ?? 0
        let durationSeconds = rawDuration > 10_000 ? rawDuration / 1000.0 : rawDuration

        let notificationPosition = (info["Playback Position"] as? NSNumber)?.doubleValue

        let existingTrack = state.track
        let isSameTrack = existingTrack?.source == source
            && existingTrack?.title == title
            && existingTrack?.artist == artist

        let artworkURL = isSameTrack ? existingTrack?.artworkURL : nil
        let track = NowPlayingTrack(
            title: title,
            artist: artist,
            album: album,
            duration: durationSeconds,
            artworkURL: artworkURL,
            source: source
        )

        let now = Date()
        let resolvedPosition: TimeInterval
        if let notificationPosition {
            let currentEstimated = state.interpolatedPosition(at: now)
            if isSameTrack && abs(notificationPosition - currentEstimated) < driftThreshold && now.timeIntervalSince(lastControlDate) < controlGracePeriod {
                resolvedPosition = currentEstimated
            } else {
                resolvedPosition = notificationPosition
            }
        } else if isSameTrack {
            resolvedPosition = state.interpolatedPosition(at: now)
        } else {
            resolvedPosition = 0
        }

        state = NowPlayingState(
            track: track,
            playbackState: playbackState,
            anchorPosition: resolvedPosition,
            anchorDate: now
        )
        currentPosition = resolvedPosition
        updateActiveLyric(at: resolvedPosition)
        reconcileSyncTimer()

        if !isSameTrack {
            artworkImage = nil
            dominantHue = nil
            if playbackState == .playing && !title.isEmpty && !TrackNormalizer.isAdvertisement(title: title, artist: artist) {
                onTrackStarted?(track)
            }
        }

        if let artworkURL {
            loadArtworkIfNeeded(from: artworkURL, expectedKey: track.identityKey)
        }

        if !isSameTrack || (source == .spotify && track.artworkURL == nil) || notificationPosition == nil {
            enrichMetadataIfRunning(source: source, expectedKey: track.identityKey)
        }

        scheduleLyricsFetchIfNeeded(for: track)
    }

    private func scheduleLyricsFetchIfNeeded(for track: NowPlayingTrack) {
        if TrackNormalizer.isAdvertisement(title: track.title, artist: track.artist) {
            lyricsDebounceTask?.cancel()
            lyricsState = .unavailable
            activeLyricIndex = nil
            lastFetchedTrackKey = track.identityKey
            return
        }

        guard track.identityKey != lastFetchedTrackKey else { return }
        lastFetchedTrackKey = track.identityKey

        lyricsDebounceTask?.cancel()
        lyricsState = .loading
        activeLyricIndex = nil

        let key = track.identityKey
        let client = lyricsClient
        lyricsDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }

            let result = await client.fetchLyrics(
                title: track.title,
                artist: track.artist,
                duration: track.duration
            )
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.state.track?.identityKey == key else { return }
                if let result {
                    self.lyricsState = .loaded(result)
                    self.updateActiveLyric(at: self.state.interpolatedPosition())
                } else {
                    self.lyricsState = .unavailable
                    self.activeLyricIndex = nil
                }
            }
        }
    }

    private func reconcileSyncTimer() {
        // Run lyrics sync timer whenever media is Playing and lyrics sync is enabled
        // (both in compact 34pt live strip and Expanded panel).
        // Immediately stop when Paused, Stopped, or lyrics sync is disabled.
        guard state.playbackState == .playing && isLyricsSyncEnabled else {
            stopSyncTimer()
            let pos = state.interpolatedPosition()
            currentPosition = pos
            updateActiveLyric(at: pos)
            return
        }

        let pos = state.interpolatedPosition()
        currentPosition = pos
        updateActiveLyric(at: pos)

        guard syncTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickLyricsSync()
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func stopSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    private func tickLyricsSync() {
        guard state.playbackState == .playing && isLyricsSyncEnabled else {
            stopSyncTimer()
            return
        }
        let pos = state.interpolatedPosition()
        currentPosition = pos
        updateActiveLyric(at: pos)
    }

    private func updateActiveLyric(at position: TimeInterval) {
        guard case .loaded(let result) = lyricsState, result.hasSyncedLyrics else {
            activeLyricIndex = nil
            return
        }
        let adjustedPosition = max(0, position + lyricOffsetSeconds)
        activeLyricIndex = LRCParser.activeLineIndex(in: result.syncedLines, at: adjustedPosition)
    }

    private func loadArtworkIfNeeded(from url: URL, expectedKey: String) {
        if let cached = artworkCache[url] {
            artworkImage = cached.0
            dominantHue = cached.1
            return
        }

        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let image = NSImage(data: data) else { return }
                let hue = ArtworkColorExtractor.dominantHue(from: image)
                await MainActor.run { [weak self] in
                    guard let self, self.state.track?.identityKey == expectedKey else { return }
                    if self.artworkCache.count > 24 {
                        self.artworkCache.removeAll()
                    }
                    self.artworkCache[url] = (image, hue)
                    self.artworkImage = image
                    self.dominantHue = hue
                }
            } catch {
                // Ignore transient artwork fetch errors
            }
        }
    }

    private func hydrateIfRunning() {
        if isAppRunning(bundleID: "com.spotify.client") {
            fetchSnapshotFromRunningApp(source: .spotify)
        } else if isAppRunning(bundleID: "com.apple.Music") {
            fetchSnapshotFromRunningApp(source: .appleMusic)
        }
    }

    private func enrichMetadataIfRunning(source: MediaSource, expectedKey: String) {
        guard isAppRunning(bundleID: bundleID(for: source)) else { return }
        let script: String
        switch source {
        case .spotify:
            script = """
            tell application "Spotify"
                set p to player position
                set u to artwork url of current track
                return (p as string) & "||" & u
            end tell
            """
        case .appleMusic:
            script = """
            tell application "Music"
                set p to player position
                return (p as string) & "||"
            end tell
            """
        case .none:
            return
        }

        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            guard let appleScript = NSAppleScript(source: script),
                  let output = appleScript.executeAndReturnError(&errorDict).stringValue else {
                return
            }
            let parts = output.components(separatedBy: "||")
            let pos = Double(parts.first?.replacingOccurrences(of: ",", with: ".") ?? "")
            let urlString = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let artworkURL = urlString.isEmpty ? nil : URL(string: urlString)

            Task { @MainActor [weak self] in
                guard let self, self.state.track?.identityKey == expectedKey else { return }
                if let pos {
                    self.state.anchorPosition = pos
                    self.state.anchorDate = Date()
                    self.currentPosition = pos
                    self.updateActiveLyric(at: pos)
                }
                if let artworkURL {
                    self.state.track?.artworkURL = artworkURL
                    self.loadArtworkIfNeeded(from: artworkURL, expectedKey: expectedKey)
                }
            }
        }
    }

    private func fetchSnapshotFromRunningApp(source: MediaSource) {
        let script: String
        switch source {
        case .spotify:
            script = """
            tell application "Spotify"
                if player state is stopped then return "STOPPED"
                set st to (player state as string)
                set t to current track
                set nm to name of t
                set ar to artist of t
                set al to album of t
                set du to duration of t
                set ps to player position
                set aw to artwork url of t
                return st & "||" & nm & "||" & ar & "||" & al & "||" & (du as string) & "||" & (ps as string) & "||" & aw
            end tell
            """
        case .appleMusic:
            script = """
            tell application "Music"
                if player state is stopped then return "STOPPED"
                set st to (player state as string)
                set t to current track
                set nm to name of t
                set ar to artist of t
                set al to album of t
                set du to duration of t
                set ps to player position
                return st & "||" & nm & "||" & ar & "||" & al & "||" & (du as string) & "||" & (ps as string) & "||"
            end tell
            """
        case .none:
            return
        }

        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            guard let appleScript = NSAppleScript(source: script),
                  let output = appleScript.executeAndReturnError(&errorDict).stringValue,
                  output != "STOPPED" else {
                return
            }
            let parts = output.components(separatedBy: "||")
            guard parts.count >= 6 else { return }

            let rawState = parts[0].lowercased()
            let playbackState: PlaybackState = rawState.contains("play") ? .playing : .paused
            let title = parts[1]
            let artist = parts[2]
            let album = parts[3]
            let rawDur = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
            let duration = rawDur > 10_000 ? rawDur / 1000.0 : rawDur
            let pos = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
            let artURL = parts.count > 6 && !parts[6].isEmpty ? URL(string: parts[6]) : nil

            let track = NowPlayingTrack(
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                artworkURL: artURL,
                source: source
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state = NowPlayingState(
                    track: track,
                    playbackState: playbackState,
                    anchorPosition: pos,
                    anchorDate: Date()
                )
                self.currentPosition = pos
                self.reconcileSyncTimer()
                if let artURL {
                    self.loadArtworkIfNeeded(from: artURL, expectedKey: track.identityKey)
                }
                self.scheduleLyricsFetchIfNeeded(for: track)
            }
        }
    }

    private func runAppleScript(_ source: String, bundleID: String) {
        guard isAppRunning(bundleID: bundleID) else { return }
        appleScriptQueue.async {
            var errorDict: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&errorDict)
        }
    }

    private func isAppRunning(bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }

    private func bundleID(for source: MediaSource) -> String {
        switch source {
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        case .none: return ""
        }
    }
}
