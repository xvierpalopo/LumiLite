import Foundation

// MARK: - Playback clock reconciliation

/// Pure rules for keeping the interpolated playback clock honest against player reports.
///
/// The interpolated position is `anchorPosition + (now - anchorDate)` while playing. A player
/// report (notification or in-process AppleEvent read) re-anchors the clock when it disagrees by
/// more than `driftThreshold`, when it jumps backwards (Back/restart/seek), or when the play state
/// flips. Small disagreements are ignored so reports do not jitter the lyrics.
public enum PlaybackClockReconciler {
    public static let driftThreshold: TimeInterval = 0.5
    /// A backward jump this large is always honoured (Back pressed, seek back, track restarted).
    public static let backwardJumpThreshold: TimeInterval = 0.25

    public struct Decision: Equatable, Sendable {
        public let position: TimeInterval
        public let didReanchor: Bool
    }

    public static func reconcile(
        current: NowPlayingState,
        reportedPosition: TimeInterval?,
        reportedPlayback: PlaybackState,
        isSameTrack: Bool,
        now: Date = Date()
    ) -> Decision {
        guard isSameTrack else {
            return Decision(position: max(0, reportedPosition ?? 0), didReanchor: true)
        }
        let estimated = current.interpolatedPosition(at: now)
        guard let reported = reportedPosition else {
            return Decision(position: estimated, didReanchor: false)
        }
        let reportedClamped = max(0, reported)
        if reportedPlayback != current.playbackState {
            return Decision(position: reportedClamped, didReanchor: true)
        }
        let delta = reportedClamped - estimated
        if delta < -backwardJumpThreshold || abs(delta) > driftThreshold {
            return Decision(position: reportedClamped, didReanchor: true)
        }
        return Decision(position: estimated, didReanchor: false)
    }
}

extension NowPlayingState {
    /// Freezes the clock at the current interpolated position. Time spent paused is never counted.
    public func pausing(at now: Date = Date()) -> NowPlayingState {
        var copy = self
        copy.anchorPosition = interpolatedPosition(at: now)
        copy.anchorDate = now
        copy.playbackState = .paused
        return copy
    }

    /// Resumes from the frozen position: the anchor date moves to `now`, so the pause gap is dropped.
    public func resuming(at now: Date = Date()) -> NowPlayingState {
        var copy = self
        if playbackState != .playing {
            copy.anchorPosition = interpolatedPosition(at: now)
        }
        copy.anchorDate = now
        copy.playbackState = .playing
        return copy
    }

    public func reanchored(to position: TimeInterval, at now: Date = Date()) -> NowPlayingState {
        var copy = self
        copy.anchorPosition = max(0, position)
        copy.anchorDate = now
        return copy
    }
}

// MARK: - Lyric line cursor & transition identity

/// How the active lyric changed between two evaluations.
public enum LyricLineChange: Equatable, Sendable {
    /// Same line (per-tick update, pause/resume): no transition, no re-mount.
    case unchanged
    /// Natural progression to the very next line of the same track: slide-up transition.
    case advanced
    /// Seek, Back/restart, multi-line jump, interlude start or track change: swap cleanly, no queued slides.
    case jumped
}

/// Deterministic, stateless-per-call tracker of the active lyric line.
/// Uses binary search on every evaluation, so it can move backwards as freely as forwards.
public struct LyricLineCursor: Equatable, Sendable {
    public private(set) var trackKey: String?
    public private(set) var lineIndex: Int?
    public private(set) var lastChange: LyricLineChange = .unchanged

    public init() {}

    /// Identity used for `.id(...)` on the lyric line view: changes only when the track or line changes.
    public var transitionKey: String {
        LyricLineCursor.transitionKey(trackKey: trackKey, lineIndex: lineIndex)
    }

    public static func transitionKey(trackKey: String?, lineIndex: Int?) -> String {
        "lyric|\(trackKey ?? "-")|\(lineIndex.map(String.init) ?? "none")"
    }

    @discardableResult
    public mutating func update(
        trackKey: String?,
        lines: [LyricLine],
        position: TimeInterval,
        offset: TimeInterval = 0
    ) -> LyricLineChange {
        let newIndex: Int?
        if lines.isEmpty || trackKey == nil {
            newIndex = nil
        } else {
            newIndex = LRCParser.activeLineIndex(in: lines, at: max(0, position + offset))
        }

        let change: LyricLineChange
        if trackKey == self.trackKey && newIndex == self.lineIndex {
            change = .unchanged
        } else if trackKey == self.trackKey, let new = newIndex,
                  (self.lineIndex.map { new == $0 + 1 } ?? (new == 0)) {
            // Next line, or the very first line appearing after the intro.
            change = .advanced
        } else {
            change = .jumped
        }

        self.trackKey = trackKey
        self.lineIndex = newIndex
        if change != .unchanged {
            lastChange = change
        }
        return change
    }

