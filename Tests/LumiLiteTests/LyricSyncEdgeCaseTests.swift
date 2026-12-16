import Foundation
import Testing
@testable import LumiLiteCore

private let lrc = """
[00:00.00]
[00:05.00]Line zero
[00:10.00]Line one
[00:15.00]Line two
[00:20.00]
[00:30.00]Line four after interlude
[00:30.30]Fast A
[00:30.60]Fast B
[01:10.00]Line late
[02:15.00]Line very late
"""

private let lines = LRCParser.parse(lrc)

private func index(of text: String) -> Int {
    lines.firstIndex { $0.text == text }!
}

// MARK: - Task 1: animation identity edge cases

@Suite("Lyric transition identity")
struct LyricTransitionIdentityTests {
    @Test("1. Per-tick updates on the same line keep the transition key")
    func sameLineTicksKeepKey() {
        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: lines, position: 10.0)
        let key = cursor.transitionKey
        for t in [10.5, 11.0, 11.5] {
            #expect(cursor.update(trackKey: "A", lines: lines, position: t) == .unchanged)
            #expect(cursor.transitionKey == key)
        }
    }

    @Test("2. Natural progression changes the key exactly once at the new timestamp")
    func naturalAdvanceChangesOnce() {
        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: lines, position: 10.0)
        var changes: [LyricLineChange] = []
        var t = 14.0
        while t <= 16.0 {
            let change = cursor.update(trackKey: "A", lines: lines, position: t)
            if change != .unchanged { changes.append(change) }
            t += 0.25
        }
        #expect(changes == [.advanced])
        #expect(cursor.lineIndex == index(of: "Line two"))
    }

    @Test("3. Fast seeks over several lines jump straight to the target, no queued slides")
    func seekJumpsCleanly() {
        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: lines, position: 6)
        #expect(cursor.update(trackKey: "A", lines: lines, position: 140) == .jumped)
        #expect(cursor.lineIndex == index(of: "Line very late"))
        #expect(cursor.update(trackKey: "A", lines: lines, position: 11) == .jumped)
        #expect(cursor.lineIndex == index(of: "Line one"))
    }

    @Test("4. Pause then resume on the same line does not re-trigger the entry animation")
    @MainActor
    func pauseResumeKeepsKey() {
        let monitor = NowPlayingMonitor()
        let track = NowPlayingTrack(title: "Song", artist: "Artist", duration: 200, source: .spotify)
        let loaded = LyricsLoadState.loaded(LyricsResult(trackName: "Song", artistName: "Artist", duration: 200, syncedLines: lines, plainLyrics: nil))
        monitor.lyricOffsetSeconds = 0
        let t0 = Date(timeIntervalSince1970: 1_000)
        monitor.applyStateForTesting(state: NowPlayingState(track: track, playbackState: .playing, anchorPosition: 11, anchorDate: t0), lyrics: loaded)
        let key = monitor.activeLyricTransitionKey
        let paused = monitor.state.pausing(at: t0.addingTimeInterval(1))
        monitor.applyStateForTesting(state: paused, lyrics: loaded)
        #expect(monitor.activeLyricTransitionKey == key)
        let resumed = paused.resuming(at: t0.addingTimeInterval(30))
        monitor.applyStateForTesting(state: resumed, lyrics: loaded)
        #expect(monitor.activeLyricTransitionKey == key)
    }

    @Test("5. Two tracks with an identical first line are distinguished by trackID")
    func trackIDSeparatesIdenticalText() {
        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: lines, position: 6)
        let keyA = cursor.transitionKey
        #expect(cursor.update(trackKey: "B", lines: lines, position: 6) == .jumped)
        #expect(cursor.transitionKey != keyA)
    }

    @Test("6. Instrumental / nil / empty lyrics stay calm with a single stable identity")
    func noLyricsIsStable() {
        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: [], position: 0)
        let key = cursor.transitionKey
        for t in stride(from: 0.0, through: 60, by: 0.25) {
            #expect(cursor.update(trackKey: "A", lines: [], position: t) == .unchanged)
        }
        #expect(cursor.transitionKey == key)

        var input = LiveStripInput()
        input.isMusicPlaying = true
        input.showsLyrics = true
        input.trackKey = "A"
        input.trackTitle = "Instrumental"
        let strip = LiveStripResolver.resolve(input)
        #expect(strip.kind == .track)
        #expect(strip.transitionKey == "track|A")
    }

    @Test("7. Interlude replaces the previous line once instead of leaving stale text")
    func interludeReplacesOldText() {
        var input = LiveStripInput()
        input.isMusicPlaying = true
        input.showsLyrics = true
        input.trackKey = "A"
        input.trackTitle = "Song"
        input.trackArtist = "Artist"
        input.lyricLineIndex = index(of: "Line two")
        input.lyricLineText = "Line two"
        let before = LiveStripResolver.resolve(input)

        input.lyricLineIndex = index(of: "Line two") + 1
        input.lyricLineText = ""
        let interlude = LiveStripResolver.resolve(input)
        #expect(interlude.text == "Song · Artist")
        #expect(interlude.transitionKey != before.transitionKey)
        #expect(!interlude.text.contains("Line two"))
    }

    @Test("8. Rapid lines (< 0.5 s) get a slide shorter than the gap so no ghost overlap")
    func rapidLinesShortenTransition() {
        let fast = index(of: "Fast A")
        let gap = lines[fast + 1].time - lines[fast].time
        let duration = LyricTransitionTiming.duration(forLineAt: fast, in: lines)
        #expect(duration < gap)
        #expect(duration >= LyricTransitionTiming.minimumDuration)
        #expect(LyricTransitionTiming.duration(forLineAt: index(of: "Line one"), in: lines) == LyricTransitionTiming.standardDuration)

        var cursor = LyricLineCursor()
        cursor.update(trackKey: "A", lines: lines, position: 30.1)
        #expect(cursor.update(trackKey: "A", lines: lines, position: 30.4) == .advanced)
        #expect(cursor.update(trackKey: "A", lines: lines, position: 30.7) == .advanced)
    }

    @Test("9. Timer countdown is isolated from lyric identity: digits tick in place")
    func timerIsolatedFromLyrics() {
        var input = LiveStripInput()
        input.timerRunning = true
        input.timerPhaseName = "Focus"
        input.isMusicPlaying = true
        input.showsLyrics = true
        input.trackKey = "A"
        input.lyricLineIndex = 1
        input.lyricLineText = "Line zero"

        var keys = Set<String>()
        for remaining in ["24:59", "24:58", "24:57"] {
            input.timerRemainingText = remaining
            for lineIndex in [1, 2, 3] {
                input.lyricLineIndex = lineIndex
                let content = LiveStripResolver.resolve(input)
                #expect(content.kind == .timer)
                #expect(content.kind.isTickingNumeric)
                keys.insert(content.transitionKey)
            }
        }
        #expect(keys == ["timer|Focus"])

        // Clock minute ticks also keep one identity.
        var idle = LiveStripInput()
        idle.clockText = "02:49"
        let a = LiveStripResolver.resolve(idle)
        idle.clockText = "02:50"
        #expect(LiveStripResolver.resolve(idle).transitionKey == a.transitionKey)
    }
}

