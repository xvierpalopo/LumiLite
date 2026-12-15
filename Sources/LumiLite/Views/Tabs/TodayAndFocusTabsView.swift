import LumiLiteCore
import SwiftUI

// MARK: - Today Dashboard Tab

public struct TodayTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if viewModel.settings.lumi {
                    LumiBodyView(
                        look: viewModel.settings.lumiLook,
                        height: 44,
                        mood: .idle,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm
                    )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(greetingText)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text(viewModel.formattedShortDate(viewModel.currentMinuteDate))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                quickTile(
                    icon: "music.note",
                    title: viewModel.nowPlayingMonitor.state.track?.title ?? "Media",
                    subtitle: viewModel.isMusicPlaying ? "Playing now" : "Idle",
                    color: palette.accent
                ) { viewModel.selectPage(.media) }

                quickTile(
                    icon: "timer",
                    title: viewModel.pomodoroTimer.formattedRemaining,
                    subtitle: viewModel.pomodoroTimer.isRunning ? viewModel.pomodoroTimer.phase.rawValue : "Focus timer",
                    color: ThemePalette.warn
                ) { viewModel.selectPage(.timer) }

                quickTile(
                    icon: "cloud.rain.fill",
                    title: viewModel.weatherMonitor.snapshot?.current.map { viewModel.formattedTemperature($0.temperatureC) } ?? "--",
                    subtitle: viewModel.weatherMonitor.snapshot?.bmkgAreaName ?? "Weather",
                    color: ThemePalette.info
                ) { viewModel.selectPage(.weather) }
            }

            HStack(spacing: 8) {
                quickTile(
                    icon: "checkmark.circle",
                    title: "\(viewModel.todoStore.incompleteCount) tasks",
                    subtitle: "To-Do",
                    color: ThemePalette.charge
                ) { viewModel.selectPage(.todo) }

                quickTile(
                    icon: "calendar.badge.exclamationmark",
                    title: "\(viewModel.deadlineStore.dueTodayCount()) due today",
                    subtitle: "Deadlines",
                    color: ThemePalette.danger
                ) { viewModel.selectPage(.deadlist) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: viewModel.currentMinuteDate)
        let isID = viewModel.settings.language == .id
        let base: String
        switch hour {
        case 5..<12: base = isID ? "Selamat pagi" : "Good morning"
        case 12..<18: base = isID ? "Selamat siang" : "Good afternoon"
        default: base = isID ? "Selamat malam" : "Good evening"
        }
        let name = viewModel.settings.callMe.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? base : "\(base), \(name)"
    }

    private func quickTile(icon: String, title: String, subtitle: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Calendar Tab

public struct CalendarTabView: View {
    let viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var selectedDayOffset: Int = 0

    public var body: some View {
        let cal = Calendar.current
        let now = viewModel.currentMinuteDate
        let isID = viewModel.settings.language == .id
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: now) }
        let selectedDate = days.indices.contains(selectedDayOffset) ? days[selectedDayOffset] : now
        let selectedWeekday = cal.component(.weekday, from: selectedDate)
        let dayClasses = viewModel.activeClassSessions.filter { $0.weekday == selectedWeekday }
        let upcoming = viewModel.deadlineStore.items.filter { !$0.isDone }.prefix(3)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(now.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Spacer()
                Button {
                    viewModel.selectPage(.classes)
                } label: {
                    HStack(spacing: 4) {
                        CampusLogoView(campusID: viewModel.settings.campusProfile.logoID, size: 12)
                        Text(viewModel.settings.campusProfile.scheduleName)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(palette.raised))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                    let isSelected = idx == selectedDayOffset
                    let isToday = cal.isDateInToday(day)
                    Button {
                        selectedDayOffset = idx
                    } label: {
                        VStack(spacing: 4) {
                            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(isSelected ? palette.onAccent.opacity(0.85) : palette.text3)
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(size: 13, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? palette.onAccent : (isToday ? palette.legibleAccent : palette.foreground))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? palette.accent : palette.raised)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    if !dayClasses.isEmpty {
                        ForEach(dayClasses) { session in
                            HStack(spacing: 8) {
                                Text(session.formattedTimeRange)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(palette.legibleAccent)
                                    .frame(width: 78, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(session.courseName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(palette.foreground)
                                        .lineLimit(1)
                                    if !session.location.isEmpty {
                                        Text(session.location)
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.text3)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        }
                    }

                    if !upcoming.isEmpty {
                        ForEach(Array(upcoming)) { item in
                            HStack {
                                Circle().fill(palette.accent).frame(width: 6, height: 6)
                                Text(item.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(palette.foreground)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.dueDate.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(palette.text2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        }
                    }

                    if dayClasses.isEmpty && upcoming.isEmpty {
                        Text(isID ? "Tidak ada kelas atau tenggat di hari ini." : "No classes or deadlines on this day.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text2)
                            .padding(.top, 6)
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - To-Do Tab

public struct TodoTabView: View {
    let store: TodoStore
    let palette: ThemePalette
    let soundPlayer: SoundEffectPlayer
    let settings: LumiSettings

    @State private var newTaskText: String = ""

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("Add a task...", text: $newTaskText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                    .onSubmit { addTask() }

                Button {
                    addTask()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }

            if store.items.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("No tasks yet")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.text2)
                    Spacer()
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(store.items) { item in
                            HStack(spacing: 8) {
                                Button {
                                    store.toggle(id: item.id)
                                    soundPlayer.play(.toggle, settings: settings)
                                } label: {
                                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14))
                                        .foregroundStyle(item.isDone ? palette.legibleAccent : palette.text3)
                                }
                                .buttonStyle(.plain)

                                Text(item.title)
                                    .font(.system(size: 12))
                                    .strikethrough(item.isDone)
                                    .foregroundStyle(item.isDone ? palette.text3 : palette.foreground)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Button {
                                    store.remove(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func addTask() {
        guard !newTaskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.add(title: newTaskText)
        newTaskText = ""
        soundPlayer.play(.tap, settings: settings)
    }
}

// MARK: - Study Tab

public struct StudyTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    public var body: some View {
        let stats = viewModel.studyTracker.computeStats()
        let isID = viewModel.settings.language == .id

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isID ? "Sesi Belajar" : "Study Session")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(viewModel.pomodoroTimer.isRunning
                         ? (isID ? "Mode fokus aktif" : "Focus mode active")
                         : (isID ? "Siap mulai fokus" : "Ready to start focusing"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                }
                Spacer()
                Button(viewModel.pomodoroTimer.isRunning
                       ? (isID ? "Jeda" : "Pause")
                       : (isID ? "Mulai Fokus" : "Start Focus")) {
                    viewModel.pomodoroTimer.toggleStartPause()
                    viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.accent))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))

            HStack(spacing: 8) {
                statCard(isID ? "Hari ini" : "Today", value: "\(stats.todayMinutes)m")
                statCard("Streak", value: "\(stats.currentStreakDays)d")
                statCard(isID ? "Sesi" : "Sessions", value: "\(viewModel.pomodoroTimer.completedFocusSessions)")
            }

            HStack {
                Text(isID ? "Lihat grafik 7 hari & teman belajar di tab Sosial" : "View 7-day chart & study friends in Social")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                Spacer()
                Button(isID ? "Buka Sosial →" : "Open Social →") {
                    viewModel.selectPage(.social)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.legibleAccent)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func statCard(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text3)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.foreground)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }
}

// MARK: - Notes Tab

public struct NotesTabView: View {
    @Bindable var store: NotesStore
    let palette: ThemePalette
    let soundPlayer: SoundEffectPlayer
    let settings: LumiSettings

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Quick Notes")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
                Spacer()
                Text("\(store.text.count) chars")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            }

            TextEditor(text: $store.text)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.foreground)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
                .onChange(of: store.text) { oldVal, newVal in
                    if newVal.count > oldVal.count {
                        soundPlayer.play(.typeKey, settings: settings)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Local Deadlines Tab (Deadlist)

public struct DeadlineListTabView: View {
    let store: DeadlineStore
    let palette: ThemePalette

    @State private var title: String = ""
    @State private var hoursFromNow: Double = 2

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("New deadline title...", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                    .onSubmit { addDeadline() }

                Picker("", selection: $hoursFromNow) {
                    Text("+1h").tag(1.0)
                    Text("+2h").tag(2.0)
                    Text("+24h").tag(24.0)
                }
                .labelsHidden()
                .frame(width: 64)

                Button {
                    addDeadline()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }

            if store.items.isEmpty {
                Spacer()
                Text("No local deadlines added.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(store.items) { item in
                            HStack(spacing: 8) {
                                Button {
                                    store.toggle(id: item.id)
                                } label: {
                                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "clock.badge.exclamationmark")
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.isDone ? palette.accent : ThemePalette.danger)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .strikethrough(item.isDone)
                                        .foregroundStyle(item.isDone ? palette.text3 : palette.foreground)
                                    Text(item.dueDate.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text2)
                                }
                                Spacer()
                                Button {
                                    store.remove(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func addDeadline() {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.add(title: cleaned, dueDate: Date().addingTimeInterval(hoursFromNow * 3600))
        title = ""
    }
}

// MARK: - Prompter Tab (Default hidden in dock)

public struct PrompterTabView: View {
    @Bindable var store: NotesStore
    let palette: ThemePalette

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Teleprompter")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.text2)

            TextEditor(text: $store.prompterText)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.foreground)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
