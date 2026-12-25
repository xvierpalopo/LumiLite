import AppKit
import Foundation
import LumiLiteCore
import Observation
import SwiftUI

@MainActor
@Observable
public final class NotchViewModel {
    // MARK: - Core Stores & Monitors
    public let settingsStore: SettingsStore
    public let volumeMonitor: VolumeMonitor
    public let batteryMonitor: BatteryMonitor
    public let lockKeyMonitor: LockKeyMonitor
    public let nowPlayingMonitor: NowPlayingMonitor
    public let weatherMonitor: WeatherMonitor
    public let pomodoroTimer: PomodoroTimer
    /// Timer | Pomodoro | Stopwatch + Study sessions, mutually exclusive like Lumi.
    public let focusSession: FocusSessionCoordinator
    /// People pages: E2EE chat, groups, invites, profile edits, calls (Batch 5D).
    public let peopleCoordinator: PeopleCoordinator
    let peopleSounds = PeopleSoundPlayer()

    /// Settings › Sound › Message sound preview (same ping as an incoming message).
    public func previewMessageSound() {
        peopleSounds.message(volume: settings.soundVolume)
    }
    public let fileShelfStore: FileShelfStore
    public let pinnedAppsStore: PinnedAppsStore
    public let clipboardStore: ClipboardHistoryStore
    public let todoStore: TodoStore
    public let notesStore: NotesStore
    public let deadlineStore: DeadlineStore
    public let soundPlayer: SoundEffectPlayer
    public let socialCoordinator: SocialCoordinator
    public let unifiedSSOSyncService: UnifiedCampusSSOSyncService
    /// Campus tab state beyond deadlines/schedule: SIBANGKU, Inbox, grades, forum, rename, TA.
    public let campusHub: CampusHubStore
    public let idleEyeMicroAnimator: LumiIdleEyeMicroAnimator
    public var studyTracker: LocalStudyTrackerStore { socialCoordinator.studyTracker }
    public var socialAuthClient: SeeLumiAuthClient { socialCoordinator.authClient }
    public var socialClient: SeeLumiSocialClient { socialCoordinator.socialClient }
    public var socialRealtimeClient: SeeLumiRealtimeClient { socialCoordinator.realtimeClient }

    public private(set) var uiLMSProvider: UIAggregatedLMSProvider?
    public private(set) var moodleLMSProvider: MoodleLMSProvider?
    public private(set) var itbLMSProvider: ITBAggregatedLMSProvider?
    public var lmsProvider: any LMSProvider {
        if let uiLMSProvider { return uiLMSProvider }
        if let itbLMSProvider { return itbLMSProvider }
        return moodleLMSProvider ?? SceleUIProvider(tokenStore: GatedLMSTokenStore(), credentialRestore: .background)
    }
    /// Lumi `fresh` on the Campus dock icon: Exams is offered here and its seats changed since last opened.
    public var isCampusExamsFresh: Bool {
        campusHub.isExamsFresh && CampusSubPage.visiblePages(
            campus: settings.campusProfile,
            uiFacultyMode: settings.uiFacultyMode,
            hiddenPages: settings.hiddenPages
        ).contains(.exams)
    }
    public var isLMSConnected: Bool {
        if let uiLMSProvider { return uiLMSProvider.isConnected }
        if let itbLMSProvider { return itbLMSProvider.isConnected }
        return moodleLMSProvider?.isConnected ?? false
    }
    /// All LMS deadlines as synced (including TA courses and items removed from Due).
    public var rawLMSDeadlines: [AcademicDeadline] {
        if let uiLMSProvider { return uiLMSProvider.deadlines }
        if let itbLMSProvider { return itbLMSProvider.deadlines }
        return moodleLMSProvider?.deadlines ?? []
    }
    /// Same as `activeClassSessions` / `activeLMSDeadlines` with renamed courses (Today, Calendar, To-Do, reminders).
    public var displayClassSessions: [ClassSession] { campusHub.customization.state.aliased(activeClassSessions) }
    public var displayLMSDeadlines: [AcademicDeadline] { campusHub.customization.state.aliased(activeLMSDeadlines) }
    public var lmsProviderLastSyncedAt: Date? {
        if let uiLMSProvider { return uiLMSProvider.lastSyncedAt }
        if let itbLMSProvider { return itbLMSProvider.lastSyncedAt }
        return moodleLMSProvider?.lastSyncedAt
    }
    /// Student-facing deadlines: TA courses, hidden courses and "Remove from Due" items are excluded,
    /// so they never reach Today, briefings, the pill or `DeadlineAlertState`.
    public var activeLMSDeadlines: [AcademicDeadline] {
        campusHub.studentDeadlines(rawLMSDeadlines)
    }
    public var activeLMSAccountFullName: String? {
        if let uiLMSProvider { return uiLMSProvider.accountFullName }
        if let itbLMSProvider { return itbLMSProvider.accountFullName }
        return moodleLMSProvider?.accountFullName
    }

    public private(set) var scheduleProvider: any ScheduleProvider
    /// Weekly schedule as synced from SLCM / SIMASTER / SIX.
    public var rawClassSessions: [ClassSession] {
        if let identifiable = scheduleProvider as? any CampusIdentifiable {
            return identifiable.cachedSessions
        }
        return cachedClassSessions
    }
    /// Schedule after "Not my class", parallel-class picks, hidden courses and manual classes.
    public var activeClassSessions: [ClassSession] {
        campusHub.effectiveSessions(rawClassSessions)
    }
    public var isScheduleSynced: Bool {
        if case .connected = scheduleProvider.connectionState {
            return true
        }
        if let identifiable = scheduleProvider as? any CampusIdentifiable, identifiable.lastSyncedAt != nil {
            return true
        }
        return !activeClassSessions.isEmpty
    }
    public var scheduleSyncError: String? {
        if let identifiable = scheduleProvider as? any CampusIdentifiable,
           let err = identifiable.lastError,
           !err.isEmpty {
            return err
        }
        if case .error(let msg) = scheduleProvider.connectionState, !msg.isEmpty {
            return msg
        }
        return nil
    }
    public var scheduleLastSyncedAt: Date? {
        (scheduleProvider as? any CampusIdentifiable)?.lastSyncedAt
    }
    public var scheduleProviderName: String {
        scheduleProvider.providerName
    }
    public var scheduleParseDiagnostics: ScheduleParseDiagnostics? {
        (scheduleProvider as? SimasterUGMProvider)?.lastParseDiagnostics
    }

