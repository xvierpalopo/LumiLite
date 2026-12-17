import Foundation
import Observation

public enum StudySyncTransition: String, Codable, Equatable, Sendable {
    case start
    case pause
    case resume
    case finish
}

public struct ActiveLocalStudySession: Codable, Equatable, Sendable {
    public let id: String
    public let mode: StudyTimerMode
    public var label: String
    public var subject: String?
    public var groupId: String?
    public var together: Bool
    public let startedAt: Date
    public var activeSegmentStartedAt: Date?
    public var accumulatedSeconds: TimeInterval
    public var flushedMinutesToDay: Int

    public init(
        id: String = UUID().uuidString,
        mode: StudyTimerMode,
        label: String,
        subject: String? = nil,
        groupId: String? = nil,
        together: Bool = false,
        startedAt: Date = Date(),
        activeSegmentStartedAt: Date? = Date(),
        accumulatedSeconds: TimeInterval = 0,
        flushedMinutesToDay: Int = 0
    ) {
        self.id = id
        self.mode = mode
        self.label = label
        self.subject = subject
        self.groupId = groupId
        self.together = together
        self.startedAt = startedAt
        self.activeSegmentStartedAt = activeSegmentStartedAt
        self.accumulatedSeconds = max(0, accumulatedSeconds)
        self.flushedMinutesToDay = max(0, flushedMinutesToDay)
    }

    public var isPaused: Bool {
        activeSegmentStartedAt == nil
    }

    public func totalElapsedSeconds(at now: Date = Date()) -> TimeInterval {
        if let segmentStart = activeSegmentStartedAt {
            return accumulatedSeconds + max(0, now.timeIntervalSince(segmentStart))
        }
        return accumulatedSeconds
    }
}

private struct LocalStudyTrackerSnapshot: Codable {
    var privacy: SocialPrivacySettings
    var daysByKey: [String: StudyDayRecord]
    var sessions: [StudySessionRecord]
    var activeSession: ActiveLocalStudySession?

    init(
        privacy: SocialPrivacySettings = SocialPrivacySettings(),
        daysByKey: [String: StudyDayRecord] = [:],
        sessions: [StudySessionRecord] = [],
        activeSession: ActiveLocalStudySession? = nil
    ) {
        self.privacy = privacy
        self.daysByKey = daysByKey
        self.sessions = sessions
        self.activeSession = activeSession
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.privacy = (try? container.decodeIfPresent(SocialPrivacySettings.self, forKey: .privacy)) ?? SocialPrivacySettings()
        self.daysByKey = (try? container.decodeIfPresent([String: StudyDayRecord].self, forKey: .daysByKey)) ?? [:]
        self.sessions = (try? container.decodeIfPresent([StudySessionRecord].self, forKey: .sessions)) ?? []
        self.activeSession = try? container.decodeIfPresent(ActiveLocalStudySession.self, forKey: .activeSession)
    }
}

/// Local-first JSON study tracker persisted in `~/Library/Application Support/LumiLite/study-tracker.json`.
/// Works 100% offline across all campuses with zero background timers.
/// Emits server sync callbacks ONLY at transition points (`start`, `pause`, `resume`, `finish`)
/// and ONLY when `privacy.shareStudy == true` and `minutes > 0`.
@MainActor
@Observable
public final class LocalStudyTrackerStore {
    public private(set) var privacy: SocialPrivacySettings = SocialPrivacySettings()
    public private(set) var daysByKey: [String: StudyDayRecord] = [:]
    public private(set) var sessions: [StudySessionRecord] = []
    public private(set) var activeSession: ActiveLocalStudySession?

    /// Invoked strictly on `start`/`pause`/`resume`/`finish` when `privacy.shareStudy == true` and `dayRecord.minutes > 0`.
    public var onStudySyncTransition: (@Sendable (StudySyncTransition, StudyDayRecord, StudySessionRecord?) async -> Void)?

    private let fileURL: URL
    private let calendar: Calendar

