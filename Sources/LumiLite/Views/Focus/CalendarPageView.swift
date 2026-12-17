import LumiLiteCore
import SwiftUI

extension NotchViewModel {
    /// Everything Calendar and Today draw from, in one place (campus classes stay provider-driven).
    @MainActor
    var agendaSources: AgendaSources {
        let prefs = FocusExtras.shared.calendarPrefs
        return AgendaSources(
            classes: displayClassSessions,
            slots: prefs.slots,
            lmsDeadlines: isLMSConnected ? displayLMSDeadlines : [],
            localDeadlines: deadlineStore.items,
            todos: todoStore.items,
            acceptedBlocks: prefs.acceptedBlocks
        )
    }
}

// MARK: - Calendar (Lumi `AZ`)

public struct CalendarTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    let isFullscreen: Bool

    @State private var anchor = Date()
    @State private var selected = Date()
    @State private var showLegend = false
    @State private var slotTitle = ""
    @State private var slotStart = 9 * 60
    @State private var slotEnd = 10 * 60
    @State private var showSlotForm = false
    @State private var quickTodo = ""

    private let agg = CalendarAggregator()
    private let planner = StudyPlanner()

    public init(viewModel: NotchViewModel, palette: ThemePalette, isFullscreen: Bool = false) {
        self.viewModel = viewModel
        self.palette = palette
        self.isFullscreen = isFullscreen
    }

    private var prefs: CalendarPreferencesStore { FocusExtras.shared.calendarPrefs }
    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }
    private var now: Date { viewModel.currentMinuteDate }

    public var body: some View {
        let sources = viewModel.agendaSources
        VStack(alignment: .leading, spacing: 7) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 9) {
                    if isFullscreen {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(alignment: .leading, spacing: 8) {
                                grid(sources: sources)
                                legendRow(sources: sources)
                            }
                            .frame(maxWidth: .infinity)
                            VStack(alignment: .leading, spacing: 9) {
                                agenda(sources: sources)
                                studyPlan(sources: sources)
                            }
                            .frame(maxWidth: 420)
                        }
                    } else {
                        grid(sources: sources)
                        legendRow(sources: sources)
                        agenda(sources: sources)
                        studyPlan(sources: sources)
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            anchor = now
            selected = now
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text(headerTitle)
                .font(.system(size: isFullscreen ? 18 : 14, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)
            FocusIconButton(systemImage: "chevron.left", help: isID ? "Sebelumnya" : "Previous", palette: palette, size: 22) { step(-1) }
            FocusIconButton(systemImage: "chevron.right", help: isID ? "Berikutnya" : "Next", palette: palette, size: 22) { step(1) }
            Spacer(minLength: 4)
            if !Calendar.current.isDate(selected, inSameDayAs: now) || !isVisible(now) {
                FocusChip(title: isID ? "Kembali ke hari ini, \(FocusFormat.day(now, language: lang, style: "d MMM"))"
                                      : "Back to today, \(FocusFormat.day(now, language: lang, style: "d MMM"))",
                          systemImage: "arrow.uturn.backward", palette: palette) {
                    anchor = now
                    selected = now
                }
            }
            Picker("", selection: Binding(get: { prefs.viewMode }, set: { prefs.viewMode = $0 })) {
                ForEach(CalendarViewMode.allCases) { Text($0.title(language: lang)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
            FocusIconButton(systemImage: "paintpalette", help: isID ? "Arti warna" : "What the colours mean", palette: palette, size: 22) { showLegend = true }
                .popover(isPresented: $showLegend, arrowEdge: .bottom) { legendEditor }
            if !isFullscreen {
                FocusIconButton(systemImage: "arrow.up.left.and.arrow.down.right", help: isID ? "Layar penuh" : "Fullscreen", palette: palette, size: 22) {
                    FullscreenPageController.shared.present(.calendar, viewModel: viewModel)
                }
                Button { viewModel.selectPage(.classes) } label: {
                    CampusLogoView(campusID: viewModel.settings.campusProfile.logoID, size: 13)
                        .padding(4)
                        .background(Circle().fill(palette.raised))
                }
                .buttonStyle(.plain)
                .help(viewModel.settings.campusProfile.scheduleName)
            } else {
                FocusIconButton(systemImage: "xmark", help: isID ? "Tutup (Esc)" : "Close (Esc)", palette: palette, size: 22) {
                    FullscreenPageController.shared.dismiss()
                }
            }
        }
    }

    private var headerTitle: String {
        switch prefs.viewMode {
        case .month: return FocusFormat.day(anchor, language: lang, style: "MMMM yyyy")
        case .week:
            let w = agg.weekDays(containing: anchor)
            return "\(FocusFormat.day(w[0], language: lang, style: "d MMM")) – \(FocusFormat.day(w[6], language: lang, style: "d MMM"))"
        case .day: return FocusFormat.day(selected, language: lang, style: "EEEE d MMM")
        }
    }

    private func step(_ delta: Int) {
        anchor = agg.shift(prefs.viewMode == .day ? selected : anchor, mode: prefs.viewMode, by: delta)
        switch prefs.viewMode {
        case .day, .week: selected = anchor
        case .month:
            selected = Calendar.current.isDate(anchor, equalTo: now, toGranularity: .month) ? now : agg.startOfMonth(anchor)
        }
    }

    private func isVisible(_ day: Date) -> Bool {
        switch prefs.viewMode {
        case .month: return Calendar.current.isDate(day, equalTo: anchor, toGranularity: .month)
        case .week: return agg.weekDays(containing: anchor).contains { Calendar.current.isDate($0, inSameDayAs: day) }
        case .day: return Calendar.current.isDate(day, inSameDayAs: selected)
        }
    }

    // MARK: Grid

    @ViewBuilder
    private func grid(sources: AgendaSources) -> some View {
        switch prefs.viewMode {
        case .month:
            let rows = agg.monthGrid(for: anchor)
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    ForEach(rows[0], id: \.self) { d in
                        Text(FocusFormat.day(d, language: lang, style: "EEE"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.text3)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(rows, id: \.self) { week in
                    HStack(spacing: 3) {
                        ForEach(week, id: \.self) { d in dayCell(d, sources: sources, inMonth: Calendar.current.isDate(d, equalTo: anchor, toGranularity: .month)) }
                    }
                }
            }
        case .week:
            HStack(spacing: 4) {
                ForEach(agg.weekDays(containing: anchor), id: \.self) { d in
                    weekColumn(d, sources: sources)
                }
            }
        case .day:
            EmptyView()
        }
    }

    private func dayCell(_ day: Date, sources: AgendaSources, inMonth: Bool) -> some View {
        let isSel = Calendar.current.isDate(day, inSameDayAs: selected)
        let isToday = Calendar.current.isDate(day, inSameDayAs: now)
        let kinds = agg.kinds(on: day, sources: sources, hidden: prefs.hiddenKinds)
        return Button { selected = day } label: {
            VStack(spacing: 2) {
                Text(FocusFormat.day(day, language: lang, style: "d"))
                    .font(.system(size: isFullscreen ? 13 : 11, weight: isToday ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSel ? palette.onAccent : (isToday ? palette.legibleAccent : (inMonth ? palette.foreground : palette.text3)))
                HStack(spacing: 2) {
                    ForEach(kinds.prefix(4), id: \.self) { k in KindMark(style: prefs.style(for: k), size: 4.5) }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: isFullscreen ? 44 : 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isSel ? palette.accent : (inMonth ? palette.raised : .clear)))
        }
        .buttonStyle(.plain)
    }

    private func weekColumn(_ day: Date, sources: AgendaSources) -> some View {
        let isSel = Calendar.current.isDate(day, inSameDayAs: selected)
        let isToday = Calendar.current.isDate(day, inSameDayAs: now)
        let events = agg.events(on: day, sources: sources, hidden: prefs.hiddenKinds)
        return Button { selected = day } label: {
            VStack(spacing: 3) {
                Text(FocusFormat.day(day, language: lang, style: "EEE"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSel ? palette.onAccent.opacity(0.85) : palette.text3)
                Text(FocusFormat.day(day, language: lang, style: "d"))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isSel ? palette.onAccent : (isToday ? palette.legibleAccent : palette.foreground))
                VStack(spacing: 2) {
                    ForEach(events.prefix(isFullscreen ? 8 : 3)) { e in
                        HStack(spacing: 3) {
                            KindMark(style: prefs.style(for: e.kind), size: 4.5)
                            Text(e.title).font(.system(size: 8.5)).lineLimit(1)
                        }
                        .foregroundStyle(isSel ? palette.onAccent : palette.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if events.count > (isFullscreen ? 8 : 3) {
                        Text("+\(events.count - (isFullscreen ? 8 : 3))").font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(isSel ? palette.onAccent : palette.text3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: isFullscreen ? 160 : 74, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isSel ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
    }

    // MARK: Legend

    private func legendRow(sources: AgendaSources) -> some View {
        let kinds = agg.kindsInMonth(of: anchor, sources: sources)
        return Group {
            if !kinds.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isID ? "Bulan ini · ketuk untuk menyembunyikan" : "This month · tap one to hide it")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(kinds) { k in
                                let hidden = prefs.hiddenKinds.contains(k)
                                Button { prefs.toggleHidden(k) } label: {
                                    HStack(spacing: 4) {
                                        KindMark(style: prefs.style(for: k))
                                        Text(k.title(language: lang))
                                    }
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(hidden ? palette.text3 : palette.text2)
                                    .strikethrough(hidden)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(palette.raised))
                                    .opacity(hidden ? 0.55 : 1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var legendEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isID ? "Arti warna" : "What the colours mean").font(.system(size: 12, weight: .semibold))
            Text(isID ? "Ubah warna dan bentuk" : "Change colours and shapes").font(.system(size: 10.5)).foregroundStyle(.secondary)
            ForEach(CalendarEventKind.allCases) { kind in
                let style = prefs.style(for: kind)
                HStack(spacing: 8) {
                    KindMark(style: style, size: 9).frame(width: 18)
                    Text(kind.title(language: lang)).font(.system(size: 11)).frame(width: 110, alignment: .leading)
                    Menu {
                        ForEach(NoteLabel.swatches + [kind.defaultColorHex], id: \.self) { hex in
                            Button(hex == style.colorHex ? "● \(hex)" : hex) { prefs.setColor(hex, for: kind) }
                        }
                    } label: { Circle().fill(Color(hex: style.colorHex)).frame(width: 12, height: 12) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
                    Picker("", selection: Binding(get: { style.shape }, set: { prefs.setShape($0, for: kind) })) {
                        ForEach(CalendarMarkShape.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 90)
                    Button(isID ? "Reset \(kind.title(language: lang))" : "Reset \(kind.title(language: lang))") { prefs.resetStyle(for: kind) }
                        .font(.system(size: 10))
                        .disabled(!prefs.isCustomized(kind))
                }
            }
        }
        .padding(12)
    }

    // MARK: Agenda

    private func agenda(sources: AgendaSources) -> some View {
        let all = agg.events(on: selected, sources: sources, hidden: prefs.hiddenKinds)
        let split = agg.splitEarlier(all, day: selected, now: now)
        let isToday = Calendar.current.isDate(selected, inSameDayAs: now)
        let shown = (isToday && prefs.hideEarlier) ? split.upcoming : all
        let weekday = Calendar.current.component(.weekday, from: selected)
        let dayName = FocusFormat.day(selected, language: lang, style: "EEEE")

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(FocusFormat.day(selected, language: lang, style: "EEEE, d MMM"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Spacer()
                if isToday && !split.earlier.isEmpty {
                    Button(prefs.hideEarlier
                           ? (isID ? "\(split.earlier.count) sebelumnya" : "\(split.earlier.count) earlier")
                           : (isID ? "Sembunyikan yang lewat" : "Hide earlier")) {
                        prefs.hideEarlier.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.legibleAccent)
                }
            }

            if shown.isEmpty {
                Text(all.isEmpty
                     ? (isID ? "Tidak ada apa-apa di hari ini." : "Nothing on this day.")
                     : (isID ? "Semua acara hari ini sudah lewat." : "Everything today is done."))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
            }
            ForEach(shown) { e in eventRow(e, dayName: dayName) }

            // "Every {day}: what's on?"
            if showSlotForm {
                VStack(alignment: .leading, spacing: 5) {
                    TextField(isID ? "Setiap \(dayName): ada apa?" : "Every \(dayName): what's on?", text: $slotTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(palette.raised))
                        .onSubmit { addSlot(weekday: weekday) }
                    HStack(spacing: 6) {
                        timeStepper(isID ? "Mulai" : "Starts", minutes: $slotStart)
                        timeStepper(isID ? "Selesai" : "Ends", minutes: $slotEnd)
                        Spacer()
                        Button(isID ? "Tambahkan ke setiap \(dayName)" : "Add to every \(dayName)") { addSlot(weekday: weekday) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.legibleAccent)
                            .disabled(slotTitle.trimmingCharacters(in: .whitespaces).isEmpty || slotEnd <= slotStart)
                    }
                }
            }

            HStack(spacing: 6) {
                TextField(isID ? "Tambah to-do di hari ini" : "Add a to-do on this day", text: $quickTodo)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.raised))
                    .onSubmit(addQuickTodo)
                FocusChip(title: showSlotForm ? (isID ? "Batal" : "Cancel") : (isID ? "Setiap \(dayName)" : "Every \(dayName)"),
                          systemImage: "repeat", palette: palette) { showSlotForm.toggle() }
            }
        }
    }

    private func eventRow(_ e: CalendarEvent, dayName: String) -> some View {
        HStack(spacing: 8) {
            KindMark(style: prefs.style(for: e.kind), size: 7).frame(width: 14)
            Text(FocusFormat.range(e.start, e.end, language: lang))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.legibleAccent)
                .frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .strikethrough(e.isDone)
                    .foregroundStyle(e.isDone ? palette.text3 : palette.foreground)
                    .lineLimit(1)
                if !e.subtitle.isEmpty {
                    Text(e.subtitle).font(.system(size: 10)).foregroundStyle(palette.text3).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let todoID = e.todoID {
                FocusIconButton(systemImage: e.isDone ? "arrow.uturn.backward" : "checkmark",
                                help: isID ? "Tandai “\(e.title)” selesai" : "Mark “\(e.title)” as done", palette: palette, size: 20) {
                    viewModel.todoStore.toggle(id: todoID)
                }
            }
            if let slotID = e.slotID {
                FocusIconButton(systemImage: "trash", help: isID ? "Hapus dari setiap \(dayName)" : "Delete from every \(dayName)", palette: palette, size: 20) {
                    prefs.removeSlot(id: slotID)
                }
            }
            if let block = e.block {
                FocusIconButton(systemImage: "minus.circle", help: isID ? "Hapus dari rencana" : "Remove from plan", palette: palette, size: 20) {
                    prefs.removeFromPlan(block)
                }
            }
            if e.kind == .classSession || e.kind == .lmsDue || e.kind == .exam {
                FocusIconButton(systemImage: "arrow.up.right", help: isID ? "Buka" : "Open", palette: palette, size: 20) {
                    viewModel.selectPage(e.kind == .classSession ? .classes : .deadlines)
                }
            } else if e.kind == .deadline {
                FocusIconButton(systemImage: "arrow.up.right", help: isID ? "Buka" : "Open", palette: palette, size: 20) { viewModel.selectPage(.deadlist) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }

    private func timeStepper(_ label: String, minutes: Binding<Int>) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(palette.text3)
            Button { minutes.wrappedValue = max(0, minutes.wrappedValue - 15) } label: { Image(systemName: "chevron.left") }
            Text(String(format: lang.isID ? "%02d.%02d" : "%02d:%02d", minutes.wrappedValue / 60, minutes.wrappedValue % 60))
                .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
            Button { minutes.wrappedValue = min(24 * 60 - 15, minutes.wrappedValue + 15) } label: { Image(systemName: "chevron.right") }
        }
        .buttonStyle(.plain)
        .font(.system(size: 9))
        .foregroundStyle(palette.text2)
    }

    private func addSlot(weekday: Int) {
        if prefs.addSlot(title: slotTitle, weekday: weekday, startMinutes: slotStart, endMinutes: slotEnd) != nil {
            slotTitle = ""
            showSlotForm = false
        }
    }

    private func addQuickTodo() {
        let due = Calendar.current.date(bySettingHour: DueDateParser.defaultHour, minute: 0, second: 0, of: selected)
        if viewModel.todoStore.add(title: quickTodo, dueDate: due, dueHasTime: false) != nil { quickTodo = "" }
    }

    // MARK: Study plan

    @ViewBuilder
    private func studyPlan(sources: AgendaSources) -> some View {
        if viewModel.settings.studyPlan {
            let plan = planner.plan(sources: sources, now: now, skippedKeys: prefs.skippedBlockKeys)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(isID ? "Tenggat minggu ini" : "Due this week")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Spacer()
                    if !plan.proposals.isEmpty {
                        Button(isID ? "Terima semua" : "Accept all") { prefs.acceptAll(plan.proposals) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.legibleAccent)
                    }
                }
                if plan.dueThisWeek.isEmpty {
                    Text(isID ? "Tidak ada tenggat lagi minggu ini." : "Nothing else due this week.")
                        .font(.system(size: 11)).foregroundStyle(palette.text2)
                }
                ForEach(plan.dueThisWeek) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(d.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                            Spacer()
                            Text(DueDateFormatter.chip(d.dueDate, hasTime: true, now: now, language: lang))
                                .font(.system(size: 10)).foregroundStyle(palette.text2)
                        }
                        Text(isID ? "\(FocusFormat.duration(minutes: d.doneMinutes, language: lang)) dari \(FocusFormat.duration(minutes: d.needMinutes, language: lang)) dipelajari"
                                  : "\(FocusFormat.duration(minutes: d.doneMinutes, language: lang)) of \(FocusFormat.duration(minutes: d.needMinutes, language: lang)) studied")
                            .font(.system(size: 10)).foregroundStyle(palette.text3)
                        if d.shortMinutes > 0 {
                            Text(isID ? "Waktu luang kurang · kurang \(FocusFormat.duration(minutes: d.shortMinutes, language: lang))"
                                      : "Not enough free time · \(FocusFormat.duration(minutes: d.shortMinutes, language: lang)) short")
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.warnColor)
                        }
                        ProgressView(value: Double(min(d.doneMinutes, d.needMinutes)), total: Double(d.needMinutes))
                            .tint(Color(hex: prefs.style(for: .studyPlan).colorHex))
                            .scaleEffect(x: 1, y: 0.6)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.raised))
                }
                ForEach(plan.proposals) { block in
                    HStack(spacing: 6) {
                        KindMark(style: prefs.style(for: .studyPlan), size: 7)
                        Button {
                            prefs.accept(block)
                        } label: {
                            Text(isID ? "Terima \(block.title) pukul \(FocusFormat.day(block.start, language: lang, style: "EEE")) \(FocusFormat.time(block.start, language: lang))"
                                      : "Accept \(block.title) at \(FocusFormat.day(block.start, language: lang, style: "EEE")) \(FocusFormat.time(block.start, language: lang))")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.foreground)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 2)
                        Button(isID ? "Lewati kali ini" : "Skip this time") { prefs.skip(block) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text3)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.rim, style: StrokeStyle(lineWidth: 0.8, dash: [3])))
                }
            }
        } else {
            HStack {
                Text(isID ? "Lumi bisa mencarikan waktu belajar di sela kelasmu." : "Lumi can find study time around your classes.")
                    .font(.system(size: 10.5)).foregroundStyle(palette.text3)
                Spacer()
                Button(isID ? "Sarankan rencana belajar" : "Suggest study plans") { viewModel.settingsStore.setStudyPlan(true) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.legibleAccent)
            }
        }
    }
}