    public mutating func reset() {
        trackKey = nil
        lineIndex = nil
        lastChange = .jumped
    }
}

public enum LyricTransitionTiming {
    public static let standardDuration: TimeInterval = 0.28
    public static let minimumDuration: TimeInterval = 0.10

    /// Slide duration for the line that starts at `lines[index]`: shortened for rapid-fire lines
    /// so the previous slide always finishes before the next one starts (no ghost overlap).
    public static func duration(forLineAt index: Int?, in lines: [LyricLine]) -> TimeInterval {
        guard let index, index >= 0, index < lines.count else { return standardDuration }
        var gaps: [TimeInterval] = []
        if index > 0 { gaps.append(lines[index].time - lines[index - 1].time) }
        if index + 1 < lines.count { gaps.append(lines[index + 1].time - lines[index].time) }
        guard let gap = gaps.filter({ $0 > 0 }).min() else { return standardDuration }
        return min(standardDuration, max(minimumDuration, gap * 0.45))
    }
}

// MARK: - Lyrics request gate (anti-race for LRCLIB fetches)

/// Monotonic token gate: a lyrics response is applied only if it belongs to the latest request
/// AND the track it was requested for is still the active track.
public struct LyricsRequestGate: Equatable, Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var trackKey: String?

    public init() {}

    public mutating func begin(trackKey: String) -> UInt64 {
        generation &+= 1
        self.trackKey = trackKey
        return generation
    }

    public mutating func invalidate() {
        generation &+= 1
        trackKey = nil
    }

    public func accepts(token: UInt64, trackKey: String, activeTrackKey: String?) -> Bool {
        token == generation && trackKey == self.trackKey && activeTrackKey == trackKey
    }
}

// MARK: - Live strip content identity

/// What the compact live strip is showing. Each kind has its own stable identity so that
/// per-second content (timer countdown, clock) updates in place and never re-triggers a slide.
public enum LiveStripKind: String, Equatable, Sendable {
    case timer
    case deadline
    case lyric
    case track
    case weather
    case dueToday
    case clock

    /// Kinds whose digits tick: render with monospaced digits and update in place.
    public var isTickingNumeric: Bool {
        self == .timer || self == .clock
    }
}

public struct LiveStripContent: Equatable, Sendable {
    public let kind: LiveStripKind
    public let text: String
    /// Stable view identity. Changes only when what is shown changes meaning (new line, new track,
    /// timer started), never on a per-second digit update.
    public let transitionKey: String
}

public struct LiveStripInput: Equatable, Sendable {
    public var timerRunning: Bool = false
    public var timerPhaseName: String = ""
    public var timerRemainingText: String = ""
    public var urgentDeadlineTitle: String?
    public var isMusicPlaying: Bool = false
    public var showsLyrics: Bool = false
    public var trackKey: String?
    public var trackTitle: String = ""
    public var trackArtist: String = ""
    public var lyricLineIndex: Int?
    public var lyricLineText: String?
    public var weatherText: String?
    public var dueTodayCount: Int = 0
    public var clockText: String = ""

    public init() {}
}

public enum LiveStripResolver {
    public static func resolve(_ input: LiveStripInput) -> LiveStripContent {
        if input.timerRunning {
            return LiveStripContent(
                kind: .timer,
                text: "\(input.timerPhaseName) · \(input.timerRemainingText)",
                transitionKey: "timer|\(input.timerPhaseName)"
            )
        }
        if let title = input.urgentDeadlineTitle {
            return LiveStripContent(kind: .deadline, text: "Due soon: \(title)", transitionKey: "deadline|\(title)")
        }
        if input.isMusicPlaying {
            let trackText = input.trackArtist.isEmpty ? input.trackTitle : "\(input.trackTitle) · \(input.trackArtist)"
            if input.showsLyrics, let index = input.lyricLineIndex {
                // Interlude / empty synced line: show the track, but keep the line identity so the
                // previous lyric is replaced exactly once instead of lingering.
                let lineText = input.lyricLineText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return LiveStripContent(
                    kind: .lyric,
                    text: lineText.isEmpty ? trackText : lineText,
                    transitionKey: LyricLineCursor.transitionKey(trackKey: input.trackKey, lineIndex: index)
                )
            }
            if input.trackKey != nil {
                return LiveStripContent(kind: .track, text: trackText, transitionKey: "track|\(input.trackKey ?? "")")
            }
        }
        if let weather = input.weatherText {
            return LiveStripContent(kind: .weather, text: weather, transitionKey: "weather")
        }
        if input.dueTodayCount > 0 {
            return LiveStripContent(kind: .dueToday, text: "\(input.dueTodayCount) due today", transitionKey: "dueToday")
        }
        return LiveStripContent(kind: .clock, text: input.clockText, transitionKey: "clock")
    }
}