    public init(
        directoryURL: URL? = nil,
        fileName: String = "study-tracker.json",
        calendar: Calendar = .current
    ) {
        self.calendar = calendar
        let resolvedDir: URL
        if let directoryURL {
            resolvedDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            resolvedDir = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
        self.fileURL = resolvedDir.appendingPathComponent(fileName)
        loadFromDisk()
    }

    public var storageFileURL: URL { fileURL }

    /// Lumi keeps up to 1000 finished sessions (`di.study.history`, `Yc = 1e3`).
    public static let historyLimit = 1000

    /// Study › History `Clear`: drops the session list; day totals, streak and charts stay.
    public func clearHistory() {
        guard !sessions.isEmpty else { return }
        sessions = []
        persistToDisk()
    }

    public func updatePrivacy(_ update: (inout SocialPrivacySettings) -> Void) {
        var next = privacy
        update(&next)
        guard next != privacy else { return }
        privacy = next
        persistToDisk()
    }

    public func setShareStudy(_ enabled: Bool) {
        updatePrivacy { $0.shareStudy = enabled }
    }

    public func setReadReceipts(_ enabled: Bool) {
        updatePrivacy { $0.readReceipts = enabled }
    }

    public func setShareSsoName(_ enabled: Bool) {
        updatePrivacy { $0.shareSsoName = enabled }
    }

    public func shouldEmitRemoteSync(for record: StudyDayRecord) -> Bool {
        privacy.shareStudy && record.minutes > 0
    }

    // MARK: - Transition-Driven Study Tracking

    public func startSession(
        mode: StudyTimerMode,
        label: String = "Focus",
        subject: String? = nil,
        groupId: String? = nil,
        together: Bool = false,
        userId: String = "local",
        now: Date = Date()
    ) {
        if activeSession != nil {
            _ = finishSession(userId: userId, now: now)
        }
        let cleanedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSubject = subject?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSubject = (cleanedSubject?.isEmpty == false) ? cleanedSubject : nil
        activeSession = ActiveLocalStudySession(
            mode: mode,
            label: cleanedLabel.isEmpty ? "Focus" : String(cleanedLabel.prefix(60)),
            subject: normalizedSubject,
            groupId: groupId,
            together: together,
            startedAt: now,
            activeSegmentStartedAt: now,
            accumulatedSeconds: 0,
            flushedMinutesToDay: 0
        )
        persistToDisk()

        let dayKey = SocialDateCodec.dayKey(for: now, calendar: calendar)
        if let record = recordForSync(dayKey: dayKey, userId: userId) {
            emitSyncIfAllowed(transition: .start, dayRecord: record, finishedSession: nil)
        }
    }

    public func pauseSession(userId: String = "local", now: Date = Date()) {
        guard var current = activeSession, let segmentStart = current.activeSegmentStartedAt else {
            return
        }
        current.accumulatedSeconds += max(0, now.timeIntervalSince(segmentStart))
        current.activeSegmentStartedAt = nil

        let totalMinutes = Int(current.accumulatedSeconds / 60.0)
        let deltaMinutes = max(0, totalMinutes - current.flushedMinutesToDay)
        if deltaMinutes > 0 {
            addMinutesAcrossMidnight(deltaMinutes, subject: current.subject, from: segmentStart, to: now, userId: userId)
            current.flushedMinutesToDay += deltaMinutes
        }

        activeSession = current
        persistToDisk()

        let dayKey = SocialDateCodec.dayKey(for: now, calendar: calendar)
        if let record = recordForSync(dayKey: dayKey, userId: userId) {
            emitSyncIfAllowed(transition: .pause, dayRecord: record, finishedSession: nil)
        }
    }

    public func resumeSession(userId: String = "local", now: Date = Date()) {
        guard var current = activeSession, current.activeSegmentStartedAt == nil else {
            return
        }
        current.activeSegmentStartedAt = now
        activeSession = current
        persistToDisk()

        let dayKey = SocialDateCodec.dayKey(for: now, calendar: calendar)
        if let record = recordForSync(dayKey: dayKey, userId: userId) {
            emitSyncIfAllowed(transition: .resume, dayRecord: record, finishedSession: nil)
        }
    }

    @discardableResult
    public func finishSession(
        note: String? = nil,
        userId: String = "local",
        now: Date = Date()
    ) -> StudySessionRecord? {
        guard var current = activeSession else { return nil }
        let activeSegmentStart = current.activeSegmentStartedAt
        if let segmentStart = activeSegmentStart {
            current.accumulatedSeconds += max(0, now.timeIntervalSince(segmentStart))
            current.activeSegmentStartedAt = nil
        }

        let totalMinutes = Int(((current.accumulatedSeconds + 1.0) / 60.0).rounded(.down))
        let remainingDelta = max(0, totalMinutes - current.flushedMinutesToDay)
        if remainingDelta > 0 {
            addMinutesAcrossMidnight(
                remainingDelta,
                subject: current.subject,
                from: activeSegmentStart ?? current.startedAt,
                to: now,
                userId: userId
            )
            current.flushedMinutesToDay += remainingDelta
        }

        var completedRecord: StudySessionRecord? = nil
        if totalMinutes >= 1 {
            let record = StudySessionRecord(
                id: current.id,
                userId: userId,
                mode: current.mode,
                label: current.label,
                startedAt: current.startedAt,
                endedAt: now,
                minutes: totalMinutes,
                together: current.together,
                groupId: current.groupId,
                note: note
            )
            sessions.insert(record, at: 0)
            if sessions.count > Self.historyLimit {
                sessions = Array(sessions.prefix(Self.historyLimit))
            }
            completedRecord = record
        }

        activeSession = nil
        persistToDisk()

        let dayKey = SocialDateCodec.dayKey(for: now, calendar: calendar)
        if let record = recordForSync(dayKey: dayKey, userId: userId) {
            emitSyncIfAllowed(transition: .finish, dayRecord: record, finishedSession: completedRecord)
        }

        return completedRecord
    }

    public func logManualMinutes(
        _ minutes: Int,
        subject: String? = nil,
        label: String = "Study",
        userId: String = "local",
        on date: Date = Date()
    ) {
        guard minutes > 0 else { return }
        addMinutesInternal(minutes, subject: subject, on: date, userId: userId)
        let session = StudySessionRecord(
            userId: userId,
            mode: .stopwatch,
            label: label,
            startedAt: date.addingTimeInterval(-Double(minutes * 60)),
            endedAt: date,
            minutes: minutes
        )
        sessions.insert(session, at: 0)
        if sessions.count > Self.historyLimit {
            sessions = Array(sessions.prefix(Self.historyLimit))
        }
        persistToDisk()

        let dayKey = SocialDateCodec.dayKey(for: date, calendar: calendar)
        if let record = recordForSync(dayKey: dayKey, userId: userId) {
            emitSyncIfAllowed(transition: .finish, dayRecord: record, finishedSession: session)
        }
    }

    // MARK: - Stats & Streak Computation

    public func computeStats(now: Date = Date()) -> StudyStreakStats {
        let minutesByDay = daysByKey.mapValues(\.minutes)
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = SocialDateCodec.dayKey(for: todayStart, calendar: calendar)
        let todayMinutes = minutesByDay[todayKey] ?? 0

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "en_US_POSIX")
        weekdayFormatter.dateFormat = "EEE"

        var last7: [DailyStudyPoint] = []
        var weekTotal = 0
        for offset in stride(from: -6, through: 0, by: 1) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: todayStart) else { continue }
            let key = SocialDateCodec.dayKey(for: date, calendar: calendar)
            let mins = minutesByDay[key] ?? 0
            weekTotal += mins
            last7.append(
                DailyStudyPoint(
                    day: key,
                    weekdayShort: weekdayFormatter.string(from: date),
                    minutes: mins,
                    isToday: offset == 0
                )
            )
        }

        var monthTotal = 0
        for offset in stride(from: -29, through: 0, by: 1) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: todayStart) else { continue }
            let key = SocialDateCodec.dayKey(for: date, calendar: calendar)
            monthTotal += minutesByDay[key] ?? 0
        }

        let currentStreak = StudyLeaderboardCalculator.currentStreak(
            minutesByDay: minutesByDay,
            now: now,
            calendar: calendar
        )
        let longestStreak = StudyLeaderboardCalculator.longestStreak(
            minutesByDay: minutesByDay,
            calendar: calendar
        )

        return StudyStreakStats(
            currentStreakDays: currentStreak,
            longestStreakDays: max(longestStreak, currentStreak),
            todayMinutes: todayMinutes,
            weekMinutes: weekTotal,
            monthMinutes: monthTotal,
            last7Days: last7
        )
    }

    public func allDayRecords(userId: String = "local") -> [StudyDayRecord] {
        daysByKey.values.map { record in
            StudyDayRecord(
                userId: userId,
                day: record.day,
                minutes: record.minutes,
                subjects: record.subjects
            )
        }.sorted { $0.day < $1.day }
    }

    /// Reconciles an orphaned `activeSession` loaded from disk when no timer is running (e.g. after crash/quit).
    /// Flushes only previously accumulated time without fabricating elapsed time across the offline gap.
    public func reconcileStaleActiveSession(userId: String = "local") {
        guard var stale = activeSession else { return }
        stale.activeSegmentStartedAt = nil
        let endedAt = stale.startedAt.addingTimeInterval(stale.accumulatedSeconds)
        let totalMinutes = Int(stale.accumulatedSeconds / 60.0)
        let remainingDelta = max(0, totalMinutes - stale.flushedMinutesToDay)
        if remainingDelta > 0 {
            addMinutesAcrossMidnight(remainingDelta, subject: stale.subject, from: stale.startedAt, to: endedAt, userId: userId)
            stale.flushedMinutesToDay += remainingDelta
        }
        if totalMinutes >= 1 {
            let record = StudySessionRecord(
                id: stale.id,
                userId: userId,
                mode: stale.mode,
                label: stale.label,
                startedAt: stale.startedAt,
                endedAt: endedAt,
                minutes: totalMinutes,
                together: stale.together,
                groupId: stale.groupId,
                note: nil
            )
            sessions.insert(record, at: 0)
            if sessions.count > Self.historyLimit {
                sessions = Array(sessions.prefix(Self.historyLimit))
            }
        }
        activeSession = nil
        persistToDisk()
    }

    // MARK: - Private Helpers

    private func addMinutesAcrossMidnight(
        _ deltaMinutes: Int,
        subject: String?,
        from segmentStart: Date,
        to end: Date,
        userId: String
    ) {
        guard deltaMinutes > 0 else { return }
        guard end > segmentStart, !calendar.isDate(segmentStart, inSameDayAs: end) else {
            addMinutesInternal(deltaMinutes, subject: subject, on: end, userId: userId)
            return
        }

        var slices: [(dayStart: Date, seconds: TimeInterval)] = []
        var cursor = segmentStart
        while cursor < end {
            let dayStart = calendar.startOfDay(for: cursor)
            guard let nextMidnight = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                slices.append((dayStart, end.timeIntervalSince(cursor)))
                break
            }
            let sliceEnd = min(end, nextMidnight)
            let sec = max(0, sliceEnd.timeIntervalSince(cursor))
            if sec > 0 {
                slices.append((dayStart, sec))
            }
            cursor = sliceEnd
        }

        let totalSeconds = slices.reduce(0.0) { $0 + $1.seconds }
        guard totalSeconds > 0, !slices.isEmpty else {
            addMinutesInternal(deltaMinutes, subject: subject, on: end, userId: userId)
            return
        }

        var allocated = 0
        for (index, slice) in slices.enumerated() {
            let mins: Int
            if index == slices.count - 1 {
                mins = max(0, deltaMinutes - allocated)
            } else {
                mins = max(0, min(deltaMinutes - allocated, Int((Double(deltaMinutes) * (slice.seconds / totalSeconds)).rounded())))
            }
            if mins > 0 {
                addMinutesInternal(mins, subject: subject, on: slice.dayStart, userId: userId)
                allocated += mins
            }
        }
    }

    private func addMinutesInternal(_ minutes: Int, subject: String?, on date: Date, userId: String) {
        let key = SocialDateCodec.dayKey(for: date, calendar: calendar)
        var existing = daysByKey[key] ?? StudyDayRecord(userId: userId, day: key, minutes: 0, subjects: [:])
        existing.minutes += minutes
        if let subject, !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = String(subject.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            existing.subjects[clean, default: 0] += minutes
        }
        daysByKey[key] = existing
    }

    private func recordForSync(dayKey: String, userId: String) -> StudyDayRecord? {
        guard let existing = daysByKey[dayKey], existing.minutes > 0 else {
            return nil
        }
        return StudyDayRecord(
            userId: userId,
            day: existing.day,
            minutes: existing.minutes,
            subjects: existing.subjects
        )
    }

    private func emitSyncIfAllowed(
        transition: StudySyncTransition,
        dayRecord: StudyDayRecord,
        finishedSession: StudySessionRecord?
    ) {
        guard shouldEmitRemoteSync(for: dayRecord), let callback = onStudySyncTransition else {
            return
        }
        Task {
            await callback(transition, dayRecord, finishedSession)
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(LocalStudyTrackerSnapshot.self, from: data) else {
            return
        }
        self.privacy = snapshot.privacy
        self.daysByKey = snapshot.daysByKey
        self.sessions = snapshot.sessions
        self.activeSession = snapshot.activeSession
        if self.activeSession != nil {
            reconcileStaleActiveSession()
        }
    }

    private func persistToDisk() {
        let dir = fileURL.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        let snapshot = LocalStudyTrackerSnapshot(
            privacy: privacy,
            daysByKey: daysByKey,
            sessions: sessions,
            activeSession: activeSession
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