    // MARK: - Presentation & UI State
    public var isExpanded: Bool = false {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var isPeeking: Bool = false {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var isHoveringNotch: Bool = false {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var isFileDropOverlayVisible: Bool = false
    public var activeAlert: NotchAlertKind? = nil {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var activeBriefing: BriefingCardState? = nil {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var selectedPage: LumiPage = .media
    public var navigationDirection: Int = 1
    public var lastPageByGroup: [NavGroup: LumiPage] = [
        .home: .media,
        .campus: .deadlines,
        .focus: .timer,
        .social: .social,
        .files: .shelf,
        .settings: .settings
    ]
    public var pinToastMessage: String? = nil
    public var friendStudyToastMessage: String? = nil
    public var lastProfileSwitchNotice: String? = nil
    public var lumiCursorOffset: CGPoint = .zero
    public var currentMinuteDate: Date = Date()
    public var hardwareMetrics: NotchHardwareMetrics = NotchHardwareMetrics.from(screen: NotchHardwareMetrics.preferredScreen())
    public var fittedContentHeight: CGFloat? = nil
    public var currentScreenWidth: CGFloat = NotchHardwareMetrics.preferredScreen()?.frame.width ?? 1512
    public var currentScreenHeight: CGFloat = NotchHardwareMetrics.preferredScreen()?.frame.height ?? 982
    public var canvasVerticalAnchor: NotchCanvasVerticalAnchor = .top
    public var isDraggingPanel: Bool = false {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var isPanelVisible: Bool = true {
        didSet {
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }
    public var selectedAcademicSubTab: AcademicHubSubTab = .tasks
    public var dragPreviewPosition: (posX: Double, posY: Double)? = nil
    public var simulatedDeadlineState: DeadlineAlertState? = nil
    public private(set) var liveDeadlineAlertState: DeadlineAlertState? = nil
    public private(set) var cachedClassSessions: [ClassSession] = []

    public var hasIncomingCall: Bool {
        peopleCoordinator.hasIncomingCall
    }

    public var effectiveLumiCalm: Bool {
        settings.lumiCalm || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public var isSystemSuspended: Bool {
        isScreenAsleep || isScreenLocked
    }

    public var isSmartModeTucked: Bool {
        settings.smartMode
            && !isExpanded
            && !isPeeking
            && activeAlert == nil
            && activeBriefing == nil
            && !isHoveringNotch
            && !isDraggingPanel
    }

    public var isInActiveClassSession: Bool {
        let cal = Calendar.current
        let now = currentMinuteDate
        let todayWeekday = cal.component(.weekday, from: now)
        let nowMinutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return displayClassSessions.contains { session in
            guard session.weekday == todayWeekday else { return false }
            let start = session.startHour * 60 + session.startMinute
            let end = session.endHour * 60 + session.endMinute
            return nowMinutes >= start && nowMinutes < end
        }
    }

    public var isClassModeMuted: Bool {
        settings.classMode && isInActiveClassSession
    }

    public var effectiveDeadlineAlertState: DeadlineAlertState? {
        if let simulatedDeadlineState { return simulatedDeadlineState }
        if isLMSConnected { return liveDeadlineAlertState }
        return nil
    }

    public var shouldRunIdleMascotMicroAnimation: Bool {
        return !isSystemSuspended
            && isPanelVisible
            && settings.lumi
            && !isExpanded
            && !isPeeking
            && activeAlert == nil
            && activeBriefing == nil
            && !isHoveringNotch
            && !isDraggingPanel
            && !effectiveLumiCalm
            && !isSmartModeTucked
    }

    public func syncIdleEyeMicroAnimator() {
        let isSideDocked: Bool = {
            if case .sideDocked = currentLayout.dockMode { return true }
            return false
        }()
        let isShowingIdleEyes = settings.lumi && (isSideDocked || !hasActiveLiveStrip)
        let isIdleState = !isExpanded
            && !isPeeking
            && activeAlert == nil
            && activeBriefing == nil
            && !isDraggingPanel
        idleEyeMicroAnimator.updateState(
            isVisible: shouldRunIdleMascotMicroAnimation && isShowingIdleEyes,
            isIdle: isIdleState,
            isCalm: effectiveLumiCalm,
            isCursorHovering: isHoveringNotch
        )
    }

    private func syncEqualizerPowerGate() {
        EqualizerPowerGate.shared.isSuppressed = isSystemSuspended || !isPanelVisible || isSmartModeTucked
    }

    // MARK: - Window Coordinator Hooks
    public var onPanelOriginChanged: (() -> Void)?
    public var onCapsuleGeometryChanged: (() -> Void)?
    public var onAlertDismissed: (() -> Void)?
    public var onRequestExpand: ((LumiPage?) -> Void)?
    public var onRequestCollapse: (() -> Void)?
    public var onFullscreenPolicyChanged: ((Bool) -> Void)?
    public var onCursorTrackingPolicyChanged: ((Bool) -> Void)?

    private var dragStartScreenPoint: CGPoint? = nil
    private var dragStartSettingsPos: (posX: Double, posY: Double) = (0, 0)
    private var pendingAlertWorkItem: DispatchWorkItem?
    private var alertDismissWorkItem: DispatchWorkItem?
    private var pinToastWorkItem: DispatchWorkItem?
    private var friendStudyToastWorkItem: DispatchWorkItem?
    private var minuteTimer: Timer?
    private var isMonitorsStarted = false
    private var isScreenAsleep = false
    private var isScreenLocked = false
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var screensSleepObserver: NSObjectProtocol?
    private var screensWakeObserver: NSObjectProtocol?
    private var screenLockObserver: NSObjectProtocol?
    private var screenUnlockObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?
    private var lastSleepTimestamp: Date?
    private var alertedDeadlineKeys: Set<String> = []
    private static let lastActiveDefaultsKey = "di.lastActive"
    private var cachedClockFormatter: DateFormatter?
    private var cachedClockFormatterKey: (AppLanguage, Bool)?
    private var cachedShortDateFormatter: DateFormatter?
    private var cachedShortDateFormatterLanguage: AppLanguage?

    public var settings: LumiSettings {
        get { settingsStore.settings }
        set { settingsStore.settings = newValue }
    }

    public init(
        settingsStore: SettingsStore? = nil,
        volumeMonitor: VolumeMonitor? = nil,
        batteryMonitor: BatteryMonitor? = nil,
        lockKeyMonitor: LockKeyMonitor? = nil,
        nowPlayingMonitor: NowPlayingMonitor? = nil,
        weatherMonitor: WeatherMonitor? = nil,
        pomodoroTimer: PomodoroTimer? = nil,
        fileShelfStore: FileShelfStore? = nil,
        pinnedAppsStore: PinnedAppsStore? = nil,
        clipboardStore: ClipboardHistoryStore? = nil,
        todoStore: TodoStore? = nil,
        notesStore: NotesStore? = nil,
        deadlineStore: DeadlineStore? = nil,
        soundPlayer: SoundEffectPlayer? = nil,
        socialCoordinator: SocialCoordinator? = nil,
        unifiedSSOSyncService: UnifiedCampusSSOSyncService? = nil
    ) {
        let store = settingsStore ?? SettingsStore()
        self.settingsStore = store
        self.volumeMonitor = volumeMonitor ?? VolumeMonitor()
        self.batteryMonitor = batteryMonitor ?? BatteryMonitor()
        self.lockKeyMonitor = lockKeyMonitor ?? LockKeyMonitor()
        self.nowPlayingMonitor = nowPlayingMonitor ?? NowPlayingMonitor()
        self.weatherMonitor = weatherMonitor ?? WeatherMonitor()
        self.pomodoroTimer = pomodoroTimer ?? PomodoroTimer(
            config: store.settings.pomodoro.toPomodoroConfig(soundEnabled: store.settings.uiSounds)
        )
        self.fileShelfStore = fileShelfStore ?? FileShelfStore()
        self.pinnedAppsStore = pinnedAppsStore ?? PinnedAppsStore()
        self.clipboardStore = clipboardStore ?? ClipboardHistoryStore()
        self.todoStore = todoStore ?? TodoStore()
        self.notesStore = notesStore ?? NotesStore()
        self.deadlineStore = deadlineStore ?? DeadlineStore()
        self.soundPlayer = soundPlayer ?? SoundEffectPlayer()
        self.socialCoordinator = socialCoordinator ?? SocialCoordinator(sessionRestore: .background)
        self.peopleCoordinator = PeopleCoordinator(social: self.socialCoordinator)
        self.focusSession = FocusSessionCoordinator(pomodoro: self.pomodoroTimer, tracker: self.socialCoordinator.studyTracker)
        self.focusSession.bindTodoStore(self.todoStore)
        self.unifiedSSOSyncService = unifiedSSOSyncService ?? UnifiedCampusSSOSyncService()
        self.campusHub = CampusHubStore(campus: store.settings.campusProfile, uiFacultyMode: store.settings.uiFacultyMode)
        self.campusHub.setUIFacultyMode(store.settings.uiFacultyMode)
        self.idleEyeMicroAnimator = LumiIdleEyeMicroAnimator()

        let initialCampus = store.settings.campusProfile
        switch initialCampus {
        case .ui:
            let ui = CampusProviderFactory.uiLMS(facultyMode: store.settings.uiFacultyMode)
            ui.applySettings(store.settings)
            self.uiLMSProvider = ui
            self.moodleLMSProvider = nil
            self.itbLMSProvider = nil
        case .ugm:
            self.uiLMSProvider = nil
            self.moodleLMSProvider = CampusProviderFactory.ugmLMS()
            self.itbLMSProvider = nil
        case .itb:
            self.uiLMSProvider = nil
            self.moodleLMSProvider = nil
            self.itbLMSProvider = CampusProviderFactory.itbLMS()
        }
        self.scheduleProvider = Self.makeScheduleProvider(for: initialCampus)

        bindMonitorEvents()
        bindPeople()
        bindActiveLMSProvider()
        applySettingsToSubsystems(store.settings)
        syncIdleEyeMicroAnimator()
    }

    private func bindPeople() {
        peopleCoordinator.settings = { [weak self] in self?.settings ?? LumiSettings() }
        peopleCoordinator.playMessageSound = { [weak self] in
            guard let self else { return }
            self.peopleSounds.message(volume: self.settings.soundVolume)
        }
        peopleCoordinator.ringtone = { [weak self] on in
            guard let self else { return }
            on ? self.peopleSounds.startRinging(volume: self.settings.soundVolume) : self.peopleSounds.stopRinging()
        }
        peopleCoordinator.calls.onJoinSound = { [weak self] in self?.peopleSounds.joined() }
        peopleCoordinator.calls.onLeaveSound = { [weak self] in self?.peopleSounds.left() }
        if socialCoordinator.readReceiptsEnabled != settings.readReceipts {
            let value = settings.readReceipts
            Task { await socialCoordinator.setReadReceipts(value, sync: false) }
        }
        // Settings › Calls: saved CoreAudio UIDs → device names the WebRTC engine matches; unplugged → system default.
        peopleCoordinator.calls.deviceIds = { [weak self] in
            guard let self else { return (nil, nil) }
            let mic = CallDeviceSelection.resolve(savedUID: self.settings.callMicId, in: AudioDeviceCatalog.devices(.input))
            let speaker = CallDeviceSelection.resolve(savedUID: self.settings.callSpeakerId, in: AudioDeviceCatalog.devices(.output))
            return (mic.engineLabel, speaker.engineLabel)
        }
        peopleCoordinator.onIncomingCallChanged = { [weak self] callerId in
            guard let self, callerId != nil else { return }
            self.handleIncomingDirectCall()
        }
        socialCoordinator.onFriendStartedStudying = { [weak self] _, message in
            guard let self else { return }
            self.presentFriendStartedStudyingToast(message)
        }
    }

    private func handleIncomingDirectCall() {
        guard !(settings.focusMute && isFocusing), !isClassModeMuted else { return }
        if !isExpanded {
            onRequestExpand?(.friends)
        }
    }

    public func presentFriendStartedStudyingToast(_ message: String) {
        guard !(settings.focusMute && isFocusing), !isClassModeMuted else { return }
        if !isExpanded && activeBriefing == nil {
            let subtitle = settings.language == .id ? "Sedang belajar sekarang" : "Studying now"
            showAlert(.status(title: message, subtitle: subtitle), duration: 3.0)
            return
        }
        friendStudyToastMessage = message
        friendStudyToastWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.friendStudyToastMessage = nil
            }
        }
        friendStudyToastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
    }

    private static func makeScheduleProvider(for campus: CampusProfile) -> any ScheduleProvider {
        CampusProviderFactory.schedule(for: campus)
    }

    // MARK: - Lifecycle

    public func startMonitors() {
        isMonitorsStarted = true
        volumeMonitor.start()
        batteryMonitor.start()
        nowPlayingMonitor.start()
        weatherMonitor.start()
        startActiveLMSBackgroundSync()
        socialCoordinator.connectRealtimeIfSignedIn()
        applySettingsToSubsystems(settings)
        scheduleMinuteClockTimer()
        installReturnBriefingObservers()
        installPowerAndAccessibilityObservers()
        evaluateLaunchBriefingIfNeeded()
        syncIdleEyeMicroAnimator()
        syncEqualizerPowerGate()
    }

    public func stopMonitors() {
        isMonitorsStarted = false
        unifiedSSOSyncService.cancel()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastActiveDefaultsKey)
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        removePowerAndAccessibilityObservers()
        pendingAlertWorkItem?.cancel()
        pendingAlertWorkItem = nil
        alertDismissWorkItem?.cancel()
        alertDismissWorkItem = nil
        pinToastWorkItem?.cancel()
        pinToastWorkItem = nil
        friendStudyToastWorkItem?.cancel()
        friendStudyToastWorkItem = nil
        friendStudyToastMessage = nil
        minuteTimer?.invalidate()
        minuteTimer = nil

        volumeMonitor.stop()
        batteryMonitor.stop()
        lockKeyMonitor.stop()
        nowPlayingMonitor.stop()
        weatherMonitor.stop()
        stopActiveLMSBackgroundSync()
        peopleCoordinator.shutdown()
        peopleSounds.stopRinging()
        socialCoordinator.realtimeClient.disconnect()
        focusSession.shutdown()
        pomodoroTimer.stop()
        clipboardStore.stop()
        idleEyeMicroAnimator.stopAndCancelAll()
        EqualizerPowerGate.shared.isSuppressed = true
    }

    // MARK: - Derived Presentation State & Layout

    public var isMusicPlaying: Bool {
        nowPlayingMonitor.state.playbackState == .playing && nowPlayingMonitor.state.track != nil
    }

    /// Priority order from lumi-ui-spec.md §1.2:
    /// 1. Active Pomodoro / Focus timer
    /// 2. Urgent deadline (-30m..+3h) if enabled
    /// 3. Active Playing Music / Live Synced Lyrics
    /// 4. Weather (if idle == .weather and snapshot available)
    /// Countdown or Pomodoro holds the shared timer slot (running or paused).
    public var isTimedSessionActive: Bool {
        focusSession.hasTimedSession
    }

    /// Something is actively counting study time (mutes alerts while focusing).
    public var isFocusing: Bool {
        focusSession.countdown.isRunning || pomodoroTimer.isRunning || focusSession.stopwatch.isRunning
    }

    /// Ring fraction for the 16 pt header ring (remaining / total).
    public var timedSessionFraction: Double {
        focusSession.countdown.isActive ? focusSession.countdown.fractionRemaining : pomodoroTimer.fractionRemaining
    }

    /// Lumi pill text parts: `Focus · {time} left`, `Break · …`, `Paused · …`, `Timer · …`.
    public var timedSessionStripParts: (phase: String, remaining: String) {
        let isID = settings.language == .id
        let countdown = focusSession.countdown
        let paused = countdown.isActive ? countdown.isPaused : pomodoroTimer.isPaused
        let time = countdown.isActive ? countdown.formattedRemaining : pomodoroTimer.formattedRemaining
        let phase: String
        if paused {
            phase = isID ? "Dijeda" : "Paused"
        } else if countdown.isActive {
            phase = "Timer"
        } else if pomodoroTimer.phase == .focus {
            phase = isID ? "Fokus" : "Focus"
        } else {
            phase = isID ? "Istirahat" : "Break"
        }
        return (phase, isID ? "sisa \(time)" : "\(time) left")
    }

    public var hasActiveLiveStrip: Bool {
        if isTimedSessionActive { return true }
        if settings.deadlineAlert {
            if isLMSConnected,
               LMSDeadlineAlertEvaluator.urgentStripDeadline(from: activeLMSDeadlines, now: currentMinuteDate) != nil {
                return true
            }
            if deadlineStore.urgentDeadline(now: currentMinuteDate) != nil { return true }
        }
        if isMusicPlaying { return true }
        if settings.idle == .weather, weatherMonitor.snapshot?.current != nil { return true }
        if settings.idle == .deadline {
            let lmsDueToday = isLMSConnected
                ? activeLMSDeadlines.filter { !$0.isSubmitted && Calendar.current.isDate($0.dueDate, inSameDayAs: currentMinuteDate) }.count
                : 0
            if lmsDueToday > 0 || deadlineStore.dueTodayCount(now: currentMinuteDate) > 0 { return true }
        }
        return false
    }

    public var currentLiveText: String {
        liveStripContent.text
    }

    /// Live strip content with a stable transition identity: per-second timer/clock digits update in
    /// place, while lyric slides fire only when `trackKey` + line index changes.
    public var liveStripContent: LiveStripContent {
        var input = LiveStripInput()
        input.timerRunning = isTimedSessionActive
        if isTimedSessionActive {
            let parts = timedSessionStripParts
            input.timerPhaseName = parts.phase
            input.timerRemainingText = parts.remaining
        }
        if settings.deadlineAlert && !isTimedSessionActive {
            if isLMSConnected,
               let urgentLMS = LMSDeadlineAlertEvaluator.urgentStripDeadline(from: displayLMSDeadlines, now: currentMinuteDate) {
                input.urgentDeadlineTitle = urgentLMS.title
            } else if let urgent = deadlineStore.urgentDeadline(now: currentMinuteDate) {
                input.urgentDeadlineTitle = urgent.title
            }
        }
        input.isMusicPlaying = isMusicPlaying
        if isMusicPlaying, let track = nowPlayingMonitor.state.track {
            input.trackKey = track.identityKey
            input.trackTitle = track.title
            input.trackArtist = track.artist
            input.showsLyrics = settings.idle == .lyrics
            if let line = nowPlayingMonitor.activeLyricLine {
                input.lyricLineIndex = nowPlayingMonitor.activeLyricIndex
                input.lyricLineText = line.text
            }
        }
        if settings.idle == .weather, let current = weatherMonitor.snapshot?.current {
            let temp = formattedTemperature(current.temperatureC)
            let area = weatherMonitor.snapshot?.bmkgAreaName ?? weatherMonitor.snapshot?.location.label ?? ""
            input.weatherText = area.isEmpty ? temp : "\(temp) · \(area)"
        }
        if settings.idle == .deadline {
            let lmsDueToday = isLMSConnected
                ? activeLMSDeadlines.filter { !$0.isSubmitted && Calendar.current.isDate($0.dueDate, inSameDayAs: currentMinuteDate) }.count
                : 0
            input.dueTodayCount = lmsDueToday + deadlineStore.dueTodayCount(now: currentMinuteDate)
        }
        input.clockText = formattedClock(currentMinuteDate)
        return LiveStripResolver.resolve(input)
    }

    /// Animation for a live-strip identity change: slide for a natural lyric advance (shortened for
    /// rapid lines), a quick fade for kind/track changes, and none for seeks or Back jumps.
    public func liveStripAnimation(for content: LiveStripContent) -> Animation? {
        guard content.kind == .lyric else { return .easeOut(duration: 0.24) }
        switch nowPlayingMonitor.lastLyricChange {
        case .advanced:
            return .easeOut(duration: nowPlayingMonitor.activeLyricTransitionDuration)
        case .jumped, .unchanged:
            return nil
        }
    }

    public var presentationMode: NotchPresentationMode {
        if isExpanded { return .expanded }
        if let activeBriefing { return .briefing(activeBriefing) }
        if let activeAlert { return .alert(activeAlert) }
        if isPeeking { return .peek }
        return .idle
    }

    public var effectiveSettingsForGeometry: LumiSettings {
        var s = settings
        if let drag = dragPreviewPosition {
            s.posX = drag.posX
            s.posY = drag.posY
            s.posBottom = false
            s.posSide = 0
        }
        return s
    }

    public var currentLayout: NotchLayoutSpec {
        NotchGeometryEngine.computeLayout(
            metrics: hardwareMetrics,
            settings: effectiveSettingsForGeometry,
            mode: presentationMode,
            hasActiveLiveStrip: hasActiveLiveStrip,
            liveText: currentLiveText,
            isTimerRunning: isTimedSessionActive,
            hasLumi: settings.lumi,
            fittedContentHeight: fittedContentHeight,
            screenWidth: currentScreenWidth
        )
    }

    public var expandedTargetLayout: NotchLayoutSpec {
        NotchGeometryEngine.computeLayout(
            metrics: hardwareMetrics,
            settings: effectiveSettingsForGeometry,
            mode: .expanded,
            hasActiveLiveStrip: hasActiveLiveStrip,
            liveText: currentLiveText,
            isTimerRunning: isTimedSessionActive,
            hasLumi: settings.lumi,
            fittedContentHeight: fittedContentHeight,
            screenWidth: currentScreenWidth
        )
    }

    public var isShowingCampusOnboarding: Bool {
        !settings.hasCompletedCampusOnboarding
    }

    public var springAnimation: Animation {
        let anim = settings.anim
        return .interpolatingSpring(mass: anim.mass, stiffness: anim.stiffness, damping: anim.damping)
    }

    public var shouldTrackLumiCursor: Bool {
        settings.lumi && settings.lumiLook.follow != .off && (isExpanded || isPeeking || isHoveringNotch)
    }

    public var effectiveAccentColor: Color {
        if settings.accentFromMusic, isMusicPlaying, let hue = nowPlayingMonitor.dominantHue {
            let rgb = RGBColorComponents.fromHSL(hue: hue, saturation: 0.78, lightness: 0.62)
            return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        }
        let rgb = RGBColorComponents.fromHex(settings.accentHex)
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    public var effectiveEqualizerColor: Color {
        // Custom > Album (artwork hue) > Accent (follows music when "Match accent to music" is on).
        let rgb = EqualizerColorResolver.resolve(
            eqColor: settings.eqColor,
            accentHex: settings.accentHex,
            accentFromMusic: settings.accentFromMusic,
            isMusicPlaying: isMusicPlaying,
            dominantHue: nowPlayingMonitor.dominantHue
        )
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    // MARK: - State Transitions

    public func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        nowPlayingMonitor.isExpanded = expanded
        if expanded {
            isPeeking = false
            pendingAlertWorkItem?.cancel()
            pendingAlertWorkItem = nil
            alertDismissWorkItem?.cancel()
            alertDismissWorkItem = nil
            activeAlert = nil
            activeBriefing = nil
            simulatedDeadlineState = nil
        } else {
            isPeeking = false
            isFileDropOverlayVisible = false
            lumiCursorOffset = .zero
        }
        reconcileLyricsSyncPolicy()
        onCursorTrackingPolicyChanged?(shouldTrackLumiCursor)
    }

    public func setPeeking(_ peeking: Bool) {
        guard !isExpanded else { return }
        guard isPeeking != peeking else { return }
        isPeeking = peeking
        if !peeking {
            lumiCursorOffset = .zero
        }
        reconcileLyricsSyncPolicy()
        onCursorTrackingPolicyChanged?(shouldTrackLumiCursor)
    }

    public func selectPage(_ page: LumiPage, playSound: Bool = true) {
        if let subTab = page.resolvedAcademicSubTab {
            selectedAcademicSubTab = subTab
            // The campus view only follows later changes, so a shortcut used before it was ever opened must set the page itself.
            campusHub.selectedPage = CampusSubPage(academicSubTab: subTab)
        }
        let target = page.canonicalDockPage
        let allPages = LumiPage.allCases
        if let oldIdx = allPages.firstIndex(of: selectedPage),
           let newIdx = allPages.firstIndex(of: target),
           oldIdx != newIdx {
            navigationDirection = newIdx > oldIdx ? 1 : -1
        }
        selectedPage = target
        lastPageByGroup[target.group] = target
        if playSound {
            soundPlayer.play(.tap, settings: settings)
        }
        reconcileLyricsSyncPolicy()
    }

    /// Study › `Groups >`: open People on its Groups sub-tab.
    public func openSocialGroups() {
        selectPage(.groups)
    }

    // MARK: - Settings › General › Setup guide (Batch 5E)

    /// Active tour (nil = none). Rendered as an overlay by `ExpandedNotchView`, so it survives page changes.
    public var setupTour: SetupTourProgress?

    /// `Set up`: show the campus/account onboarding again (it marks itself complete when finished).
    public func startAccountSetup() {
        setupTour = nil
        settings.hasCompletedCampusOnboarding = false
        soundPlayer.play(.tap, settings: settings)
    }

    /// `Tour`: walk through the island; each step opens its page live (skipped if the user hid that page).
    public func startTour() {
        setupTour = SetupTourProgress()
        showTourStepPage()
    }

    public func advanceTour() {
        guard var tour = setupTour else { return }
        if tour.isLast { endTour(); return }
        tour.next()
        setupTour = tour
        showTourStepPage()
    }

    public func backTour() {
        guard var tour = setupTour else { return }
        tour.back()
        setupTour = tour
        showTourStepPage()
    }

    public func endTour() {
        setupTour = nil
        SetupTourRecord.markCompleted()
        selectPage(.settings, playSound: false)
    }

    private func showTourStepPage() {
        guard let page = setupTour?.step.page, settings.isPageVisible(page) || page == .settings else { return }
        selectPage(page)
    }

    // MARK: - Settings › Chat privacy (Batch 5E)

    /// Read receipts: one switch for Settings and Profile; also synced to the server privacy flags.
    public func setReadReceipts(_ enabled: Bool) {
        settings.readReceipts = enabled
        Task { await socialCoordinator.setReadReceipts(enabled) }
    }


    public func selectAcademicHub(subTab: AcademicHubSubTab? = nil, playSound: Bool = true) {
        if let subTab {
            selectedAcademicSubTab = subTab
        }
        let target: LumiPage = .deadlines
        let allPages = LumiPage.allCases
        if let oldIdx = allPages.firstIndex(of: selectedPage),
           let newIdx = allPages.firstIndex(of: target),
           oldIdx != newIdx {
            navigationDirection = newIdx > oldIdx ? 1 : -1
        }
        selectedPage = target
        lastPageByGroup[.campus] = target
        if playSound {
            soundPlayer.play(.tap, settings: settings)
        }
        reconcileLyricsSyncPolicy()
    }

    public func selectGroup(_ group: NavGroup) {
        let visible = settings.visiblePages(in: group)
        guard !visible.isEmpty else { return }
        if group == .campus, visible.contains(.deadlines) {
            selectAcademicHub(subTab: nil)
            return
        }
        if let remembered = lastPageByGroup[group], visible.contains(remembered) {
            selectPage(remembered)
        } else {
            selectPage(visible[0])
        }
    }

    public func stepVisiblePage(by delta: Int) {
        let pages = settings.allVisiblePages
        guard pages.count > 1 else { return }
        let currentIdx = pages.firstIndex(of: selectedPage) ?? 0
        let nextIdx = (currentIdx + delta + pages.count) % pages.count
        navigationDirection = delta >= 0 ? 1 : -1
        let target = pages[nextIdx]
        selectedPage = target
        lastPageByGroup[target.group] = target
        soundPlayer.play(.tap, settings: settings)
        reconcileLyricsSyncPolicy()
    }

    public func selectCampus(
        _ campus: CampusProfile,
        uiFacultyMode: UIFacultyMode? = nil,
        navigateToCampusTab: Bool = false
    ) {
        if campus != settings.campusProfile || (uiFacultyMode != nil && uiFacultyMode != settings.uiFacultyMode) {
            unifiedSSOSyncService.cancel()
        }
        settingsStore.selectCampus(campus, uiFacultyMode: uiFacultyMode, completeOnboarding: true)
        soundPlayer.play(.tap, settings: settings)
        if navigateToCampusTab {
            if settings.isPageVisible(.deadlines) {
                selectPage(.deadlines, playSound: false)
            } else if settings.isPageVisible(.classes) {
                selectPage(.classes, playSound: false)
            } else if let first = settings.allVisiblePages.first {
                selectPage(first, playSound: false)
            }
        }
    }

    public func setUILMSSource(_ source: UILMSSource, enabled: Bool) {
        settingsStore.setUILMSSource(source, enabled: enabled)
        soundPlayer.play(.toggle, settings: settings)
    }

    public func openCampusSettings() {
        settingsStore.openSections.insert("Campus & Accounts")
        selectPage(.settings)
    }

    /// Executes a 2-step confirmed Campus or UI Faculty switch:
    /// clears in-memory UI academic state, optionally deletes previous Keychain credentials,
    /// persists the new profile, and re-binds LMS & Schedule providers cleanly.
    public func applyCampusSwitch(_ decision: CampusSwitchDecision) async {
        unifiedSSOSyncService.cancel()
        stopActiveLMSBackgroundSync()

        await CampusProfileSwitchExecutor.execute(
            decision: decision,
            settingsStore: settingsStore,
            currentLMSProvider: lmsProvider,
            currentUILMSProvider: uiLMSProvider,
            currentScheduleProvider: scheduleProvider
        ) { [weak self] in
            guard let self else { return }
            self.liveDeadlineAlertState = nil
            self.simulatedDeadlineState = nil
            self.activeBriefing = nil
            self.cachedClassSessions = []
            self.alertedDeadlineKeys.removeAll()
        }

        campusHub.switchCampus(settings.campusProfile)
        campusHub.setUIFacultyMode(settings.uiFacultyMode)

        if decision.from.campus == .ui && decision.to.campus == .ui {
            if decision.clearPreviousKeychainCredentials {
                scheduleProvider = Self.makeScheduleProvider(for: .ui)
            }
            uiLMSProvider?.applySettings(settings)
            handleLMSDeadlinesUpdated(rawLMSDeadlines, notifyUrgent: false)
        }

        if isMonitorsStarted {
            startActiveLMSBackgroundSync()
        }

        soundPlayer.play(.tap, settings: settings)
        let isID = settings.language == .id
        let profileTitle = decision.to.title(language: settings.language)
        if isLMSConnected {
            lastProfileSwitchNotice = isID
                ? "Beralih ke \(profileTitle). Akun LMS sudah terhubung."
                : "Switched to \(profileTitle). LMS account is connected."
        } else {
            lastProfileSwitchNotice = isID
                ? "Beralih ke \(profileTitle). Hubungkan akun baru di tab Akademik."
                : "Switched to \(profileTitle). Connect your account in the Academic tab."
        }
    }

    public func currentUnifiedSyncOptions() -> UnifiedCampusSyncOptions {
        let campus = settings.campusProfile
        return UnifiedCampusSyncOptions(
            campus: campus,
            uiFacultyMode: settings.uiFacultyMode,
            includeUIEmas3: campus == .ui && (settings.uiFacultyMode == .nonFasilkom || settings.uiEmas3Enabled),
            includeITBTeams: campus == .itb && (itbLMSProvider?.isTeamsEnabled ?? false),
            includeSIBANGKU: CampusExamsGate.isSibangkuAvailable(campus: campus, uiFacultyMode: settings.uiFacultyMode)
        )
    }

    public func triggerUnifiedCampusSSOSync() {
        Task {
            _ = try? await syncCampusViaUnifiedSSO()
        }
    }

    @discardableResult
    public func syncCampusViaUnifiedSSO() async throws -> UnifiedCampusSyncReport {
        let options = currentUnifiedSyncOptions()
        let report = try await unifiedSSOSyncService.sync(
            options: options,
            scheduleProvider: scheduleProvider,
            uiLMSProvider: uiLMSProvider,
            moodleLMSProvider: moodleLMSProvider,
            itbLMSProvider: itbLMSProvider
        )
        applyPostUnifiedSyncUpdates(report: report)
        return report
    }

    public func applyPostUnifiedSyncUpdates(report: UnifiedCampusSyncReport) {
        if !report.syncedSessions.isEmpty {
            cachedClassSessions = report.syncedSessions
        } else if let identifiable = scheduleProvider as? any CampusIdentifiable {
            cachedClassSessions = identifiable.cachedSessions
        }

        campusHub.ingest(report: report)
        handleLMSDeadlinesUpdated(rawLMSDeadlines, notifyUrgent: true)

        if let existingBriefing = activeBriefing {
            activeBriefing = BriefingBuilder.build(
                kind: existingBriefing.kind,
                lastActiveAt: existingBriefing.lastActiveAt,
                now: Date(),
                callMe: settings.callMe,
                lmsFullName: activeLMSAccountFullName,
                lmsDeadlines: isLMSConnected ? displayLMSDeadlines : [],
                localDeadlines: deadlineStore.items,
                classSessions: displayClassSessions,
                uiFacultyMode: settings.uiFacultyMode,
                clock24: settings.clock24,
                language: settings.language
            )
        }

        Task {
            await self.weatherMonitor.refresh(force: true)
        }

        if !report.completedStepIDs.isEmpty {
            soundPlayer.play(.tap, settings: settings)
        }
        onCapsuleGeometryChanged?()
    }

    public func skipCampusOnboarding() {
        settingsStore.skipCampusOnboarding()
        soundPlayer.play(.tap, settings: settings)
    }

    public func togglePinOpen() {
        settings.keepOpen.toggle()
        soundPlayer.play(.toggle, settings: settings)

        let msg = settings.keepOpen
            ? (settings.language == .id ? "Disematkan" : "Pinned open")
            : (settings.language == .id ? "Sematan dilepas" : "Unpinned")
        pinToastMessage = msg

        pinToastWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.pinToastMessage = nil
            }
        }
        pinToastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    // MARK: - Free Drag-to-Reposition & Deadline Simulation

    public func beginPanelDrag(screenPoint: CGPoint) {
        dragStartScreenPoint = screenPoint
        dragStartSettingsPos = (settings.posX, settings.posY)
        isDraggingPanel = true
        if isPeeking {
            isPeeking = false
        }
    }

    public func updatePanelDrag(screenPoint: CGPoint) {
        guard let start = dragStartScreenPoint else { return }
        let dx = Double(screenPoint.x - start.x)
        let dy = Double(start.y - screenPoint.y) // Invert AppKit Y so +posY moves downward
        let rawX = CGFloat(dragStartSettingsPos.posX + dx)
        let rawY = CGFloat(dragStartSettingsPos.posY + dy)

        let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: settings.monitor)
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: currentScreenWidth, height: currentScreenHeight)
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        let layout = currentLayout
        let capsuleSize = CGSize(width: layout.capsuleWidth * layout.scale, height: layout.bodyHeight * layout.scale)

        let result = NotchGeometryEngine.reposition(
            rawPosX: rawX,
            rawPosY: rawY,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        dragPreviewPosition = (result.posX, result.posY)
        onPanelOriginChanged?()
    }

    public func endPanelDrag(screenPoint: CGPoint) {
        guard let start = dragStartScreenPoint else {
            isDraggingPanel = false
            dragPreviewPosition = nil
            return
        }
        let dx = Double(screenPoint.x - start.x)
        let dy = Double(start.y - screenPoint.y)
        let rawX = CGFloat(dragStartSettingsPos.posX + dx)
        let rawY = CGFloat(dragStartSettingsPos.posY + dy)

        let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: settings.monitor)
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: currentScreenWidth, height: currentScreenHeight)
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        let layout = currentLayout
        let capsuleSize = CGSize(width: layout.capsuleWidth * layout.scale, height: layout.bodyHeight * layout.scale)

        let capsuleCenter = CGPoint(
            x: screenFrame.midX + rawX,
            y: screenFrame.maxY - rawY - capsuleSize.height / 2.0
        )
        let canvasSize = NotchGeometryEngine.fixedCanvasFrame(
            metrics: hardwareMetrics,
            settings: settings,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        ).size
        let destination = NotchGeometryEngine.resolveDragDestination(
            capsuleCenter: capsuleCenter,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )

        dragStartScreenPoint = nil
        dragPreviewPosition = nil
        isDraggingPanel = false

        var updated = settings
        var snappedToPhysicalNotch = false
        switch destination {
        case .edge(let snap):
            updated.applyDockPosition(edge: snap.edge, offset: snap.offset)
            snappedToPhysicalNotch = snap.snappedToPhysicalNotch
        case .floating(let posX, let posY):
            updated.dockEdge = .top
            updated.dockOffset = posX
            updated.posX = posX
            updated.posY = max(3, posY)
            updated.posBottom = false
            updated.posSide = 0
        }
        settings = updated

        if snappedToPhysicalNotch {
            soundPlayer.play(.tap, settings: settings)
        }
        onPanelOriginChanged?()
    }

    public func resetPositionToNotch() {
        dragStartScreenPoint = nil
        dragPreviewPosition = nil
        isDraggingPanel = false
        settingsStore.resetPosition()
        soundPlayer.play(.tap, settings: settings)
        onPanelOriginChanged?()
    }

    public func simulateDeadlineAlert(_ tier: DeadlineUrgencyTier, showInNotch: Bool = true) {
        let state = DeadlineAlertState.sample(
            for: tier,
            language: settings.language,
            campus: settings.campusProfile
        )
        simulatedDeadlineState = state
        guard showInNotch else { return }

        pendingAlertWorkItem?.cancel()
        pendingAlertWorkItem = nil

        let duration: TimeInterval = tier.isCinematicCard(isCalm: effectiveLumiCalm) ? 6.5 : 5.2
        if isExpanded {
            onRequestCollapse?()
            let pending = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isExpanded else { return }
                    self.pendingAlertWorkItem = nil
                    self.showAlert(.lumiDeadline(state), duration: duration, bypassFocusMute: true)
                }
            }
            pendingAlertWorkItem = pending
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: pending)
        } else {
            showAlert(.lumiDeadline(state), duration: duration, bypassFocusMute: true)
        }
    }

    public func showAlert(_ kind: NotchAlertKind, duration: TimeInterval = 2.6, bypassFocusMute: Bool = false) {
        guard !isExpanded else { return }
        if ((settings.focusMute && isFocusing) || isClassModeMuted) && !bypassFocusMute {
            return
        }
        pendingAlertWorkItem?.cancel()
        pendingAlertWorkItem = nil
        alertDismissWorkItem?.cancel()
        alertDismissWorkItem = nil
        isPeeking = false
        activeAlert = kind
        onCapsuleGeometryChanged?()

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.dismissAlert()
            }
        }
        alertDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    public func dismissAlert() {
        pendingAlertWorkItem?.cancel()
        pendingAlertWorkItem = nil
        alertDismissWorkItem?.cancel()
        alertDismissWorkItem = nil

        activeAlert = nil
        simulatedDeadlineState = nil
        isHoveringNotch = false
        isPeeking = false
        lumiCursorOffset = .zero
        if !isDraggingPanel {
            dragPreviewPosition = nil
        }
        reconcileLyricsSyncPolicy()
        onCursorTrackingPolicyChanged?(shouldTrackLumiCursor)
        onCapsuleGeometryChanged?()
        onAlertDismissed?()
    }

    public func presentProactiveWeatherAlert(_ alert: ProactiveWeatherAlert, isPreview: Bool = false) {
        if !isPreview && !settings.weatherAlerts {
            return
        }
        let duration: TimeInterval = 6.5
        if isPreview {
            pendingAlertWorkItem?.cancel()
            pendingAlertWorkItem = nil
            if isExpanded {
                onRequestCollapse?()
                let pending = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isExpanded else { return }
                        self.pendingAlertWorkItem = nil
                        self.showAlert(.weatherProactive(alert), duration: duration, bypassFocusMute: true)
                    }
                }
                pendingAlertWorkItem = pending
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: pending)
            } else {
                showAlert(.weatherProactive(alert), duration: duration, bypassFocusMute: true)
            }
        } else {
            guard !isExpanded && activeBriefing == nil else { return }
            showAlert(.weatherProactive(alert), duration: duration, bypassFocusMute: false)
        }
    }

    public func openWeatherFromAlert() {
        pendingAlertWorkItem?.cancel()
        pendingAlertWorkItem = nil
        alertDismissWorkItem?.cancel()
        alertDismissWorkItem = nil
        activeAlert = nil
        onRequestExpand?(.weather)
    }

    // MARK: - Daily Return / Morning Briefing Card

    public func presentBriefing(kind: BriefingKind = .hello, lastActiveAt: Date? = nil, isPreview: Bool = false) {
        let now = Date()
        let since = lastActiveAt ?? now.addingTimeInterval(-45 * 60)
        var built = BriefingBuilder.build(
            kind: kind,
            lastActiveAt: since,
            now: now,
            callMe: settings.callMe,
            lmsFullName: activeLMSAccountFullName,
            lmsDeadlines: isLMSConnected ? displayLMSDeadlines : [],
            localDeadlines: deadlineStore.items,
            classSessions: displayClassSessions,
            uiFacultyMode: settings.uiFacultyMode,
            clock24: settings.clock24,
            language: settings.language
        )

        if isPreview && built.items.isEmpty {
            built = BriefingBuilder.samplePreview(
                campus: settings.campusProfile,
                uiFacultyMode: settings.uiFacultyMode,
                callMe: settings.callMe,
                lmsFullName: activeLMSAccountFullName,
                now: now,
                language: settings.language
            )
        }

        let presentCard: () -> Void = { [weak self] in
            guard let self else { return }
            self.pendingAlertWorkItem?.cancel()
            self.pendingAlertWorkItem = nil
            self.alertDismissWorkItem?.cancel()
            self.alertDismissWorkItem = nil
            self.activeAlert = nil
            self.isPeeking = false
            self.activeBriefing = built
            self.soundPlayer.play(.chirp, settings: self.settings)
            self.onCapsuleGeometryChanged?()
        }

        if isExpanded {
            onRequestCollapse?()
            let pending = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isExpanded else { return }
                    presentCard()
                }
            }
            pendingAlertWorkItem = pending
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: pending)
        } else {
            presentCard()
        }
    }

    public func dismissBriefing() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastActiveDefaultsKey)
        activeBriefing = nil
        isHoveringNotch = false
        isPeeking = false
        lumiCursorOffset = .zero
        if !isDraggingPanel {
            dragPreviewPosition = nil
        }
        reconcileLyricsSyncPolicy()
        onCursorTrackingPolicyChanged?(shouldTrackLumiCursor)
        onCapsuleGeometryChanged?()
        onAlertDismissed?()
    }

    public func openTodayFromBriefing() {
        let target: LumiPage = settings.isPageVisible(.today) ? .today : .deadlines
        openPageFromBriefing(target)
    }

    public func openPageFromBriefing(_ page: LumiPage) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastActiveDefaultsKey)
        activeBriefing = nil
        onRequestExpand?(page)
    }

    private func installReturnBriefingObservers() {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                let now = Date()
                self?.lastSleepTimestamp = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastActiveDefaultsKey)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.catchUp, self.settings.hasCompletedCampusOnboarding else { return }
                let now = Date()
                if let sleptAt = self.lastSleepTimestamp, now.timeIntervalSince(sleptAt) >= 10 * 60 {
                    self.presentBriefing(kind: .back, lastActiveAt: sleptAt, isPreview: false)
                }
                self.lastSleepTimestamp = nil
            }
        }
    }

    private func installPowerAndAccessibilityObservers() {
        removePowerAndAccessibilityObservers()
        let wsCenter = NSWorkspace.shared.notificationCenter
        let distCenter = DistributedNotificationCenter.default()

        screensSleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setDisplayAsleep(true)
            }
        }
        screensWakeObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setDisplayAsleep(false)
            }
        }
        screenLockObserver = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setScreenLocked(true)
            }
        }
        screenUnlockObserver = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setScreenLocked(false)
            }
        }
        reduceMotionObserver = wsCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncIdleEyeMicroAnimator()
            }
        }
    }

    private func removePowerAndAccessibilityObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let distCenter = DistributedNotificationCenter.default()
        if let obs = screensSleepObserver { wsCenter.removeObserver(obs); screensSleepObserver = nil }
        if let obs = screensWakeObserver { wsCenter.removeObserver(obs); screensWakeObserver = nil }
        if let obs = reduceMotionObserver { wsCenter.removeObserver(obs); reduceMotionObserver = nil }
        if let obs = screenLockObserver { distCenter.removeObserver(obs); screenLockObserver = nil }
        if let obs = screenUnlockObserver { distCenter.removeObserver(obs); screenUnlockObserver = nil }
    }

    private func setDisplayAsleep(_ asleep: Bool) {
        let wasSuspended = isSystemSuspended
        isScreenAsleep = asleep
        reconcileSystemSuspension(wasSuspended: wasSuspended)
    }

    private func setScreenLocked(_ locked: Bool) {
        let wasSuspended = isSystemSuspended
        isScreenLocked = locked
        reconcileSystemSuspension(wasSuspended: wasSuspended)
    }

    private func reconcileSystemSuspension(wasSuspended: Bool) {
        let nowSuspended = isSystemSuspended
        guard wasSuspended != nowSuspended else { return }
        if nowSuspended {
            minuteTimer?.invalidate()
            minuteTimer = nil
            clipboardStore.pause()
            nowPlayingMonitor.stop()
            weatherMonitor.stop()
            stopActiveLMSBackgroundSync()
            idleEyeMicroAnimator.stopAndCancelAll()
            EqualizerPowerGate.shared.isSuppressed = true
        } else if isMonitorsStarted {
            scheduleMinuteClockTimer()
            clipboardStore.resume()
            nowPlayingMonitor.start()
            weatherMonitor.start()
            startActiveLMSBackgroundSync()
            reconcileLyricsSyncPolicy()
            syncIdleEyeMicroAnimator()
            syncEqualizerPowerGate()
        }
    }

    private func evaluateLaunchBriefingIfNeeded() {
        let now = Date()
        let storedEpoch = UserDefaults.standard.double(forKey: Self.lastActiveDefaultsKey)
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastActiveDefaultsKey)
        guard settings.catchUp, settings.hasCompletedCampusOnboarding, storedEpoch > 0 else { return }
        let lastActive = Date(timeIntervalSince1970: storedEpoch)
        if now.timeIntervalSince(lastActive) >= 30 * 60 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, !self.isExpanded else { return }
                self.presentBriefing(kind: .hello, lastActiveAt: lastActive, isPreview: false)
            }
        }
    }

    // MARK: - Formatting Helpers

    public func formattedClock(_ date: Date) -> String {
        let key = (settings.language, settings.clock24)
        if let cached = cachedClockFormatter, cachedClockFormatterKey?.0 == key.0, cachedClockFormatterKey?.1 == key.1 {
            return cached.string(from: date)
        }
        let fmt = DateFormatter()
        fmt.locale = settings.language.locale
        fmt.dateFormat = settings.clock24 ? "HH:mm" : "h:mm a"
        cachedClockFormatter = fmt
        cachedClockFormatterKey = key
        return fmt.string(from: date)
    }

    public func formattedShortDate(_ date: Date) -> String {
        if let cached = cachedShortDateFormatter, cachedShortDateFormatterLanguage == settings.language {
            return cached.string(from: date)
        }
        let fmt = DateFormatter()
        // Lumi: Intl.DateTimeFormat(locale, {weekday:"short", day:"numeric", month:"short"}).
        // `en` follows the system region (`Thu 17 Dec` UK/ID, `Thu, Dec 17` US); `id` → `Kam, 17 Des`.
        fmt.locale = settings.language == .id ? Locale(identifier: "id_ID") : Locale(identifier: Locale.preferredLanguages.first ?? "en_GB")
        fmt.setLocalizedDateFormatFromTemplate("EEEdMMM")
        cachedShortDateFormatter = fmt
        cachedShortDateFormatterLanguage = settings.language
        return fmt.string(from: date)
    }

    public func formattedTemperature(_ celsius: Double) -> String {
        if settings.fahrenheit {
            let f = (celsius * 9.0 / 5.0) + 32.0
            return "\(Int(f.rounded()))°F"
        }
        return "\(Int(celsius.rounded()))°C"
    }

    // MARK: - Subsystem Wiring

    private func bindMonitorEvents() {
        settingsStore.onSettingsChanged = { [weak self] newSettings in
            self?.applySettingsToSubsystems(newSettings)
            self?.onPanelOriginChanged?()
            self?.onCapsuleGeometryChanged?()
        }

        volumeMonitor.onVolumeEvent = { [weak self] state in
            guard let self, self.settings.popVolume else { return }
            self.showAlert(.volume(level: state.level, isMuted: state.isMuted), duration: 1.8)
        }

        batteryMonitor.onPowerStateChanged = { [weak self] state in
            guard let self, self.settings.popCharging else { return }
            self.showAlert(
                .battery(percentage: state.percentage, isCharging: state.isCharging, isPluggedIn: state.isPluggedIn, isLow: false),
                duration: 2.6
            )
        }

        batteryMonitor.onLowBattery = { [weak self] state in
            // Low battery (<= 20%) always shows per spec §2.2
            self?.showAlert(
                .battery(percentage: state.percentage, isCharging: state.isCharging, isPluggedIn: state.isPluggedIn, isLow: true),
                duration: 3.4,
                bypassFocusMute: true
            )
        }

        lockKeyMonitor.onCapsLockChanged = { [weak self] isOn in
            guard let self, self.settings.popLockKeys else { return }
            self.showAlert(.lockKey(name: "Caps Lock", isOn: isOn), duration: 2.0)
        }

        nowPlayingMonitor.onTrackStarted = { [weak self] track in
            guard let self else { return }
            self.showAlert(.nowPlaying(title: track.title, artist: track.artist), duration: 2.6)
        }

        pomodoroTimer.onPhaseCompleted = { [weak self] _ in
            guard let self else { return }
            self.soundPlayer.play(.done, settings: self.settings)
        }

        // Timer/Pomodoro/Stopwatch → Study log; friends see studying / resting / here on study-<gid>.
        socialCoordinator.bindFocusSession(focusSession)
        focusSession.onNotice = { [weak self] notice in
            guard let self else { return }
            let isID = self.settings.language == .id
            if case .timesUp = notice { self.soundPlayer.play(.done, settings: self.settings) }
            if case .timerDone = notice { self.soundPlayer.play(.done, settings: self.settings) }
            if case .studySessionDone = notice { self.soundPlayer.play(.done, settings: self.settings) }
            self.showAlert(
                .status(title: notice.title(isID: isID), subtitle: notice.subtitle(isID: isID)),
                duration: 2.8,
                bypassFocusMute: true
            )
        }

        weatherMonitor.upcomingClassProvider = { [weak self] in
            guard let self else { return nil }
            let now = Date()
            let cal = Calendar.current
            let todayWeekday = cal.component(.weekday, from: now)
            let candidates: [(String, Date)] = self.displayClassSessions
                .filter { $0.weekday == todayWeekday }
                .compactMap { session in
                    var comps = cal.dateComponents([.year, .month, .day], from: now)
                    comps.hour = session.startHour
                    comps.minute = session.startMinute
                    guard let startDate = cal.date(from: comps) else { return nil }
                    guard startDate >= now, startDate.timeIntervalSince(now) <= 3 * 3600 else { return nil }
                    return (session.courseName, startDate)
                }
                .sorted { $0.1 < $1.1 }
            return candidates.first
        }

        weatherMonitor.onProactiveWeatherAlert = { [weak self] alert in
            guard let self else { return }
            self.presentProactiveWeatherAlert(alert, isPreview: alert.isPreview)
        }
    }

    private func applySettingsToSubsystems(_ s: LumiSettings) {
        nowPlayingMonitor.lyricOffsetSeconds = s.lyricOffset
        reconcileLyricsSyncPolicy()
        weatherMonitor.proactiveAlertsEnabled = s.weatherAlerts
        weatherMonitor.alertLanguage = s.language

        let clipboardVisible = s.isPageVisible(.clipboard)
        clipboardStore.configure(
            enabled: clipboardVisible,
            paused: s.clipPaused,
            skipSecrets: s.clipSkipSecrets,
            autoClearMinutes: s.clipAutoClear
        )

        if s.popLockKeys {
            lockKeyMonitor.start()
        } else {
            lockKeyMonitor.stop()
        }

        let newPomoConfig = s.pomodoro.toPomodoroConfig(soundEnabled: s.uiSounds)
        if pomodoroTimer.config != newPomoConfig {
            pomodoroTimer.config = newPomoConfig
            if !pomodoroTimer.isActive {
                pomodoroTimer.reset()
            }
        }

        if lmsProvider.campus != s.campusProfile || (s.campusProfile == .ui && campusHub.uiFacultyMode != s.uiFacultyMode) {
            unifiedSSOSyncService.cancel()
        }
        campusHub.switchCampus(s.campusProfile)
        campusHub.setUIFacultyMode(s.uiFacultyMode)
        if lmsProvider.campus != s.campusProfile {
            stopActiveLMSBackgroundSync()
            switch s.campusProfile {
            case .ui:
                let ui = CampusProviderFactory.uiLMS(facultyMode: s.uiFacultyMode)
                ui.applySettings(s)
                uiLMSProvider = ui
                moodleLMSProvider = nil
                itbLMSProvider = nil
            case .ugm:
                uiLMSProvider = nil
                moodleLMSProvider = CampusProviderFactory.ugmLMS()
                itbLMSProvider = nil
            case .itb:
                uiLMSProvider = nil
                moodleLMSProvider = nil
                itbLMSProvider = CampusProviderFactory.itbLMS()
            }
            bindActiveLMSProvider()
            if isMonitorsStarted {
                startActiveLMSBackgroundSync()
            }
        } else if s.campusProfile == .ui, let uiProvider = uiLMSProvider {
            uiProvider.applySettings(s)
        }
        if scheduleProvider.campus != s.campusProfile {
            scheduleProvider = Self.makeScheduleProvider(for: s.campusProfile)
        }

        onFullscreenPolicyChanged?(s.hideInFullscreen)
        onCursorTrackingPolicyChanged?(shouldTrackLumiCursor)
        syncIdleEyeMicroAnimator()
        syncEqualizerPowerGate()
    }

    private func startActiveLMSBackgroundSync() {
        uiLMSProvider?.startBackgroundSync()
        moodleLMSProvider?.startBackgroundSync()
        itbLMSProvider?.startBackgroundSync()
    }

    private func stopActiveLMSBackgroundSync() {
        uiLMSProvider?.stopBackgroundSync()
        moodleLMSProvider?.stopBackgroundSync()
        itbLMSProvider?.stopBackgroundSync()
    }

    /// Re-evaluates the mascot deadline state after a Campus customization (TA, hide, Remove from Due).
    public func refreshCampusDerivedState() {
        handleLMSDeadlinesUpdated(rawLMSDeadlines, notifyUrgent: false)
    }

    /// Token-mode Inbox/Grades/Forum refresh, only when the cache is stale (or forced by the user).
    public func refreshCampusExtrasIfNeeded(force: Bool = false) async {
        guard force || campusHub.isExtrasStale() else { return }
        await campusHub.refreshExtrasViaTokens(
            moodle: uiLMSProvider?.scele ?? moodleLMSProvider,
            emas3: (uiLMSProvider?.isEmas3SupplementEnabled ?? false) || settings.uiFacultyMode == .nonFasilkom ? uiLMSProvider?.emas3 : nil
        )
        refreshCampusDerivedState()
    }

    private func bindActiveLMSProvider() {
        let ingestExtras: (CampusExtrasSource, String) -> Void = { [weak self] source, raw in
            self?.campusHub.ingestExtrasPayload(source: source, raw: raw)
            self?.refreshCampusDerivedState()
        }
        uiLMSProvider?.scele.onCampusExtrasPayload = ingestExtras
        moodleLMSProvider?.onCampusExtrasPayload = ingestExtras
        if let ui = uiLMSProvider {
            ui.onDeadlinesUpdated = { [weak self] deadlines in
                guard let self, !self.unifiedSSOSyncService.isSyncing else { return }
                self.handleLMSDeadlinesUpdated(deadlines)
            }
            handleLMSDeadlinesUpdated(ui.deadlines, notifyUrgent: false)
        } else if let moodle = moodleLMSProvider {
            moodle.onDeadlinesUpdated = { [weak self] deadlines in
                guard let self, !self.unifiedSSOSyncService.isSyncing else { return }
                self.handleLMSDeadlinesUpdated(deadlines)
            }
            handleLMSDeadlinesUpdated(moodle.deadlines, notifyUrgent: false)
        } else if let itb = itbLMSProvider {
            itb.onDeadlinesUpdated = { [weak self] deadlines in
                guard let self, !self.unifiedSSOSyncService.isSyncing else { return }
                self.handleLMSDeadlinesUpdated(deadlines)
            }
            handleLMSDeadlinesUpdated(itb.deadlines, notifyUrgent: false)
        }
    }

    private func handleLMSDeadlinesUpdated(_ deadlines: [AcademicDeadline], notifyUrgent: Bool = true) {
        // TA courses, hidden courses and items removed from Due never drive the mascot.
        let studentDeadlines = campusHub.customization.state.aliased(campusHub.studentDeadlines(deadlines))
        let evaluated = LMSDeadlineAlertEvaluator.primaryAlert(
            from: studentDeadlines,
            now: currentMinuteDate,
            language: settings.language,
            isConnected: isLMSConnected
        )
        liveDeadlineAlertState = evaluated
        onCapsuleGeometryChanged?()

        guard notifyUrgent,
              settings.deadlineAlert,
              let evaluated,
              !isExpanded,
              activeBriefing == nil,
              (evaluated.tier == .overdue || evaluated.tier == .due1h || evaluated.tier == .due3h) else {
            return
        }

        let dedupKey = "\(evaluated.title)|\(evaluated.tier.rawValue)"
        guard alertedDeadlineKeys.insert(dedupKey).inserted else { return }
        let dur: TimeInterval = evaluated.tier.isCinematicCard(isCalm: effectiveLumiCalm) ? 6.5 : 5.2
        showAlert(.lumiDeadline(evaluated), duration: dur, bypassFocusMute: false)
    }

    private func reconcileLyricsSyncPolicy() {
        let wantsLyrics = settings.idle == .lyrics || (isExpanded && selectedPage == .media) || isPeeking
        nowPlayingMonitor.isLyricsSyncEnabled = wantsLyrics
    }

    /// Lightweight minute-aligned clock update (fires once per minute, zero 1s/60Hz polling).
    private func scheduleMinuteClockTimer() {
        minuteTimer?.invalidate()
        let now = Date()
        currentMinuteDate = now
        let sec = Calendar.current.component(.second, from: now)
        let delay = TimeInterval(max(1, 60 - sec))

        let firstFire = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleMinuteTick()
                let repeating = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleMinuteTick()
                    }
                }
                repeating.tolerance = 1.0
                RunLoop.main.add(repeating, forMode: .common)
                self.minuteTimer = repeating
            }
        }
        firstFire.tolerance = 0.5
        RunLoop.main.add(firstFire, forMode: .common)
        minuteTimer = firstFire
    }

    private func handleMinuteTick() {
        currentMinuteDate = Date()
        if isLMSConnected && !unifiedSSOSyncService.isSyncing {
            handleLMSDeadlinesUpdated(rawLMSDeadlines, notifyUrgent: true)
        }
    }
}
