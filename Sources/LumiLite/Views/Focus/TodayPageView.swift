import LumiLiteCore
import SwiftUI

// MARK: - Today (Lumi `WX`)

public struct TodayTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }
    private var now: Date { viewModel.currentMinuteDate }

    public var body: some View {
        let sources = viewModel.agendaSources
        let prefs = FocusExtras.shared.calendarPrefs
        let suggestions = viewModel.settings.studyPlan
            ? StudyPlanner().plan(sources: sources, now: now, skippedKeys: prefs.skippedBlockKeys).proposals
            : []
        let sunset = viewModel.weatherMonitor.snapshot?.daily.first { Calendar.current.isDate($0.date, inSameDayAs: now) }?.sunset
        let campusReady = viewModel.isLMSConnected || !viewModel.activeClassSessions.isEmpty
        let agenda = TodayAgendaBuilder().build(sources: sources, now: now, suggestions: suggestions, sunset: sunset, campusReady: campusReady)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                summaryHeader(agenda)
                weatherLine

                if agenda.needsCampusSetup { campusSetupCard }

                if viewModel.isTimedSessionActive { timerRow }

                if !agenda.schedule.isEmpty { scheduleSection(agenda.schedule) }
                if !agenda.exams.isEmpty { examSection(agenda.exams) }
                if !agenda.dueSoon.isEmpty { dueSection(agenda.dueSoon) }
                if !agenda.todos.isEmpty { todoSection(agenda) }

                if agenda.isEmpty && !viewModel.isTimedSessionActive {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isID ? "Tidak ada agenda hari ini" : "Nothing on today")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                        Text(isID ? "Kelas, tenggat, to-do, dan jadwalmu muncul di sini." : "Classes, deadlines, to-dos and your schedule show up here.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text2)
                    }
                    .padding(.vertical, 6)
                }

                if let hours = agenda.daylightHoursLeft {
                    eveningLine(isID ? "Sisa \(hours) jam siang hari, semuanya milikmu" : "\(hours)h of daylight left, all yours", icon: "sun.horizon")
                }
                if agenda.nothingTomorrow {
                    eveningLine(isID ? "Belum ada rencana untuk besok" : "Nothing planned for tomorrow yet", icon: "moon.stars")
                }
            }
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Header & weather (Lumi Lite extras kept: greeting, proactive weather alert)

    private func summaryHeader(_ agenda: TodayAgenda) -> some View {
        HStack(spacing: 10) {
            if viewModel.settings.lumi {
                LumiBodyView(look: viewModel.settings.lumiLook, height: 34, mood: .idle,
                             cursorOffset: viewModel.lumiCursorOffset, isCalm: viewModel.settings.lumiCalm)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(greetingText)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Text(summaryText(agenda))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            Spacer()
        }
    }

    private func summaryText(_ agenda: TodayAgenda) -> String {
        var parts: [String] = []
        let classes = agenda.schedule.filter { $0.kind == .classSession }.count
        if classes > 0 { parts.append(isID ? "\(classes) kelas" : "\(classes) class\(classes == 1 ? "" : "es")") }
        if !agenda.dueSoon.isEmpty { parts.append(isID ? "\(agenda.dueSoon.count) tenggat" : "\(agenda.dueSoon.count) due") }
        if agenda.todoTotal > 0 { parts.append(isID ? "\(agenda.todoTotal) to-do" : "\(agenda.todoTotal) to-do\(agenda.todoTotal == 1 ? "" : "s")") }
        let date = viewModel.formattedShortDate(now)
        return parts.isEmpty ? date : date + " · " + parts.joined(separator: " · ")
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: now)
        let base: String
        switch hour {
        case 5..<12: base = isID ? "Selamat pagi" : "Good morning"
        case 12..<15: base = isID ? "Selamat siang" : "Good afternoon"
        case 15..<18: base = isID ? "Selamat sore" : "Good afternoon"
        default: base = isID ? "Selamat malam" : "Good evening"
        }
        let name = viewModel.settings.callMe.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? base : "\(base), \(name)"
    }

    @ViewBuilder
    private var weatherLine: some View {
        if let snap = viewModel.weatherMonitor.snapshot, let current = snap.current {
            Button { viewModel.selectPage(.weather) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cloud.sun.rain.fill").font(.system(size: 11)).foregroundStyle(palette.infoColor)
                    Text(viewModel.formattedTemperature(current.temperatureC))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(snap.alert.headline)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 8.5)).foregroundStyle(palette.text3)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
            .buttonStyle(.plain)
        }
    }

    private var campusSetupCard: some View {
        HStack(spacing: 8) {
            CampusLogoView(campusID: viewModel.settings.campusProfile.logoID, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(isID ? "Hubungkan kampusmu" : "Connect your campus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text(isID ? "Jadwal dan tugas dari \(viewModel.settings.campusProfile.shortName) muncul di sini." : "Classes and assignments from \(viewModel.settings.campusProfile.shortName) show up here.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
            }
            Spacer()
            Button(isID ? "Atur" : "Set up") { viewModel.selectPage(.classes) }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(palette.accent))
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }

    // MARK: Sections

    private func section<Content: View>(_ title: String, link: String?, action: (() -> Void)?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.text3)
                    .textCase(.uppercase)
                Spacer()
                if let link, let action {
                    Button(link, action: action)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.legibleAccent)
                }
            }
            content()
        }
    }

    private var timerRow: some View {
        let parts = viewModel.timedSessionStripParts
        return section(isID ? "Timer" : "Timer", link: isID ? "Buka" : "Open", action: { viewModel.selectPage(.timer) }) {
            HStack(spacing: 8) {
                MiniTimerRing(progress: viewModel.timedSessionFraction, accent: palette.legibleColor(palette.accent))
                    .frame(width: 16, height: 16)
                Text(isID ? "Timer berjalan" : "Timer running")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text("· " + (isID ? "sisa \(parts.remaining)" : "\(parts.remaining) left"))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.text2)
                if let goal = viewModel.focusSession.countdown.goal {
                    Text("· \(goal)").font(.system(size: 11)).foregroundStyle(palette.text3).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
        }
    }

    private func scheduleSection(_ rows: [TodayScheduleRow]) -> some View {
        let prefs = FocusExtras.shared.calendarPrefs
        return section(isID ? "Jadwal" : "Schedule", link: isID ? "Buka" : "Open", action: { viewModel.selectPage(.calendar) }) {
            ForEach(rows) { r in
                HStack(spacing: 8) {
                    KindMark(style: prefs.style(for: r.kind), size: 7).frame(width: 14)
                    Text(FocusFormat.range(r.start, r.end, language: lang))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(r.isNow ? palette.legibleAccent : palette.text2)
                        .frame(width: 84, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.isSuggestion ? (isID ? "Saran waktu belajar · \(r.title)" : "Suggested study time · \(r.title)") : r.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .lineLimit(1)
                        if r.isNow {
                            Text(isID ? "Sedang berlangsung · sampai \(FocusFormat.time(r.end, language: lang))" : "In class now · until \(FocusFormat.time(r.end, language: lang))")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.legibleAccent)
                        } else if !r.subtitle.isEmpty {
                            Text(r.subtitle).font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if r.isSuggestion, let block = r.block {
                        Button(isID ? "Terima" : "Accept") { prefs.accept(block) }
                            .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.legibleAccent)
                        Button(isID ? "Lewati" : "Skip") { prefs.skip(block) }
                            .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(palette.text3)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
        }
    }

    private func examSection(_ rows: [TodayDueRow]) -> some View {
        section(isID ? "Ujian" : "Exams", link: isID ? "Buka" : "Open", action: { viewModel.selectPage(.deadlines) }) {
            ForEach(rows) { r in
                HStack(spacing: 8) {
                    Image(systemName: "graduationcap.fill").font(.system(size: 10)).foregroundStyle(palette.warnColor)
                    Text(isID ? "Ujian · \(r.title)" : "Exam · \(r.title)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Spacer()
                    Text(DueDateFormatter.chip(r.dueDate, hasTime: true, now: now, language: lang))
                        .font(.system(size: 10)).foregroundStyle(palette.text2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
        }
    }

    private func dueSection(_ rows: [TodayDueRow]) -> some View {
        let shown = Array(rows.prefix(4))
        return section(isID ? "Segera jatuh tempo" : "Due soon",
                       link: rows.count > shown.count ? (isID ? "Semua \(rows.count)" : "All \(rows.count)") : (isID ? "Buka" : "Open"),
                       action: { viewModel.selectPage(rows.contains { $0.isLMS } ? .deadlines : .deadlist) }) {
            ForEach(shown) { r in
                HStack(spacing: 8) {
                    Circle().fill(r.status == .overdue ? palette.dangerColor : (r.status == .submitted ? palette.chargeColor : palette.warnColor))
                        .frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .strikethrough(r.status == .submitted)
                            .lineLimit(1)
                        Text([r.course, statusText(r.status)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 9.5))
                            .foregroundStyle(r.status == .overdue ? palette.dangerColor : palette.text3)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(DueDateFormatter.chip(r.dueDate, hasTime: true, now: now, language: lang))
                        .font(.system(size: 10)).foregroundStyle(palette.text2)
                    if let id = r.localDeadlineID {
                        FocusIconButton(systemImage: "checkmark", help: isID ? "Tandai selesai" : "Toggle done", palette: palette, size: 18) {
                            viewModel.deadlineStore.toggle(id: id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
        }
    }

    private func statusText(_ s: TodayDueStatus) -> String {
        switch s {
        case .overdue: return isID ? "terlambat" : "overdue"
        case .notSubmitted: return isID ? "belum dikumpulkan" : "not submitted"
        case .draft: return isID ? "draf, belum dikumpulkan" : "draft, not submitted"
        case .submitted: return isID ? "sudah dikumpulkan" : "submitted"
        case .open: return ""
        }
    }

    private func todoSection(_ agenda: TodayAgenda) -> some View {
        section("To-do",
                link: agenda.todoTotal > agenda.todos.count ? (isID ? "Semua \(agenda.todoTotal)" : "All \(agenda.todoTotal)") : (isID ? "Buka" : "Open"),
                action: { viewModel.selectPage(.todo) }) {
            ForEach(agenda.todos) { item in
                HStack(spacing: 8) {
                    Button {
                        viewModel.todoStore.toggle(id: item.id)
                        viewModel.soundPlayer.play(.done, settings: viewModel.settings)
                    } label: {
                        Image(systemName: "circle").font(.system(size: 13)).foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                    .help(isID ? "Tandai “\(item.title)” selesai" : "Mark “\(item.title)” as done")
                    Text(item.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Spacer()
                    if let due = item.dueDate {
                        Text(DueDateFormatter.chip(due, hasTime: item.dueHasTime, now: now, language: lang))
                            .font(.system(size: 10))
                            .foregroundStyle(item.isOverdue(now: now) ? palette.dangerColor : palette.text2)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
        }
    }

    private func eveningLine(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11))
            .foregroundStyle(palette.text2)
    }
}
