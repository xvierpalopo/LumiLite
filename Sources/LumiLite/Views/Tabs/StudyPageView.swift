import LumiLiteCore
import SwiftUI

// MARK: - Focus › Study (Lumi `KR`)

public struct StudyPageView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var range: ChartRange = .week
    @State private var pickedDay: String?
    @State private var soloLabel: String = ""
    @State private var soloTodoId: UUID?
    @State private var soloMinutes: Int = 25
    @State private var customMinutesText: String = ""
    @State private var historyLimit: Int = 8
    @State private var isAskingStop = false
    @State private var stopNote: String = ""

    enum ChartRange: String, CaseIterable { case week, month }

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    private var isID: Bool { viewModel.settings.language == .id }
    private var tracker: LocalStudyTrackerStore { viewModel.studyTracker }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    /// Live values refresh on the existing minute tick (no extra timer).
    private var now: Date { max(viewModel.currentMinuteDate, Date()) }
    private var locale: Locale { isID ? Locale(identifier: "id_ID") : Locale(identifier: Locale.preferredLanguages.first ?? "en_GB") }

    public var body: some View {
        let dash = StudyDashboard(
            now: now,
            daysByKey: tracker.daysByKey,
            sessions: tracker.sessions,
            activeSession: tracker.activeSession
        )
        ZStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if let active = tracker.activeSession {
                        liveBanner(active)
                    }
                    statCards(dash)
                    if social.isSignedIn {
                        presenceCard
                    }
                    chartCard(dash)
                    if tracker.activeSession == nil {
                        soloSection
                    }
                    historySection(dash)
                }
                .padding(.bottom, 10)
            }

            if isAskingStop, let active = tracker.activeSession {
                stopDialog(active)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isAskingStop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Live session banner

    private func liveMinutes(_ active: ActiveLocalStudySession) -> Double {
        active.totalElapsedSeconds(at: now) / 60
    }

    private func liveBanner(_ active: ActiveLocalStudySession) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(active.isPaused ? palette.warnColor : palette.chargeColor)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(active.mode == .stopwatch
                     ? (isID ? "Stopwatch berjalan" : "Stopwatch running")
                     : (isID ? "Sedang Focus" : "Focusing"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text("\(active.label) · \(StudyDashboard.formatMinutes(liveMinutes(active)))")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                stopNote = ""
                isAskingStop = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill").font(.system(size: 8))
                    Text(isID ? "Berhenti" : "Stop")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(palette.dangerColor.opacity(0.18)))
                .foregroundStyle(palette.dangerColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.raised))
    }

    private func stopDialog(_ active: ActiveLocalStudySession) -> some View {
        let time = StudyDashboard.formatMinutes(liveMinutes(active))
        return ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.35))
                .onTapGesture { isAskingStop = false }
            VStack(alignment: .leading, spacing: 7) {
                Text(isID ? "Berhenti belajar?" : "Stop studying?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text(isID
                     ? "\(active.label) · \(time) sejauh ini. Akan disimpan ke riwayatmu."
                     : "\(active.label) · \(time) so far. It will be saved to your history.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
                TextField(isID ? "Apa yang sudah kamu selesaikan? (opsional)" : "What did you get done? (optional)", text: Binding(
                    get: { stopNote },
                    set: { stopNote = String($0.prefix(140)) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                .onSubmit(confirmStop)
                .onExitCommand { isAskingStop = false }
                if social.shareStudyEnabled && social.isSignedIn {
                    Text(isID ? "Grup dan temanmu bisa melihat catatan ini." : "Your groups and friends see this note.")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                }
                HStack(spacing: 6) {
                    Spacer()
                    PillButton(title: isID ? "Lanjutkan" : "Keep going", palette: palette) { isAskingStop = false }
                    PillButton(title: isID ? "Berhenti" : "Stop", palette: palette, tint: palette.dangerColor, action: confirmStop)
                }
            }
            .padding(12)
            .frame(maxWidth: 320)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.isLight ? Color.white : Color(white: 0.11))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.rim, lineWidth: 0.75))
            )
        }
    }

    private func confirmStop() {
        isAskingStop = false
        viewModel.focusSession.stopActiveStudy(note: stopNote)
        stopNote = ""
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
    }

    // MARK: Three stat cards

    private func statCards(_ dash: StudyDashboard) -> some View {
        HStack(spacing: 6) {
            statCard(StudyDashboard.formatMinutes(Double(dash.todayMinutes)), isID ? "Hari ini" : "Today", hot: false)
            statCard(StudyDashboard.formatMinutes(Double(dash.weekMinutes)), isID ? "Minggu ini" : "This week", hot: false)
            statCard("\(dash.dayStreak)", isID ? "Streak harian" : "Day streak", hot: dash.dayStreak > 0)
        }
    }

    private func statCard(_ value: String, _ label: String, hot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(hot ? palette.warnColor : palette.foreground)
                if hot {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.warnColor)
                }
            }
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }

    // MARK: Presence card + Groups >

    private var presenceCard: some View {
        let summary = social.studyingNowSummary()
        return Button {
            withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                viewModel.openSocialGroups()
            }
        } label: {
            HStack(spacing: 8) {
                if summary.total > 0 {
                    HStack(spacing: -8) {
                        ForEach(Array(summary.faceIds.prefix(3)), id: \.self) { id in
                            face(for: id)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.title(isID: isID))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(summary.subtitle(isID: isID))
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Text(isID ? "Grup" : "Groups")
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.legibleAccent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.raised))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func face(for userId: String) -> some View {
        // Friends and group-only members (People 5D) both resolve through PeopleCoordinator.
        let profile = viewModel.peopleCoordinator.profile(for: userId)
        let name = profile?.effectiveDisplayName ?? "?"
        let hue = StudyDashboard.labelHue(userId)
        return Text(String(name.prefix(1)).uppercased())
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Color(hue: hue, saturation: 0.55, brightness: 0.75)))
            .overlay(Circle().stroke(palette.raised, lineWidth: 2))
    }

    // MARK: Chart card (Week | Month)

    private func chartCard(_ dash: StudyDashboard) -> some View {
        let picked = pickedDay ?? dash.todayKey
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                FocusSegmented(
                    options: [(ChartRange.week, isID ? "Minggu" : "Week"), (ChartRange.month, isID ? "Bulan" : "Month")],
                    selection: $range,
                    palette: palette
                )
                .frame(width: 130)
                .accessibilityLabel(isID ? "Rentang grafik" : "Chart range")
                Spacer()
                Text("\(dash.dayLabel(picked, isID: isID, locale: locale)) · \(StudyDashboard.formatMinutes(Double(dash.minutes(on: picked))))")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.text2)
            }

            if range == .week {
                weekBars(dash, picked: picked)
            } else {
                monthHeat(dash, picked: picked)
            }

            dayLine(dash, day: picked)

            let subjects = dash.topSubjects(month: range == .month)
            if !subjects.isEmpty {
                HStack(spacing: 10) {
                    ForEach(subjects, id: \.label) { item in
                        HStack(spacing: 4) {
                            Circle().fill(labelColor(item.label)).frame(width: 6, height: 6)
                            Text(item.label).foregroundStyle(palette.text2).lineLimit(1)
                            Text(StudyDashboard.formatMinutes(Double(item.minutes)))
                                .fontWeight(.semibold)
                                .foregroundStyle(palette.foreground)
                        }
                        .font(.system(size: 10.5))
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.raised))
    }

    private func weekBars(_ dash: StudyDashboard, picked: String) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(dash.weekBars(isID: isID)) { bar in
                Button {
                    pickedDay = bar.day
                } label: {
                    VStack(spacing: 4) {
                        GeometryReader { geo in
                            VStack {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(bar.minutes > 0 ? palette.legibleAccent.opacity(bar.day == picked ? 1 : 0.7) : palette.pressed)
                                    .frame(height: geo.size.height * bar.heightFraction)
                            }
                        }
                        .frame(height: 54)
                        Text(bar.weekdayLetter)
                            .font(.system(size: 10, weight: bar.isToday ? .bold : .medium))
                            .foregroundStyle(bar.day == picked ? palette.foreground : palette.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(dash.dayLabel(bar.day, isID: isID, locale: locale)): \(StudyDashboard.formatMinutes(Double(bar.minutes)))")
                .accessibilityLabel("\(dash.dayLabel(bar.day, isID: isID, locale: locale)): \(StudyDashboard.formatMinutes(Double(bar.minutes)))")
            }
        }
        .accessibilityLabel(isID ? "Waktu belajar minggu ini" : "Study time this week")
    }

    private func monthHeat(_ dash: StudyDashboard, picked: String) -> some View {
        let peak = dash.monthPeak
        return VStack(spacing: 3) {
            HStack(spacing: 3) {
                ForEach(Array(StudyDashboard.mondayFirstLetters(isID: isID).enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(palette.text3)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(Array(dash.monthGrid.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 3) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, cell in
                        if let day = cell {
                            let mins = dash.minutes(on: day)
                            let level = StudyDashboard.heatLevel(minutes: mins, peak: peak)
                            Button {
                                pickedDay = day
                            } label: {
                                Text(String(Int(day.suffix(2)) ?? 0))
                                    .font(.system(size: 9, weight: day == dash.todayKey ? .bold : .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(level >= 3 ? palette.onAccent : palette.text2)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 16)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(level == 0 ? palette.pressed : palette.legibleAccent.opacity(0.2 + 0.2 * Double(level)))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(day == picked ? palette.foreground : .clear, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help("\(dash.dayLabel(day, isID: isID, locale: locale)): \(StudyDashboard.formatMinutes(Double(mins)))")
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 16)
                        }
                    }
                }
            }
        }
        .accessibilityLabel(isID ? "Waktu belajar 30 hari terakhir" : "Study time in the last 30 days")
    }

    private func dayLine(_ dash: StudyDashboard, day: String) -> some View {
        let segments = dash.segments(on: day)
        let active = tracker.activeSession
        let showsNow = day == dash.todayKey && active != nil
        return VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.pressed).frame(height: 6)
                    ForEach(segments) { seg in
                        Capsule()
                            .fill(labelColor(seg.session.label))
                            .frame(width: max(2, geo.size.width * seg.width), height: 6)
                            .offset(x: geo.size.width * seg.left)
                            .help(segmentTooltip(seg.session))
                    }
                    if showsNow, let active, let dayStart = SocialDateCodec.date(fromDayKey: day) {
                        let left = active.startedAt.timeIntervalSince(dayStart) / 86_400
                        let width = max(0.004, liveMinutes(active) / 1440)
                        Capsule()
                            .fill(labelColor(active.label))
                            .frame(width: max(2, geo.size.width * width), height: 6)
                            .offset(x: geo.size.width * max(0, left))
                            .help("\(active.label) · \(isID ? "sekarang" : "now")")
                    }
                }
            }
            .frame(height: 6)
            HStack {
                ForEach(["0", "6", "12", "18", "24"], id: \.self) { h in
                    Text(h)
                    if h != "24" { Spacer() }
                }
            }
            .font(.system(size: 8.5))
            .foregroundStyle(palette.text3)
            if segments.isEmpty && !showsNow {
                Text(isID
                     ? "Tidak ada Session pada \(dash.dayLabel(day, isID: true, locale: locale).lowercased())."
                     : "No sessions on \(dash.dayLabel(day, isID: false, locale: locale).lowercased()).")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            }
        }
        .accessibilityLabel(isID ? "Session pada \(dash.dayLabel(day, isID: true, locale: locale))" : "Sessions on \(dash.dayLabel(day, isID: false, locale: locale))")
    }

    private func segmentTooltip(_ s: StudySessionRecord) -> String {
        var parts = [s.label, timeText(s.startedAt), StudyDashboard.formatMinutes(Double(s.minutes))]
        if let note = s.note { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    // MARK: Study on my own

    private var soloSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isID ? "Belajar sendiri" : "Study on my own")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
            Text(isID ? "Kamu lagi belajar apa?" : "What are you studying?")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text3)
            GoalCombobox(
                text: $soloLabel,
                selectedTodoId: $soloTodoId,
                placeholder: isID ? "Opsional, mis. Aljabar linear" : "Optional, e.g. Linear algebra",
                suggestions: FocusSessionCoordinator.todoSuggestions(viewModel.todoStore.items),
                maxLength: 80,
                palette: palette,
                isID: isID,
                onSubmit: startSolo
            )
            HStack(spacing: 6) {
                ForEach([15, 25, 50], id: \.self) { mins in
                    let on = soloMinutes == mins && customMinutesText.isEmpty
                    Button {
                        soloMinutes = mins
                        customMinutesText = ""
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(mins)").font(.system(size: 13, weight: .bold)).monospacedDigit()
                            Text(isID ? "mnt" : "min").font(.system(size: 9.5))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? palette.pressed : palette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? palette.legibleAccent : .clear, lineWidth: 1))
                        .foregroundStyle(on ? palette.foreground : palette.text2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                let customOn = !customMinutesText.isEmpty
                HStack(spacing: 2) {
                    TextField(isID ? "Kustom" : "Custom", text: Binding(
                        get: { customMinutesText },
                        set: { raw in
                            let digits = CountdownTimerEngine.digitsOnly(raw, maxLength: 3)
                            let value = min(480, Int(digits) ?? 0)
                            customMinutesText = value > 0 ? String(value) : ""
                            soloMinutes = value > 0 ? value : 25
                        }
                    ))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .accessibilityLabel(isID ? "Menit kustom" : "Custom minutes")
                    .onSubmit(startSolo)
                    if customOn {
                        Text(isID ? "mnt" : "min").font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(customOn ? palette.pressed : palette.raised))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(customOn ? palette.legibleAccent : .clear, lineWidth: 1))
            }
            PillButton(title: isID ? "Mulai Session belajar" : "Start study session", palette: palette, prominent: true, disabled: soloMinutes < 1, action: startSolo)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(palette.rim, lineWidth: 0.75))
    }

    private func startSolo() {
        guard soloMinutes >= 1 else { return }
        if viewModel.focusSession.startStudySession(label: soloLabel, minutes: soloMinutes, todoId: soloTodoId) {
            viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
            soloLabel = ""
            soloTodoId = nil
        }
    }

    // MARK: History

    private func historySection(_ dash: StudyDashboard) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 10.5))
                Text(isID ? "Riwayat" : "History").font(.system(size: 12, weight: .semibold))
                Spacer()
                if !tracker.sessions.isEmpty {
                    Button(isID ? "Bersihkan" : "Clear") {
                        tracker.clearHistory()
                        historyLimit = 8
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                }
            }
            .foregroundStyle(palette.foreground)

            if tracker.sessions.isEmpty {
                Text(isID ? "Session yang selesai muncul di sini." : "Finished sessions show up here.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            } else {
                ForEach(dash.historyRows(limit: historyLimit)) { row in
                    if let day = row.dayHeader {
                        HStack {
                            Text(dash.dayLabel(day, isID: isID, locale: locale))
                            Spacer()
                            Text(StudyDashboard.formatMinutes(Double(dash.minutes(on: day))))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                        .padding(.top, 3)
                    }
                    historyRow(row.session)
                }
                if tracker.sessions.count > historyLimit {
                    Button(isID ? "Tampilkan lebih banyak" : "Show more") { historyLimit += 10 }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.legibleAccent)
                }
            }
        }
    }

    private func historyRow(_ s: StudySessionRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(labelColor(s.label)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(s.label).foregroundStyle(palette.foreground).lineLimit(1)
                    if s.together {
                        Text(isID ? "bareng" : "together")
                            .italic()
                            .foregroundStyle(palette.legibleAccent)
                    }
                }
                .font(.system(size: 11.5))
                if let note = s.note {
                    Text(note).font(.system(size: 10)).foregroundStyle(palette.text3).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Text(timeText(s.startedAt))
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
            Text(StudyDashboard.formatMinutes(Double(s.minutes)))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(palette.foreground)
                .frame(minWidth: 40, alignment: .trailing)
        }
    }

    // MARK: Helpers

    private func labelColor(_ label: String) -> Color {
        Color(hue: StudyDashboard.labelHue(label), saturation: 0.6, brightness: palette.isLight ? 0.7 : 0.88)
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate(viewModel.settings.clock24 ? "HHmm" : "hmm")
        return f.string(from: date)
    }
}