// MARK: - Task 2: Spotify desync

@Suite("Spotify lyric resync")
@MainActor
struct SpotifyLyricResyncTests {
    private let loaded = LyricsLoadState.loaded(
        LyricsResult(trackName: "Song", artistName: "Artist", duration: 200, syncedLines: lines, plainLyrics: nil)
    )

    private func report(_ title: String, state: String = "Playing", position: Double?) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = [
            "Player State": state,
            "Name": title,
            "Artist": "Artist",
            "Duration": NSNumber(value: 200_000)
        ]
        if let position { info["Playback Position"] = NSNumber(value: position) }
        return info
    }

    @Test("1. Back mid-song (same trackID, 72.4 s -> 0.0 s) re-anchors immediately, lyrics return to start")
    func backRestartsSameTrack() {
        let monitor = NowPlayingMonitor()
        monitor.lyricOffsetSeconds = 0
        let t0 = Date(timeIntervalSince1970: 5_000)
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: 72.4), now: t0)
        let token = monitor.currentLyricsRequestToken
        let key = monitor.state.track!.identityKey
        #expect(monitor.deliverLyricsForTesting(token: token, trackKey: key, result: loaded.result!, now: t0))
        #expect(monitor.activeLyricLine?.text == "Line late")

        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: 0.0), now: t0.addingTimeInterval(2))
        #expect(monitor.state.anchorPosition == 0)
        #expect(monitor.currentPosition == 0)
        #expect(monitor.activeLyricIndex == 0)
        #expect(monitor.lastLyricChange == .jumped)
        monitor.tickForTesting(now: t0.addingTimeInterval(8))
        #expect(monitor.activeLyricLine?.text == "Line zero")
    }

    @Test("2. Back twice to a different track: stale lyrics response is discarded, clock starts clean")
    func rapidTrackChangeDiscardsStaleLyrics() {
        let monitor = NowPlayingMonitor()
        let t0 = Date(timeIntervalSince1970: 6_000)
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Current", position: 95), now: t0)
        let staleToken = monitor.currentLyricsRequestToken
        let staleKey = monitor.state.track!.identityKey

        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Previous", position: 0.1), now: t0.addingTimeInterval(0.3))
        #expect(monitor.state.track?.title == "Previous")
        #expect(abs(monitor.currentPosition - 0.1) < 0.001)
        #expect(monitor.activeLyricIndex == nil)
        #expect(monitor.lyricsState == .loading)

        let applied = monitor.deliverLyricsForTesting(token: staleToken, trackKey: staleKey, result: loaded.result!)
        #expect(!applied)
        #expect(monitor.lyricsState == .loading)

        let freshKey = monitor.state.track!.identityKey
        #expect(monitor.deliverLyricsForTesting(token: monitor.currentLyricsRequestToken, trackKey: freshKey, result: loaded.result!))
    }

    @Test("3. Long seeks back and forth resolve the exact LRC line via binary search")
    func longSeeksResolveExactLine() {
        let monitor = NowPlayingMonitor()
        monitor.lyricOffsetSeconds = 0
        let track = NowPlayingTrack(title: "Song", artist: "Artist", duration: 200, source: .spotify)
        let t0 = Date(timeIntervalSince1970: 7_000)
        monitor.applyStateForTesting(state: NowPlayingState(track: track, playbackState: .paused, anchorPosition: 90, anchorDate: t0), lyrics: loaded)
        #expect(monitor.activeLyricLine?.text == "Line late")
        monitor.applyStateForTesting(state: monitor.state.reanchored(to: 15, at: t0), lyrics: loaded)
        #expect(monitor.activeLyricLine?.text == "Line two")
        monitor.applyStateForTesting(state: monitor.state.reanchored(to: 140, at: t0), lyrics: loaded)
        #expect(monitor.activeLyricLine?.text == "Line very late")
    }

    @Test("4. Drift: interpolated 42.0 s vs reported 40.2 s re-anchors without pause/play")
    func driftCorrection() {
        let t0 = Date(timeIntervalSince1970: 8_000)
        let track = NowPlayingTrack(title: "Song", artist: "Artist", duration: 200, source: .spotify)
        let state = NowPlayingState(track: track, playbackState: .playing, anchorPosition: 40, anchorDate: t0)
        let now = t0.addingTimeInterval(2)
        #expect(abs(state.interpolatedPosition(at: now) - 42) < 0.001)

        let decision = PlaybackClockReconciler.reconcile(current: state, reportedPosition: 40.2, reportedPlayback: .playing, isSameTrack: true, now: now)
        #expect(decision.didReanchor)
        #expect(abs(decision.position - 40.2) < 0.001)

        // Sub-threshold noise is ignored (no jitter).
        let noise = PlaybackClockReconciler.reconcile(current: state, reportedPosition: 42.2, reportedPlayback: .playing, isSameTrack: true, now: now)
        #expect(!noise.didReanchor)

        // Through the monitor path too.
        let monitor = NowPlayingMonitor()
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: 40), now: t0)
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: 40.2), now: now)
        #expect(abs(monitor.currentPosition - 40.2) < 0.001)
    }

    @Test("5. Pause, wait 10 s, resume: position continues from the pause point (no +10 s jump)")
    func pauseGapNotCounted() {
        let t0 = Date(timeIntervalSince1970: 9_000)
        let track = NowPlayingTrack(title: "Song", artist: "Artist", duration: 200, source: .spotify)
        let playing = NowPlayingState(track: track, playbackState: .playing, anchorPosition: 30, anchorDate: t0)
        let paused = playing.pausing(at: t0.addingTimeInterval(5))
        #expect(abs(paused.interpolatedPosition(at: t0.addingTimeInterval(15)) - 35) < 0.001)
        let resumed = paused.resuming(at: t0.addingTimeInterval(15))
        #expect(abs(resumed.interpolatedPosition(at: t0.addingTimeInterval(15)) - 35) < 0.001)
        #expect(abs(resumed.interpolatedPosition(at: t0.addingTimeInterval(16)) - 36) < 0.001)

        // Monitor path: a Playing report without position after a long pause resumes from 35 s.
        let monitor = NowPlayingMonitor()
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: 30), now: t0)
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", state: "Paused", position: nil), now: t0.addingTimeInterval(5))
        #expect(monitor.state.playbackState == .paused)
        monitor.ingestPlayerReportForTesting(source: .spotify, userInfo: report("Song", position: nil), now: t0.addingTimeInterval(15))
        #expect(abs(monitor.currentPosition - 35) < 0.001)
    }

    @Test("Lyrics request gate rejects stale tokens and mismatched tracks")
    func requestGate() {
        var gate = LyricsRequestGate()
        let a = gate.begin(trackKey: "A")
        let b = gate.begin(trackKey: "B")
        #expect(!gate.accepts(token: a, trackKey: "A", activeTrackKey: "B"))
        #expect(gate.accepts(token: b, trackKey: "B", activeTrackKey: "B"))
        #expect(!gate.accepts(token: b, trackKey: "B", activeTrackKey: "C"))
        gate.invalidate()
        #expect(!gate.accepts(token: b, trackKey: "B", activeTrackKey: "B"))
    }
}

private extension LyricsLoadState {
    var result: LyricsResult? {
        if case .loaded(let r) = self { return r }
        return nil
    }
}
