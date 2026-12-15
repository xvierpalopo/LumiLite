import LumiLiteCore
import SwiftUI

/// Local-first study streak and static 7-day bar chart view (works 100% offline with zero idle render loops).
public struct StudyStatsView: View {
    @Bindable var coordinator: SocialCoordinator
    let palette: ThemePalette
    let language: AppLanguage

    @State private var selectedMode: StudyTimerMode = .pomodoro
    @State private var subjectInput: String = ""
    @State private var displayNow: Date = Date()
    @State private var isVisible: Bool = false
    @State private var elapsedTimer: Timer? = nil

    public init(
        coordinator: SocialCoordinator,
        palette: ThemePalette,
        language: AppLanguage = .en
    ) {
        self.coordinator = coordinator
        self.palette = palette
        self.language = language
    }

    private var isID: Bool { language == .id }

    public var body: some View {
        let stats = coordinator.studyTracker.computeStats(now: displayNow)
        let active = coordinator.studyTracker.activeSession
        let unflushedMinutes: Int = {
            guard let active else { return 0 }
            let elapsedMinutes = Int(active.totalElapsedSeconds(at: displayNow) / 60.0)
            return max(0, elapsedMinutes - active.flushedMinutesToDay)
        }()
        let liveTodayMinutes = stats.todayMinutes + unflushedMinutes

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                sessionControlCard(active: active)

                HStack(spacing: 6) {
                    metricCard(
                        title: isID ? "Streak" : "Streak",
                        value: "\(stats.currentStreakDays)d",
                        subtitle: isID ? "Terbaik \(stats.longestStreakDays)d" : "Best \(stats.longestStreakDays)d",
                        tint: ThemePalette.warn
                    )
                    metricCard(
                        title: isID ? "Hari Ini" : "Today",
                        value: StudyStreakStats.formatMinutes(liveTodayMinutes),
                        subtitle: coordinator.shareStudyEnabled
                            ? (isID ? "Sinkron aktif" : "Sync on")
                            : (isID ? "Lokal" : "Local"),
                        tint: palette.accent
                    )
                    metricCard(
                        title: isID ? "7 Hari" : "7 Days",
                        value: StudyStreakStats.formatMinutes(stats.weekMinutes),
                        subtitle: isID ? "30h: \(StudyStreakStats.formatMinutes(stats.monthMinutes))" : "30d: \(StudyStreakStats.formatMinutes(stats.monthMinutes))",
                        tint: ThemePalette.info
                    )
                }

                sevenDayChartCard(points: stats.last7Days)
            }
            .padding(.bottom, 8)
        }
        .onAppear {
            isVisible = true
            displayNow = Date()
            reconcileElapsedTimer()
        }
        .onDisappear {
            isVisible = false
            invalidateElapsedTimer()
        }
        .onChange(of: active?.id) { _, _ in
            displayNow = Date()
            reconcileElapsedTimer()
        }
        .onChange(of: active?.isPaused) { _, _ in
            displayNow = Date()
            reconcileElapsedTimer()
        }
    }

    // MARK: - Local Study Session Controls

    private func sessionControlCard(active: ActiveLocalStudySession?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(StudyTimerMode.allCases) { mode in
                    let isSelected = (active?.mode ?? selectedMode) == mode
                    Button {
                        if active == nil { selectedMode = mode }
                    } label: {
                        Text(mode == .pomodoro ? "Pomodoro" : "Stopwatch")
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.onAccent : palette.text2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(isSelected ? palette.accent : palette.pressed))
                    }
                    .buttonStyle(.plain)
                    .disabled(active != nil)
                }

                Spacer()

                if let active {
                    Text(formatElapsed(active.totalElapsedSeconds(at: displayNow)))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.text2)
                    Text(active.isPaused
                         ? (isID ? "Dijeda" : "Paused")
                         : (isID ? "Berjalan" : "Active"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(active.isPaused ? ThemePalette.warn : ThemePalette.charge)
                }
            }

            HStack(spacing: 6) {
                if let active {
                    Text(active.subject ?? active.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Spacer()

                    Button(active.isPaused ? (isID ? "Lanjut" : "Resume") : (isID ? "Jeda" : "Pause")) {
                        let uid = coordinator.currentUserId ?? "local"
                        if active.isPaused {
                            coordinator.studyTracker.resumeSession(userId: uid)
                        } else {
                            coordinator.studyTracker.pauseSession(userId: uid)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(palette.pressed))

                    Button(isID ? "Selesai" : "Finish") {
                        let uid = coordinator.currentUserId ?? "local"
                        coordinator.studyTracker.finishSession(userId: uid)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(palette.accent))
                } else {
                    TextField(isID ? "Mata kuliah / topik (opsional)" : "Subject / topic (optional)", text: $subjectInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                        .onSubmit { startLocalSession() }

                    Button(isID ? "Mulai" : "Start") {
                        startLocalSession()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.accent))
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }

    // MARK: - Metric Cards & Static 7-Day Chart

    private func metricCard(title: String, value: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text3)
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
    }

    private func sevenDayChartCard(points: [DailyStudyPoint]) -> some View {
        let maxMinutes = max(30, points.map(\.minutes).max() ?? 30)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(isID ? "7 Hari Terakhir" : "Last 7 Days")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Spacer()
                Text(isID ? "Puncak \(StudyStreakStats.formatMinutes(points.map(\.minutes).max() ?? 0))" : "Peak \(StudyStreakStats.formatMinutes(points.map(\.minutes).max() ?? 0))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.text3)
            }

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(points) { point in
                    let ratio = CGFloat(point.minutes) / CGFloat(maxMinutes)
                    let barHeight = max(4, ratio * 52)
                    VStack(spacing: 4) {
                        Text(point.minutes > 0 ? "\(point.minutes)m" : "")
                            .font(.system(size: 8.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.text3)
                            .frame(height: 11)

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(point.isToday ? palette.accent : (point.minutes > 0 ? palette.accent.opacity(0.45) : palette.pressed))
                            .frame(height: barHeight)

                        Text(point.weekdayShort)
                            .font(.system(size: 9.5, weight: point.isToday ? .bold : .medium))
                            .foregroundStyle(point.isToday ? palette.foreground : palette.text3)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 82, alignment: .bottom)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }

    private func startLocalSession() {
        let cleanSubject = subjectInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = coordinator.currentUserId ?? "local"
        coordinator.studyTracker.startSession(
            mode: selectedMode,
            label: cleanSubject.isEmpty ? (selectedMode == .pomodoro ? "Pomodoro" : "Stopwatch") : cleanSubject,
            subject: cleanSubject.isEmpty ? nil : cleanSubject,
            userId: uid
        )
        subjectInput = ""
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds))
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private func reconcileElapsedTimer() {
        let active = coordinator.studyTracker.activeSession
        let shouldRun = isVisible && active != nil && active?.isPaused == false
        guard shouldRun else {
            invalidateElapsedTimer()
            return
        }
        guard elapsedTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                displayNow = Date()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
    }

    private func invalidateElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }
}
