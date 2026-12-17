import AppKit
import LumiLiteCore
import SwiftUI
import UniformTypeIdentifiers

/// Campus › Classes: in-class/next card, parallel-class picks, weekly schedule with renamed
/// names, TA badges and course-plan topics, Not my class, manual classes, and
/// "Where your schedule comes from" (schedule source, SIBANGKU, this term's courses, RPS).
struct CampusClassesPage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var scheduleScope: ScheduleViewScope = .today
    @State private var selectedWeekday: Int? = Calendar.current.component(.weekday, from: Date())
    @State private var renameTarget: RenameTarget?
    @State private var showAddClass = false
    @State private var showSources = false
    @State private var showHiddenCourses = false
    @State private var rpsLinkCourse: CampusCourseSummary?
    @State private var rpsLinkText = ""
    @State private var rpsMessage: String?

    struct RenameTarget: Identifiable {
        let code: String
        let name: String
        var id: String { CourseIdentity.key(code: code, name: name) }
    }

    private static let orderedWeekdays: [(id: Int, en: String, idLabel: String)] = [
        (2, "Mon", "Sen"), (3, "Tue", "Sel"), (4, "Wed", "Rab"), (5, "Thu", "Kam"), (6, "Fri", "Jum"), (7, "Sat", "Sab")
    ]

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }
    private var lmsName: String {
        viewModel.settings.campusProfile.lmsName(uiFacultyMode: viewModel.settings.uiFacultyMode)
    }

    var body: some View {
        let now = viewModel.currentMinuteDate
        let sessions = viewModel.activeClassSessions
        let today = Calendar.current.component(.weekday, from: now)
        let displayState = WeeklyScheduleDisplayState(
            scope: scheduleScope,
            selectedWeekday: selectedWeekday,
            todayWeekday: today,
            sessions: sessions,
            isSynced: viewModel.isScheduleSynced,
            lastSyncedAt: viewModel.scheduleLastSyncedAt,
            campusName: viewModel.settings.campusProfile.shortName,
            providerName: viewModel.scheduleProviderName,
            semesterLabel: viewModel.scheduleParseDiagnostics?.semesterLabel,
            diagnostics: viewModel.scheduleParseDiagnostics
        )
        let filtered = displayState.filteredSessions
        let questions = hub.customization.state.pendingParallelChoices(viewModel.rawClassSessions)

        VStack(alignment: .leading, spacing: 6) {
            dayChips(today: today)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if let card = nowNextCard(sessions: sessions, now: now) {
                        card
                    }

                    ForEach(questions) { question in
                        parallelQuestion(question)
                    }

                    syncSummary(state: displayState)

                    if filtered.isEmpty {
                        emptySchedule(sessions: sessions)
                    } else {
                        ForEach(filtered) { session in
                            sessionRow(session, now: now, showDay: scheduleScope == .week && selectedWeekday == nil)
                        }
                    }

                    HStack(spacing: 5) {
                        CampusChipButton(label: isID ? "Tambah kelas" : "Add class", systemImage: "plus", palette: palette) {
                            showAddClass.toggle()
                        }
                        CampusChipButton(label: isID ? "Asal jadwalmu" : "Where your schedule comes from",
                                         systemImage: showSources ? "chevron.up" : "chevron.down", palette: palette) {
                            showSources.toggle()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)

                    if showAddClass {
                        AddManualClassForm(viewModel: viewModel, palette: palette, initialWeekday: selectedWeekday ?? today) {
                            showAddClass = false
                        }
                    }

                    if showSources {
                        sourcesPanel(now: now)
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .popover(item: $renameTarget) { target in
            CourseRenamePopover(
                originalName: target.name,
                lmsName: lmsName,
                currentName: hub.displayName(code: target.code, name: target.name),
                isID: isID,
                palette: palette,
                onSave: { text in
                    hub.customization.rename(code: target.code, name: target.name, to: text)
                    renameTarget = nil
                },
                onCancel: { renameTarget = nil }
            )
        }
    }

    // MARK: Header chips

    private func dayChips(today: Int) -> some View {
        HStack(spacing: 4) {
            chip(isID ? "Hari Ini" : "Today", selected: scheduleScope == .today && selectedWeekday == today) {
                scheduleScope = .today
                selectedWeekday = today
            }
            chip(isID ? "Mingguan" : "Week", selected: scheduleScope == .week && selectedWeekday == nil) {
                scheduleScope = .week
                selectedWeekday = nil
            }
            Divider().frame(height: 12).overlay(palette.rim).padding(.horizontal, 2)
            ForEach(Self.orderedWeekdays, id: \.id) { day in
                let selected = selectedWeekday == day.id
                Button {
                    scheduleScope = .today
                    selectedWeekday = day.id
                } label: {
                    Text(isID ? day.idLabel : day.en)
                        .font(.system(size: 10, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? palette.onAccent : (today == day.id ? palette.legibleAccent : palette.text2))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(selected ? palette.accent : palette.raised))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? palette.onAccent : palette.text2)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3)
                .background(Capsule().fill(selected ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
    }

    // MARK: Now / next

    private func nowNextCard(sessions: [ClassSession], now: Date) -> AnyView? {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: now)
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        if let current = sessions.first(where: {
            $0.weekday == weekday && $0.startHour * 60 + $0.startMinute <= minutes && $0.endHour * 60 + $0.endMinute > minutes
        }) {
            let until = String(format: "%02d:%02d", current.endHour, current.endMinute)
            return AnyView(classCard(
                eyebrow: isID ? "Sedang kuliah · sampai \(until)" : "In class now · until \(until)",
                session: current, now: now
            ))
        }
        // Next class within the coming 7 days.
        var best: (ClassSession, Date)?
        for session in sessions {
            for offset in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)),
                      cal.component(.weekday, from: day) == session.weekday,
                      let start = cal.date(bySettingHour: session.startHour, minute: session.startMinute, second: 0, of: day),
                      start > now else { continue }
                if best == nil || start < best!.1 { best = (session, start) }
                break
            }
        }
        guard let (next, start) = best else { return nil }
        let when = cal.isDateInToday(start)
            ? CampusDueSections.relative(start, now: now, isID: isID)
            : "\(CampusFormat.day(start, isID: isID)) \(CampusFormat.time(start))"
        return AnyView(classCard(eyebrow: isID ? "Kelas berikutnya · \(when)" : "Next class · \(when)", session: next, now: now))
    }

    private func classCard(eyebrow: String, session: ClassSession, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(eyebrow).font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.legibleAccent).textCase(.uppercase)
            HStack(spacing: 4) {
                Text(hub.displayName(code: session.courseCode, name: session.courseName))
                    .font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.foreground).lineLimit(1)
                if hub.customization.isTA(code: session.courseCode, name: session.courseName) { TABadge(palette: palette) }
            }
            HStack(spacing: 4) {
                Text(session.formattedTimeRange)
                if !session.location.isEmpty { Text("· \(session.location)") }
            }
            .font(.system(size: 10)).foregroundStyle(palette.text2)
            if let topic = hub.topicThisWeek(code: session.courseCode, name: session.courseName, now: now) {
                Text((isID ? "Topik minggu ini: " : "This week: ") + topic)
                    .font(.system(size: 10)).foregroundStyle(palette.text2).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .campusRow(palette, highlighted: true)
    }

    // MARK: Parallel class pick

    private func parallelQuestion(_ question: ParallelClassQuestion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(isID ? "Kamu di kelas \(question.courseName) yang mana?" : "Which class of \(question.courseName) are you in?")
                .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.foreground)
            HStack(spacing: 4) {
                ForEach(question.sections, id: \.self) { section in
                    CampusChipButton(label: section, palette: palette) {
                        hub.customization.chooseParallelClass(courseKey: question.courseKey, section: section)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .campusRow(palette)
    }

    // MARK: Schedule rows

    private func syncSummary(state: WeeklyScheduleDisplayState) -> some View {
        HStack(spacing: 6) {
            Circle().fill(state.isSynced ? palette.chargeColor : palette.text3).frame(width: 5.5, height: 5.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.statusSummaryText(isID: isID))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                HStack(spacing: 4) {
                    Text(CampusFormat.synced(state.lastSyncedAt, isID: isID, now: viewModel.currentMinuteDate))
                    if state.sessions.isEmpty, let diag = state.diagnosticsSummaryText(isID: isID) {
                        Text("· \(diag)").foregroundStyle(palette.text3)
                    }
                }
                .font(.system(size: 9.5)).foregroundStyle(palette.text2).lineLimit(1)
            }
            Spacer(minLength: 4)
            if viewModel.unifiedSSOSyncService.isSyncing {
                ProgressView().controlSize(.mini)
            } else {
                CampusChipButton(label: isID ? "Sinkron" : "Sync now", prominent: true, palette: palette) {
                    viewModel.triggerUnifiedCampusSSOSync()
                }
            }
        }
        .campusRow(palette)
    }

    private func emptySchedule(sessions: [ClassSession]) -> some View {
        VStack(spacing: 4) {
            Image(systemName: viewModel.isScheduleSynced ? "checkmark.circle.fill" : "calendar.badge.clock")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(viewModel.isScheduleSynced ? palette.chargeColor : palette.text3)
            Text(sessions.isEmpty
                 ? (viewModel.isScheduleSynced
                    ? (isID ? "Tersinkronisasi (0 kelas di semester aktif)" : "Synced (0 classes in active semester)")
                    : (isID ? "Jadwal belum tersinkron." : "Schedule not synced yet."))
                 : (isID ? "Tidak ada kelas di hari ini." : "No classes on this day."))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground)
            if let err = viewModel.scheduleSyncError, sessions.isEmpty, !viewModel.isScheduleSynced {
                Text(err).font(.system(size: 10)).foregroundStyle(palette.dangerColor).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func sessionRow(_ session: ClassSession, now: Date, showDay: Bool) -> some View {
        let isManual = session.id.hasPrefix("manual-")
        let isTA = hub.customization.isTA(code: session.courseCode, name: session.courseName)
        let name = hub.displayName(code: session.courseCode, name: session.courseName)
        let topic = hub.topicThisWeek(code: session.courseCode, name: session.courseName, now: now)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if showDay {
                    Text(dayName(session.weekday)).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.text3)
                }
                Text(session.formattedTimeRange)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.legibleAccent)
            }
            .frame(width: 82, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                    if isTA { TABadge(palette: palette).help(isID ? "Kamu mengajar mata kuliah ini (TA)" : "You teach this course (TA)") }
                    if isManual {
                        Text(isID ? "Ditambahkan olehmu" : "Added by you").font(.system(size: 8.5)).foregroundStyle(palette.text3)
                    }
                }
                HStack(spacing: 4) {
                    if let topic { Text(topic).foregroundStyle(palette.text2).lineLimit(1) }
                    if !session.location.isEmpty { Text(topic == nil ? session.location : "· \(session.location)").foregroundStyle(palette.text3) }
                }
                .font(.system(size: 10))
            }
            Spacer(minLength: 0)
            CourseActionsMenu(code: session.courseCode, name: CourseIdentity.baseName(session.courseName), hub: hub, isID: isID, lmsName: lmsName, palette: palette,
                              onRename: { renameTarget = RenameTarget(code: session.courseCode, name: CourseIdentity.baseName(session.courseName)) },
                              onChange: { viewModel.refreshCampusDerivedState() })
            Button {
                hub.customization.hideSession(id: session.id)
            } label: {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)
            .help(isManual
                  ? (isID ? "Hapus \(name)" : "Remove \(name)")
                  : (isID ? "Bukan kelasku: sembunyikan \(name) di hari ini" : "Not my class: hide \(name) on this day"))
        }
        .campusRow(palette)
    }

    private func dayName(_ weekday: Int) -> String {
        let symbols = isID ? ["Min", "Sen", "Sel", "Rab", "Kam", "Jum", "Sab"] : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return symbols[max(0, min(6, weekday - 1))]
    }

    // MARK: Where your schedule comes from

    private func sourcesPanel(now: Date) -> some View {
        let campus = viewModel.settings.campusProfile
        let courses = hub.knownCourses(deadlines: viewModel.rawLMSDeadlines, sessions: viewModel.rawClassSessions + hub.customization.state.manualClasses)
        let hiddenCount = courses.filter { hub.customization.state.isHidden(code: $0.code, name: $0.name) }.count
        let sessionNames = Set(viewModel.activeClassSessions.map { CourseIdentity.nameKey($0.courseName) })
        let withoutDays = courses.filter {
            !sessionNames.contains($0.nameKey)
                && !hub.customization.state.isHidden(code: $0.code, name: $0.name)
                && !hub.customization.isTA(code: $0.code, name: $0.name)
        }.count
        let visibleCourses = courses.filter { showHiddenCourses || !hub.customization.state.isHidden(code: $0.code, name: $0.name) }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(isID ? "Asal jadwalmu" : "Where your schedule comes from")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(palette.foreground)
                if withoutDays > 0 {
                    Text(isID ? "\(withoutDays) tanpa hari kuliah" : "\(withoutDays) without class days")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.warnColor)
                }
                if CampusExamsGate.isSibangkuAvailable(campus: campus, uiFacultyMode: viewModel.settings.uiFacultyMode),
                   hub.sibangkuState == .needsSignIn {
                    Text(isID ? "SIBANGKU perlu sign in" : "SIBANGKU needs a sign-in")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.warnColor)
                }
            }

            sourceRow(
                icon: "calendar",
                title: campus == .ui ? (isID ? "Rencana studi \(viewModel.scheduleProviderName)" : "\(viewModel.scheduleProviderName) study plan") : viewModel.scheduleProviderName,
                subtitle: viewModel.scheduleLastSyncedAt.map {
                    isID ? "\(viewModel.rawClassSessions.count) kelas mingguan · dibaca \(CampusDueSections.relative($0, now: now, isID: true))"
                         : "\(viewModel.rawClassSessions.count) weekly classes · read \(CampusDueSections.relative($0, now: now, isID: false))"
                } ?? (isID ? "Waktu dan ruang kelas resmi, dari rencana studimu." : "Official class times and rooms, from your study plan."),
                action: (isID ? "Baca lagi" : "Read again", { viewModel.triggerUnifiedCampusSSOSync() })
            )

            if CampusExamsGate.isSibangkuAvailable(campus: campus, uiFacultyMode: viewModel.settings.uiFacultyMode) {
                sourceRow(
                    icon: "chair",
                    title: isID ? "Bangku ujian SIBANGKU" : "SIBANGKU exam seats",
                    subtitle: sibangkuSubtitle(now: now),
                    action: (hub.sibangku == nil ? (isID ? "Hubungkan" : "Connect") : (isID ? "Baca lagi" : "Read again"), {
                        viewModel.triggerUnifiedCampusSSOSync()
                    })
                )
            }

            HStack(spacing: 5) {
                Text(isID ? "Mata kuliah semester ini" : "This term's courses")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(palette.text2)
                if hiddenCount > 0 {
                    Button(showHiddenCourses
                           ? (isID ? "Sembunyikan yang disembunyikan" : "Hide hidden")
                           : (isID ? "\(hiddenCount) disembunyikan" : "\(hiddenCount) hidden")) {
                        showHiddenCourses.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.legibleAccent)
                }
                Spacer(minLength: 0)
            }

            if courses.isEmpty {
                Text(isID ? "Belum ada mata kuliah di periode ini. Sync dulu." : "No courses this period yet. Sync first.")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3)
            }
            ForEach(visibleCourses) { course in
                courseRow(course)
            }

            if let rpsMessage {
                Text(rpsMessage).font(.system(size: 9.5)).foregroundStyle(palette.text2)
            }

            HStack(spacing: 6) {
                Text(isID ? "Minggu 1 dimulai" : "Week 1 starts").font(.system(size: 9.5)).foregroundStyle(palette.text2)
                DatePicker("", selection: Binding(
                    get: { hub.customization.state.termStart ?? CampusTermCalendar.defaultTermStart(now: now) },
                    set: { hub.customization.setTermStart(CampusTermCalendar.mondayOnOrAfter($0)) }
                ), displayedComponents: .date)
                .labelsHidden()
                .controlSize(.mini)
                .datePickerStyle(.field)
                if let week = CampusTermCalendar.currentWeek(termStart: hub.customization.state.termStart ?? CampusTermCalendar.defaultTermStart(now: now), now: now) {
                    Text(isID ? "· minggu ke-\(week)" : "· week \(week)").font(.system(size: 9.5)).foregroundStyle(palette.text3)
                }
                Spacer(minLength: 0)
            }

            if !hub.customization.state.hiddenSessionIDs.isEmpty {
                CampusChipButton(label: isID ? "Tampilkan lagi kelas yang disembunyikan" : "Show hidden classes again", systemImage: "eye", palette: palette) {
                    hub.customization.unhideAllSessions()
                }
            }

            Button {
                hub.customization.resetAll()
                viewModel.refreshCampusDerivedState()
            } label: {
                Text(isID ? "Mulai ulang: lupakan pilihanku dan baca mata kuliahnya lagi" : "Start over: forget my picks and read the courses again")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.dangerColor)
            }
            .buttonStyle(.plain)
            .help(isID ? "Menghapus nama sendiri, kelas yang dihapus, tanda TA, dan mata kuliah yang disembunyikan" : "Clears your names, removed classes, TA marks and hidden courses")
        }
        .campusRow(palette)
        .sheet(item: $rpsLinkCourse) { course in
            rpsLinkSheet(course)
        }
    }

    private func sibangkuSubtitle(now: Date) -> String {
        if hub.sibangkuState == .needsSignIn {
            return isID ? "Sudah keluar. Sign in supaya island bisa memberi tahu saat bangku ujian keluar." : "Signed out. Sign in so the island can tell you when exam seats are out."
        }
        guard let snap = hub.sibangku else {
            return isID ? "Bangku dan ruanganmu untuk UTS dan UAS, begitu keluar." : "Your seat and room for UTS and UAS, the moment they are out."
        }
        let when = CampusDueSections.relative(snap.checkedAt, now: now, isID: isID)
        if snap.seats.isEmpty {
            return isID ? "Bangku belum keluar · dicek \(when)" : "No seats out yet · checked \(when)"
        }
        return isID ? "\(snap.seats.count) bangku ujian · dibaca \(when)" : "\(snap.seats.count) exam seats · read \(when)"
    }

    private func sourceRow(icon: String, title: String, subtitle: String, action: (String, () -> Void)) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(palette.legibleAccent).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.foreground)
                Text(subtitle).font(.system(size: 9.5)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            CampusChipButton(label: action.0, palette: palette, action: action.1)
        }
    }

    private func courseRow(_ course: CampusCourseSummary) -> some View {
        let hidden = hub.customization.state.isHidden(code: course.code, name: course.name)
        let isTA = hub.customization.isTA(code: course.code, name: course.name)
        let autoTA = hub.customization.state.isTAAutoDetected(code: course.code, name: course.name)
        let display = hub.displayName(code: course.code, name: course.name)
        let plan = hub.rpsPlan(code: course.code, name: course.name)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(display).font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(hidden ? palette.text3 : palette.foreground).lineLimit(1)
                        if isTA { TABadge(palette: palette) }
                    }
                    Text([
                        course.code.isEmpty ? nil : course.code,
                        display != course.name ? (isID ? "\(course.name) di \(lmsName)" : "\(course.name) on \(lmsName)") : nil,
                        hidden ? (isID ? "Disembunyikan dari jadwal" : "Hidden from the schedule") : nil,
                        isTA ? (autoTA ? (isID ? "TA terdeteksi dari \(lmsName)" : "TA detected from \(lmsName)") : (isID ? "Ditandai TA" : "Marked TA")) : nil,
                        course.origins == [.deadlines] ? (isID ? "Hanya di Due" : "On Due only, not among your in-progress courses") : nil
                    ].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 9)).foregroundStyle(palette.text3).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    renameTarget = RenameTarget(code: course.code, name: course.name)
                } label: {
                    Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(palette.text2)
                }
                .buttonStyle(.plain)
                .help(isID ? "Beri nama sendiri" : "Give it your own name")
                Button {
                    hub.customization.setTA(code: course.code, name: course.name, isTA: !isTA)
                    viewModel.refreshCampusDerivedState()
                } label: {
                    Text("TA").font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(isTA ? palette.onAccent : palette.text3)
                        .padding(.horizontal, 4).padding(.vertical, 1.5)
                        .background(Capsule().fill(isTA ? palette.infoColor : palette.pressed))
                }
                .buttonStyle(.plain)
                .help(isTA
                      ? (isID ? "Kembalikan aktivitasnya ke Due" : "Bring its activities back to Due")
                      : (isID ? "Kamu asisten dosen di mata kuliah ini: aktivitasnya tidak masuk Due" : "You're a teaching assistant for this course: its activities stay off Due"))
                Button {
                    hub.customization.setHidden(code: course.code, name: course.name, hidden: !hidden)
                    viewModel.refreshCampusDerivedState()
                } label: {
                    Image(systemName: hidden ? "eye" : "eye.slash").font(.system(size: 10)).foregroundStyle(palette.text2)
                }
                .buttonStyle(.plain)
                .help(hidden
                      ? (isID ? "Kembalikan ke jadwal dan Due-mu" : "Bring it back to your schedule and Due")
                      : (isID ? "Keluarkan dari jadwal dan Due-mu" : "Leave it out of your schedule and Due"))
                Menu {
                    Button(isID ? "Baca file RPS (PDF/Word)…" : "Read course plan file (PDF/Word)…") { pickRPSFile(for: course) }
                    Button(isID ? "Pakai tautan Google Docs…" : "Use a Google Docs link…") {
                        rpsLinkText = ""
                        rpsLinkCourse = course
                    }
                    if plan != nil {
                        Button(isID ? "Lupakan RPS" : "Forget course plan") {
                            hub.customization.setRPSPlan(nil, code: course.code, name: course.name)
                        }
                    }
                } label: {
                    Image(systemName: plan == nil ? "doc.badge.plus" : "doc.text.fill").font(.system(size: 10)).foregroundStyle(palette.text2)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(isID ? "Topik dari rencana mata kuliah" : "Topics from the course plan")
            }
            if let plan {
                Text(isID ? "Topik dari “\(plan.sourceName)” · \(plan.entryCount) entri" : "Topics from “\(plan.sourceName)” · \(plan.entryCount) entries")
                    .font(.system(size: 9)).foregroundStyle(palette.text3)
            }
        }
        .padding(.vertical, 2)
    }

    private func pickRPSFile(for course: CampusCourseSummary) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .rtf, .plainText, UTType(filenameExtension: "docx") ?? .data, UTType(filenameExtension: "doc") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rpsMessage = isID ? "Membaca file RPS…" : "Reading course plan file…"
        let courseCode = course.code
        let courseName = course.name
        let isIDCopy = isID
        Task {
            do {
                let plan = try await RPSDocumentLoader.loadPlanAsync(fromFile: url)
                hub.customization.setRPSPlan(plan, code: courseCode, name: courseName)
                rpsMessage = isIDCopy
                    ? "Topik dari filemu “\(plan.sourceName)” · \(plan.entryCount) entri"
                    : "Topics from your file “\(plan.sourceName)” · \(plan.entryCount) entries"
            } catch let docError as RPSDocumentError {
                switch docError {
                case .noTopics:
                    rpsMessage = isIDCopy ? "Tidak ada tanggal atau nomor minggu di file itu" : docError.localizedDescription
                case .fileTooLarge(let maxBytes):
                    let mb = max(1, maxBytes / 1_048_576)
                    rpsMessage = isIDCopy ? "File terlalu besar (maks \(mb) MB)" : docError.localizedDescription
                case .unreadable, .unsupportedLink:
                    rpsMessage = isIDCopy ? "Tidak bisa membaca file itu · coba PDF atau Word" : docError.localizedDescription
                }
            } catch {
                rpsMessage = isIDCopy ? "Tidak bisa membaca file itu · coba PDF atau Word" : error.localizedDescription
            }
        }
    }

    private func rpsLinkSheet(_ course: CampusCourseSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isID ? "Tautan Google Docs untuk \(hub.displayName(code: course.code, name: course.name))" : "Google Docs link for \(hub.displayName(code: course.code, name: course.name))")
                .font(.system(size: 12, weight: .bold))
            TextField("https://docs.google.com/document/d/…", text: $rpsLinkText)
                .textFieldStyle(.roundedBorder)
            Text(isID ? "Hanya dokumen yang bisa dibuka siapa pun dengan tautan." : "Only documents anyone with the link can open.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(isID ? "Batal" : "Cancel") { rpsLinkCourse = nil }.keyboardShortcut(.cancelAction)
                Button(isID ? "Baca" : "Read") {
                    guard let url = URL(string: rpsLinkText.trimmingCharacters(in: .whitespaces)) else { return }
                    let courseCode = course.code
                    let courseName = course.name
                    rpsLinkCourse = nil
                    Task {
                        do {
                            let plan = try await RPSDocumentLoader.plan(fromGoogleDocsLink: url)
                            hub.customization.setRPSPlan(plan, code: courseCode, name: courseName)
                            rpsMessage = isID ? "Topik dari “\(plan.sourceName)” · \(plan.entryCount) entri" : "Topics from “\(plan.sourceName)” · \(plan.entryCount) entries"
                        } catch {
                            rpsMessage = error.localizedDescription
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 340)
    }
}

/// Course / Day / Starts / Ends / Room (optional).
struct AddManualClassForm: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    let initialWeekday: Int
    let onDone: () -> Void

    @State private var courseName = ""
    @State private var courseCode = ""
    @State private var weekday = 2
    @State private var start = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var end = Calendar.current.date(bySettingHour: 9, minute: 40, second: 0, of: Date()) ?? Date()
    @State private var room = ""

    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let hub = viewModel.campusHub
        let courses = hub.knownCourses(deadlines: viewModel.rawLMSDeadlines, sessions: viewModel.rawClassSessions)
        let cal = Calendar.current
        let startMinutes = cal.component(.hour, from: start) * 60 + cal.component(.minute, from: start)
        let endMinutes = cal.component(.hour, from: end) * 60 + cal.component(.minute, from: end)
        let valid = !courseName.trimmingCharacters(in: .whitespaces).isEmpty && endMinutes > startMinutes

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                TextField(isID ? "Mata kuliah" : "Course", text: $courseName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))
                if !courses.isEmpty {
                    Menu {
                        ForEach(courses) { course in
                            Button(hub.displayName(code: course.code, name: course.name)) {
                                courseName = course.name
                                courseCode = course.code
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet").font(.system(size: 10))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            HStack(spacing: 5) {
                Picker(isID ? "Hari" : "Day", selection: $weekday) {
                    ForEach(2...7, id: \.self) { day in
                        Text(cal.weekdaySymbols[day - 1]).tag(day)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 100)
                DatePicker(isID ? "Mulai" : "Starts", selection: $start, displayedComponents: .hourAndMinute)
                    .labelsHidden().controlSize(.small).datePickerStyle(.field)
                Text("–").foregroundStyle(palette.text3)
                DatePicker(isID ? "Selesai" : "Ends", selection: $end, displayedComponents: .hourAndMinute)
                    .labelsHidden().controlSize(.small).datePickerStyle(.field)
            }
            TextField(isID ? "Ruang (opsional)" : "Room (optional)", text: $room)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5))
            HStack {
                Spacer()
                CampusChipButton(label: isID ? "Batal" : "Cancel", palette: palette, action: onDone)
                CampusChipButton(label: isID ? "Tambah" : "Add", prominent: valid, palette: palette) {
                    guard valid else { return }
                    hub.customization.addManualClass(
                        courseName: courseName,
                        courseCode: courseCode,
                        weekday: weekday,
                        startHour: startMinutes / 60, startMinute: startMinutes % 60,
                        endHour: endMinutes / 60, endMinute: endMinutes % 60,
                        room: room
                    )
                    onDone()
                }
            }
        }
        .campusRow(palette)
        .onAppear { weekday = (2...7).contains(initialWeekday) ? initialWeekday : 2 }
    }
}
