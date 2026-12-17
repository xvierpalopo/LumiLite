import AppKit
import Foundation
import ImageIO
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

    /// Stable identity of the active lyric line (`trackKey` + line index). Changes only when the
    /// line or track actually changes; per-tick position updates never change it.
    public var activeLyricTransitionKey: String { lyricCursor.transitionKey }

    /// How the most recent lyric change happened (natural advance vs. seek/track jump).
    public var lastLyricChange: LyricLineChange { lyricCursor.lastChange }

    /// Slide duration for the active line, shortened for rapid-fire lyrics.
    public var activeLyricTransitionDuration: TimeInterval {
        guard case .loaded(let result) = lyricsState else { return LyricTransitionTiming.standardDuration }
        return LyricTransitionTiming.duration(forLineAt: activeLyricIndex, in: result.syncedLines)
    }

    /// Token of the latest LRCLIB request (exposed for deterministic race tests).
    public var currentLyricsRequestToken: UInt64 { lyricsGate.generation }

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
    @ObservationIgnored private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    @ObservationIgnored private nonisolated(unsafe) var syncTimer: Timer?
    @ObservationIgnored private nonisolated(unsafe) var lyricsDebounceTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var artworkTask: Task<Void, Never>?
    private var artworkCache: [URL: (NSImage, Double?)] = [:]
    private var artworkCacheOrder: [URL] = []
    private let maxArtworkCacheEntries = 24
    private var lastFetchedTrackKey: String?
    private var lastControlDate: Date = .distantPast
    private var controlEpoch: UInt64 = 0
    private var isStarted = false
    private var lyricCursor = LyricLineCursor()
    private var lyricsGate = LyricsRequestGate()

    /// ASCII Unit Separator (0x1F): avoids splitting track metadata that legitimately contains "||".
    private static let fieldSeparator = "\u{1F}"

    /// In-process AppleEvent resync state (no subprocesses). Polling piggybacks on `syncTimer`,
    /// so it only exists while playing with lyrics visible, and stops with it.
    private var resyncInFlight = false
    @ObservationIgnored private nonisolated(unsafe) var resyncWorkItems: [DispatchWorkItem] = []
    private var deniedSources: Set<MediaSource> = []
    private var ticksSinceResync = 0
    /// `syncTimer` ticks every 0.25 s; 16 ticks ≈ one lightweight drift check every 4 s.
    private let driftCheckEveryTicks = 16
    /// Off in unit tests: no AppleEvents, no network.
    private var sideEffectsEnabled = true

    private let controlGracePeriod: TimeInterval = 1.5

    public var currentControlEpoch: UInt64 { controlEpoch }

    public func isAutomationDenied(for source: MediaSource) -> Bool {
        deniedSources.contains(source)
    }

    public init(lyricsClient: LRCLIBClient = LRCLIBClient()) {
        self.lyricsClient = lyricsClient
    }

    deinit {
        let center = DistributedNotificationCenter.default()
        for observer in observers {
            center.removeObserver(observer)
        }
        syncTimer?.invalidate()
        resyncWorkItems.forEach { $0.cancel() }
        lyricsDebounceTask?.cancel()
        artworkTask?.cancel()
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
        cancelScheduledResyncs()
        lyricsDebounceTask?.cancel()
        lyricsDebounceTask = nil
        artworkTask?.cancel()
        artworkTask = nil
    }

    public func seek(to seconds: TimeInterval) {
        guard let track = state.track, track.source != .none else { return }
        let clamped = min(max(0, seconds), max(track.duration, 0))
        lastControlDate = Date()
        controlEpoch &+= 1
        let formatted = String(format: "%.2f", clamped)
        let command = track.source == .spotify
            ? "tell application \"Spotify\" to set player position to \(formatted)"
            : "tell application \"Music\" to set player position to \(formatted)"
        runAppleScript(command, source: track.source)

        state = state.reanchored(to: clamped)
        currentPosition = clamped
        updateActiveLyric(at: clamped)
        scheduleResync(after: [0.3])
    }

    /// Deterministic state injection helper for unit testing lyrics sync timer lifecycle.
    public func applyStateForTesting(state: NowPlayingState, lyrics: LyricsLoadState = .idle) {
        sideEffectsEnabled = false
        self.state = state
        self.lyricsState = lyrics
        self.currentPosition = state.anchorPosition
        self.updateActiveLyric(at: state.anchorPosition)
        self.reconcileSyncTimer(now: state.anchorDate)
    }

    /// Feeds a player report (same shape as the Spotify / Music distributed notification) through the
    /// real reconciliation path at a fixed `now`. AppleEvents and network fetches are disabled.
    public func ingestPlayerReportForTesting(source: MediaSource, userInfo: [AnyHashable: Any], now: Date) {
        sideEffectsEnabled = false
        handleNotification(source: source, userInfo: userInfo, now: now)
    }

    /// Delivers a lyrics response through the race-guarded apply path. Returns whether it was applied.
    @discardableResult
    public func deliverLyricsForTesting(token: UInt64, trackKey: String, result: LyricsResult?, now: Date = Date()) -> Bool {
        applyLyricsResponse(token: token, trackKey: trackKey, result: result, now: now)
    }

    /// Advances the clock to `now` and re-evaluates the active line, exactly like a sync-timer tick.
    public func tickForTesting(now: Date) {
        let pos = state.interpolatedPosition(at: now)
        currentPosition = pos
        updateActiveLyric(at: pos)
    }

    public func togglePlayPause() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        controlEpoch &+= 1
        let command = source == .spotify
            ? "tell application \"Spotify\" to playpause"
            : "tell application \"Music\" to playpause"
        runAppleScript(command, source: source)

        // Optimistic toggle: freeze on pause, resume from the frozen point (pause gap never counted).
        if state.playbackState == .playing {
            state = state.pausing()
            currentPosition = state.anchorPosition
            reconcileSyncTimer()
        } else if state.playbackState == .paused {
            state = state.resuming()
            reconcileSyncTimer()
        }
        scheduleResync(after: [0.3])
    }

    public func nextTrack() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        controlEpoch &+= 1
        let command = source == .spotify
            ? "tell application \"Spotify\" to next track"
            : "tell application \"Music\" to next track"
        runAppleScript(command, source: source)
        scheduleResync(after: [0.3, 1.0])
    }

    public func previousTrack() {
        guard let source = state.track?.source, source != .none else { return }
        lastControlDate = Date()
        controlEpoch &+= 1
        let command = source == .spotify
            ? "tell application \"Spotify\" to previous track"
            : "tell application \"Music\" to previous track"
        runAppleScript(command, source: source)
        // Back at >3 s restarts the same track; Spotify often sends no notification for that.
        scheduleResync(after: [0.25, 1.0])
    }

    /// Test helpers for per-player Automation denial, delimiter parsing, and drift-check race protection.
    public func recordAutomationErrorForTesting(_ errorNumber: Int?, source: MediaSource) {
        if errorNumber == -1743 {
            deniedSources.insert(source)
        }
    }

    public func shouldAcceptResyncResult(capturedEpoch: UInt64, isDriftCheck: Bool) -> Bool {
        !isDriftCheck || capturedEpoch == controlEpoch
    }

    public static func parseDelimitedFields(_ output: String) -> [String] {
        output.components(separatedBy: fieldSeparator)
    }

    /// Downsamples artwork image data off the main thread to keep memory usage bounded.
    public nonisolated static func downsampleArtwork(data: Data, maxPixelSize: Int = 160) -> NSImage? {
        let cfData = data as CFData
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let imageSource = CGImageSourceCreateWithData(cfData, sourceOptions as CFDictionary) {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(32, maxPixelSize)
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) {
                return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
        }
        return NSImage(data: data)
    }

    private func handleNotification(source: MediaSource, userInfo: [AnyHashable: Any]?, now: Date = Date()) {
        guard let info = userInfo else { return }

        let rawState = (info["Player State"] as? String ?? "").lowercased()
        let playbackState: PlaybackState
        switch rawState {
        case "playing": playbackState = .playing
        case "paused": playbackState = .paused
        default: playbackState = .stopped
        }

        if playbackState == .stopped {
            state = NowPlayingState(track: nil, playbackState: .stopped, anchorPosition: 0, anchorDate: now)
            currentPosition = 0
            lyricCursor.reset()
            activeLyricIndex = nil
            lyricsDebounceTask?.cancel()
            lyricsGate.invalidate()
            lyricsState = .idle
            artworkImage = nil
            dominantHue = nil
            lastFetchedTrackKey = nil
            cancelScheduledResyncs()
            reconcileSyncTimer(now: now)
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
            duration: durationSeconds > 0 ? durationSeconds : (isSameTrack ? existingTrack?.duration ?? 0 : 0),
            artworkURL: artworkURL,
            source: source
        )

        // Right after our own control command (seek / Back / play-pause) Spotify may echo a stale
        // position from before the command. Keep our optimistic anchor and let the in-process
        // resync read the real position instead of jumping back to stale data.
        let withinControlGrace = now.timeIntervalSince(lastControlDate) < controlGracePeriod
        let trustedPosition: TimeInterval? =
            (isSameTrack && withinControlGrace && playbackState == state.playbackState) ? nil : notificationPosition

        let decision = PlaybackClockReconciler.reconcile(
            current: state,
            reportedPosition: trustedPosition,
            reportedPlayback: playbackState,
            isSameTrack: isSameTrack,
            now: now
        )

        state = NowPlayingState(
            track: track,
            playbackState: playbackState,
            anchorPosition: decision.position,
            anchorDate: now
        )
        currentPosition = decision.position

        if !isSameTrack {
            // Atomic reset: no lyric, line index or artwork from the previous track may leak.
            lyricCursor.reset()
            activeLyricIndex = nil
            artworkImage = nil
            dominantHue = nil
            if sideEffectsEnabled && playbackState == .playing && !title.isEmpty && !TrackNormalizer.isAdvertisement(title: title, artist: artist) {
                onTrackStarted?(track)
            }
        }

        scheduleLyricsFetchIfNeeded(for: track)
        updateActiveLyric(at: decision.position)
        reconcileSyncTimer(now: now)

        guard sideEffectsEnabled else { return }

        if let artworkURL {
            loadArtworkIfNeeded(from: artworkURL, expectedKey: track.identityKey)
        }

        if !isSameTrack || (source == .spotify && track.artworkURL == nil) || notificationPosition == nil {
            enrichMetadataIfRunning(source: source, expectedKey: track.identityKey)
        }
    }

    private func scheduleLyricsFetchIfNeeded(for track: NowPlayingTrack) {
        if TrackNormalizer.isAdvertisement(title: track.title, artist: track.artist) {
            lyricsDebounceTask?.cancel()
            lyricsGate.invalidate()
            lyricsState = .unavailable
            activeLyricIndex = nil
            lastFetchedTrackKey = track.identityKey
            return
        }

        guard track.identityKey != lastFetchedTrackKey else { return }
        lastFetchedTrackKey = track.identityKey

        // Cancel the previous track's fetch and bump the gate so any late response is discarded.
        lyricsDebounceTask?.cancel()
        let key = track.identityKey
        let token = lyricsGate.begin(trackKey: key)
        lyricsState = .loading
        activeLyricIndex = nil

        guard sideEffectsEnabled else { return }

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
                _ = self?.applyLyricsResponse(token: token, trackKey: key, result: result, now: Date())
            }
        }
    }

    @discardableResult
    private func applyLyricsResponse(token: UInt64, trackKey: String, result: LyricsResult?, now: Date) -> Bool {
        guard lyricsGate.accepts(token: token, trackKey: trackKey, activeTrackKey: state.track?.identityKey) else {
            return false
        }
        if let result {
            lyricsState = .loaded(result)
            let pos = state.interpolatedPosition(at: now)
            currentPosition = pos
            updateActiveLyric(at: pos)
        } else {
            lyricsState = .unavailable
            updateActiveLyric(at: currentPosition)
        }
        reconcileSyncTimer(now: now)
        return true
    }

    private func reconcileSyncTimer(now: Date = Date()) {
        // Run lyrics sync timer whenever media is Playing and lyrics sync is enabled
        // (both in compact 34pt live strip and Expanded panel).
        // Immediately stop when Paused, Stopped, or lyrics sync is disabled.
        guard state.playbackState == .playing && isLyricsSyncEnabled else {
            stopSyncTimer()
            let pos = state.interpolatedPosition(at: now)
            currentPosition = pos
            updateActiveLyric(at: pos)
            return
        }

        let pos = state.interpolatedPosition(at: now)
        currentPosition = pos
        updateActiveLyric(at: pos)

        guard syncTimer == nil else { return }
        ticksSinceResync = 0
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
        ticksSinceResync = 0
    }

    private func tickLyricsSync() {
        guard state.playbackState == .playing && isLyricsSyncEnabled else {
            stopSyncTimer()
            return
        }
        let pos = state.interpolatedPosition()
        currentPosition = pos
        updateActiveLyric(at: pos)

        // Lightweight drift check: only while playing, lyrics visible, synced lyrics loaded.
        // Skip during control grace so a scheduled drift check cannot race with Back/Seek.
        ticksSinceResync += 1
        if ticksSinceResync >= driftCheckEveryTicks {
            ticksSinceResync = 0
            if Date().timeIntervalSince(lastControlDate) >= controlGracePeriod,
               case .loaded(let result) = lyricsState,
               result.hasSyncedLyrics {
                resyncFromPlayer(isDriftCheck: true)
            }
        }
    }

    private func updateActiveLyric(at position: TimeInterval) {
        guard case .loaded(let result) = lyricsState, result.hasSyncedLyrics else {
            lyricCursor.update(trackKey: state.track?.identityKey, lines: [], position: position)
            if activeLyricIndex != nil { activeLyricIndex = nil }
            return
        }
        lyricCursor.update(
            trackKey: state.track?.identityKey,
            lines: result.syncedLines,
            position: position,
            offset: lyricOffsetSeconds
        )
        // Assign only on change so per-tick updates do not invalidate lyric views.
        if activeLyricIndex != lyricCursor.lineIndex {
            activeLyricIndex = lyricCursor.lineIndex
        }
    }

    // MARK: - In-process resync (AppleEvent via NSAppleScript, never a subprocess)

    private func cancelScheduledResyncs() {
        resyncWorkItems.forEach { $0.cancel() }
        resyncWorkItems.removeAll()
    }

    private func scheduleResync(after delays: [TimeInterval]) {
        guard sideEffectsEnabled else { return }
        cancelScheduledResyncs()
        for delay in delays {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.resyncFromPlayer()
                }
            }
            resyncWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    /// Reads the real player state/position off the main thread and feeds it through the same
    /// reconciliation path as a notification. Coalesced; per-player Automation denial prevents repeat prompts.
    private func resyncFromPlayer(isDriftCheck: Bool = false) {
        guard sideEffectsEnabled, !resyncInFlight,
              let source = state.track?.source, source != .none,
              !deniedSources.contains(source),
              isAppRunning(bundleID: bundleID(for: source)) else { return }

        let appName = source == .spotify ? "Spotify" : "Music"
        let capturedEpoch = controlEpoch
        let script = """
        tell application "\(appName)"
            with timeout of 2 seconds
                if player state is stopped then return "STOPPED"
                set sep to character id 31
                set t to current track
                return (player state as string) & sep & (name of t) & sep & (artist of t) & sep & (album of t) & sep & ((duration of t) as string) & sep & ((player position) as string)
            end timeout
        end tell
        """

        resyncInFlight = true
        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            let output = NSAppleScript(source: script)?.executeAndReturnError(&errorDict).stringValue
            let errorNumber = errorDict?[NSAppleScript.errorNumber] as? Int

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.resyncInFlight = false
                if errorNumber == -1743 { // errAEEventNotPermitted: stop asking this player.
                    self.deniedSources.insert(source)
                    return
                }
                guard self.shouldAcceptResyncResult(capturedEpoch: capturedEpoch, isDriftCheck: isDriftCheck) else {
                    return
                }
                guard let output else { return }
                if output == "STOPPED" {
                    self.handleNotification(source: source, userInfo: ["Player State": "Stopped"])
                    return
                }
                let parts = Self.parseDelimitedFields(output)
                guard parts.count >= 6 else { return }
                let rawDur = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0
                guard let pos = Double(parts[5].replacingOccurrences(of: ",", with: ".")) else { return }
                // Bypass the control-grace filter only when no newer user control superseded this read.
                if capturedEpoch == self.controlEpoch {
                    self.lastControlDate = .distantPast
                }
                self.handleNotification(source: source, userInfo: [
                    "Player State": parts[0].lowercased().contains("play") ? "Playing" : "Paused",
                    "Name": parts[1],
                    "Artist": parts[2],
                    "Album": parts[3],
                    "Duration": NSNumber(value: rawDur),
                    "Playback Position": NSNumber(value: pos)
                ])
            }
        }
    }

    private func loadArtworkIfNeeded(from url: URL, expectedKey: String) {
        if let cached = artworkCache[url] {
            if let idx = artworkCacheOrder.firstIndex(of: url) {
                artworkCacheOrder.remove(at: idx)
            }
            artworkCacheOrder.append(url)
            artworkImage = cached.0
            dominantHue = cached.1
            return
        }

        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let image = Self.downsampleArtwork(data: data, maxPixelSize: 160) else { return }
                let hue = ArtworkColorExtractor.dominantHue(from: image)
                await MainActor.run { [weak self] in
                    guard let self, self.state.track?.identityKey == expectedKey else { return }
                    while self.artworkCache.count >= self.maxArtworkCacheEntries, let oldest = self.artworkCacheOrder.first {
                        self.artworkCacheOrder.removeFirst()
                        self.artworkCache.removeValue(forKey: oldest)
                    }
                    self.artworkCache[url] = (image, hue)
                    self.artworkCacheOrder.append(url)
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
        guard sideEffectsEnabled, !deniedSources.contains(source), isAppRunning(bundleID: bundleID(for: source)) else { return }
        let script: String
        switch source {
        case .spotify:
            script = """
            tell application "Spotify"
                with timeout of 2 seconds
                    set sep to character id 31
                    set p to player position
                    set u to artwork url of current track
                    return (p as string) & sep & u
                end timeout
            end tell
            """
        case .appleMusic:
            script = """
            tell application "Music"
                with timeout of 2 seconds
                    set sep to character id 31
                    set p to player position
                    return (p as string) & sep
                end timeout
            end tell
            """
        case .none:
            return
        }

        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            let output = NSAppleScript(source: script)?.executeAndReturnError(&errorDict).stringValue
            let errorNumber = errorDict?[NSAppleScript.errorNumber] as? Int

            Task { @MainActor [weak self] in
                guard let self else { return }
                if errorNumber == -1743 {
                    self.deniedSources.insert(source)
                    return
                }
                guard let output, self.state.track?.identityKey == expectedKey else { return }
                let parts = Self.parseDelimitedFields(output)
                let pos = Double(parts.first?.replacingOccurrences(of: ",", with: ".") ?? "")
                let urlString = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let artworkURL = urlString.isEmpty ? nil : URL(string: urlString)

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
        guard sideEffectsEnabled, !deniedSources.contains(source) else { return }
        let script: String
        switch source {
        case .spotify:
            script = """
            tell application "Spotify"
                with timeout of 2 seconds
                    if player state is stopped then return "STOPPED"
                    set sep to character id 31
                    set st to (player state as string)
                    set t to current track
                    set nm to name of t
                    set ar to artist of t
                    set al to album of t
                    set du to duration of t
                    set ps to player position
                    set aw to artwork url of t
                    return st & sep & nm & sep & ar & sep & al & sep & (du as string) & sep & (ps as string) & sep & aw
                end timeout
            end tell
            """
        case .appleMusic:
            script = """
            tell application "Music"
                with timeout of 2 seconds
                    if player state is stopped then return "STOPPED"
                    set sep to character id 31
                    set st to (player state as string)
                    set t to current track
                    set nm to name of t
                    set ar to artist of t
                    set al to album of t
                    set du to duration of t
                    set ps to player position
                    return st & sep & nm & sep & ar & sep & al & sep & (du as string) & sep & (ps as string) & sep
                end timeout
            end tell
            """
        case .none:
            return
        }

        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            let output = NSAppleScript(source: script)?.executeAndReturnError(&errorDict).stringValue
            let errorNumber = errorDict?[NSAppleScript.errorNumber] as? Int

            Task { @MainActor [weak self] in
                guard let self else { return }
                if errorNumber == -1743 {
                    self.deniedSources.insert(source)
                    return
                }
                guard let output, output != "STOPPED" else { return }
                let parts = Self.parseDelimitedFields(output)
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

    private func runAppleScript(_ command: String, source: MediaSource) {
        guard sideEffectsEnabled, !deniedSources.contains(source), isAppRunning(bundleID: bundleID(for: source)) else { return }
        let wrapped = """
        with timeout of 2 seconds
            \(command)
        end timeout
        """
        appleScriptQueue.async { [weak self] in
            var errorDict: NSDictionary?
            NSAppleScript(source: wrapped)?.executeAndReturnError(&errorDict)
            let errorNumber = errorDict?[NSAppleScript.errorNumber] as? Int
            if errorNumber == -1743 {
                Task { @MainActor [weak self] in
                    self?.deniedSources.insert(source)
                }
            }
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
