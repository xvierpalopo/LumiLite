import AppKit
import LumiLiteCore
import SwiftUI

/// Unified, slim 1-tab Academic Hub combining `Jadwal` (Schedule) and `Tugas` (Deadlines)
/// with a single 1-door SSO login CTA per campus/faculty and an optional collapsible
/// advanced manual token fallback for Moodle.
public struct AcademicHubView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var initialSubTab: AcademicHubSubTab?
    @State private var scheduleScope: ScheduleViewScope = .today
    @State private var selectedWeekday: Int? = Calendar.current.component(.weekday, from: Date())
    @State private var showAdvancedTokenFallback: Bool = false
    @State private var manualTokenInput: String = ""
    @State private var manualTokenTarget: UILMSSource = .scele

    private static let orderedWeekdays: [(id: Int, en: String, idLabel: String)] = [
        (2, "Mon", "Sen"),
        (3, "Tue", "Sel"),
        (4, "Wed", "Rab"),
        (5, "Thu", "Kam"),
        (6, "Fri", "Jum"),
        (7, "Sat", "Sab")
    ]

    public init(
        viewModel: NotchViewModel,
        palette: ThemePalette,
        initialSubTab: AcademicHubSubTab? = nil
    ) {
        self.viewModel = viewModel
        self.palette = palette
        self._initialSubTab = State(initialValue: initialSubTab)
    }

    public var body: some View {
        let isID = viewModel.settings.language == .id
        let campus = viewModel.settings.campusProfile
        let hasAnyData = viewModel.isLMSConnected || viewModel.isScheduleSynced || !viewModel.activeClassSessions.isEmpty

        VStack(alignment: .leading, spacing: 8) {
            headerRow(campus: campus, isID: isID, hasAnyData: hasAnyData)

            if let err = viewModel.unifiedSSOSyncService.lastError, !err.isEmpty, hasAnyData {
                Text(err)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.dangerColor)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.dangerColor.opacity(0.12)))
            }

            if hasAnyData {
                switch viewModel.selectedAcademicSubTab {
                case .schedule:
                    scheduleContent(isID: isID)
                case .tasks:
                    tasksContent(isID: isID)
                }
            } else {
                unifiedConnectPanel(campus: campus, isID: isID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if let initialSubTab {
                viewModel.selectedAcademicSubTab = initialSubTab
                self.initialSubTab = nil
            }
        }
    }

    // MARK: - Header

    private func headerRow(campus: CampusProfile, isID: Bool, hasAnyData: Bool) -> some View {
        let badgeLabel: String = {
            if campus == .ui {
                return viewModel.settings.uiFacultyMode == .fasilkom
                    ? "UI · Fasilkom"
                    : (isID ? "UI · Lainnya" : "UI · Other")
            }
            return campus.shortName
        }()

        return HStack(spacing: 6) {
            Button {
                viewModel.openCampusSettings()
            } label: {
                HStack(spacing: 4) {
                    CampusLogoView(campusID: campus.logoID, size: 15)
                    Text(badgeLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(palette.text3)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(palette.raised)
                        .overlay(Capsule().stroke(palette.rim, lineWidth: 0.6))
                )
            }
            .buttonStyle(.plain)
            .help(isID ? "Buka pengaturan profil & ganti kampus" : "Open campus profile & switch settings")

            statusPill(isID: isID, hasAnyData: hasAnyData)

            Spacer(minLength: 4)

            if hasAnyData {
                Button {
                    triggerUnifiedSync()
                } label: {
                    if viewModel.unifiedSSOSyncService.isSyncing {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(palette.raised))
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.unifiedSSOSyncService.isSyncing)
                .help(isID ? "Sinkron ulang via SSO" : "Re-sync via SSO")

                HStack(spacing: 3) {
                    ForEach(AcademicHubSubTab.allCases) { tab in
                        let active = viewModel.selectedAcademicSubTab == tab
                        Button(tab.title(isID: isID)) {
                            viewModel.selectedAcademicSubTab = tab
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? palette.onAccent : palette.text2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(active ? palette.accent : palette.raised))
                    }
                }
            }
        }
    }

    private func statusPill(isID: Bool, hasAnyData: Bool) -> some View {
        let isSyncing = viewModel.unifiedSSOSyncService.isSyncing
        let dotColor: Color = isSyncing
            ? palette.warnColor
            : (hasAnyData ? palette.chargeColor : palette.text3)
        let text: String = isSyncing
            ? (isID ? "Menghubungkan..." : "Syncing...")
            : (hasAnyData ? (isID ? "Terhubung" : "Connected") : (isID ? "Belum terhubung" : "Not connected"))

        return HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.pressed))
    }

    // MARK: - 1-Door Unified SSO Connect Panel

    private func unifiedConnectPanel(campus: CampusProfile, isID: Bool) -> some View {
        let options = currentSyncOptions(for: campus)
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: options)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isID ? "Sinkronisasi Akademik 1-Pintu" : "1-Door Academic Sync")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.foreground)

                    Text(isID
                         ? "Sekali login resmi untuk menarik jadwal kuliah dan daftar tugas secara langsung."
                         : "Sign in once via your official campus SSO to sync your schedule and deadlines.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 5) {
                        ForEach(plan.stepIDs, id: \.self) { stepID in
                            Text(stepID.displayName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.foreground)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.pressed))
                        }
                    }

                    if campus == .ui && viewModel.settings.uiFacultyMode == .fasilkom {
                        Toggle(isOn: Binding(
                            get: { viewModel.settings.uiEmas3Enabled },
                            set: { viewModel.setUILMSSource(.emas3, enabled: $0) }
                        )) {
                            Text(isID ? "Sertakan EMAS 3 (MPK / lintas fakultas)" : "Include EMAS 3 (cross-faculty)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.text2)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    } else if campus == .itb, let itb = viewModel.itbLMSProvider {
                        Toggle(isOn: Binding(
                            get: { itb.isTeamsEnabled },
                            set: { itb.isTeamsEnabled = $0 }
                        )) {
                            Text(isID ? "Sertakan Microsoft Teams Assignments" : "Include Microsoft Teams Assignments")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.text2)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }

                    Button {
                        triggerUnifiedSync()
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.unifiedSSOSyncService.isSyncing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(isID ? plan.primaryButtonTitleID : plan.primaryButtonTitleEN)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(palette.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(palette.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.unifiedSSOSyncService.isSyncing)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(palette.raised)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(palette.rim, lineWidth: 0.7)
                        )
                )

                if let err = viewModel.unifiedSSOSyncService.lastError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.dangerColor)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.dangerColor.opacity(0.12)))
                }

                SecurityTrustBannerView(
                    campus: campus,
                    uiFacultyMode: campus == .ui ? viewModel.settings.uiFacultyMode : nil,
                    palette: palette,
                    language: viewModel.settings.language
                )

                if campus == .ui || campus == .ugm {
                    advancedManualTokenSection(campus: campus, isID: isID)
                }
            }
            .padding(.bottom, 12)
        }
    }

    // MARK: - Collapsible Advanced Manual Token Fallback (Moodle)

    private func advancedManualTokenSection(campus: CampusProfile, isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showAdvancedTokenFallback.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showAdvancedTokenFallback ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text(isID ? "Opsi manual / token (Lanjutan)" : "Manual / token option (Advanced)")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)

            if showAdvancedTokenFallback {
                VStack(alignment: .leading, spacing: 6) {
                    if campus == .ui && viewModel.settings.uiFacultyMode == .fasilkom {
                        Picker("", selection: $manualTokenTarget) {
                            Text("SCELE").tag(UILMSSource.scele)
                            Text("EMAS 3").tag(UILMSSource.emas3)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.mini)
                    }

                    SecureField(
                        isID ? "Tempel Moodle Security Key / Token..." : "Paste Moodle Security Key / Token...",
                        text: $manualTokenInput
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                    .onSubmit { submitManualToken(campus: campus) }

                    Button {
                        submitManualToken(campus: campus)
                    } label: {
                        Text(isID ? "Hubungkan Token" : "Connect Token")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(palette.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(manualTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
            }
        }
    }

    // MARK: - Schedule Sub-Tab

    private func scheduleContent(isID: Bool) -> some View {
        let sessions = viewModel.activeClassSessions
        let today = Calendar.current.component(.weekday, from: Date())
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

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                scopePill(
                    label: isID ? "Hari Ini" : "Today",
                    isSelected: scheduleScope == .today
                ) {
                    scheduleScope = .today
                    selectedWeekday = today
                }
                scopePill(
                    label: isID ? "Mingguan" : "Week",
                    isSelected: scheduleScope == .week && selectedWeekday == nil
                ) {
                    scheduleScope = .week
                    selectedWeekday = nil
                }

                Divider()
                    .frame(height: 12)
                    .overlay(palette.rim)
                    .padding(.horizontal, 2)

                ForEach(Self.orderedWeekdays, id: \.id) { day in
                    dayChip(
                        label: isID ? day.idLabel : day.en,
                        isSelected: selectedWeekday == day.id,
                        isToday: today == day.id
                    ) {
                        scheduleScope = .today
                        selectedWeekday = day.id
                    }
                }
                Spacer(minLength: 0)
            }

            scheduleSyncSummaryBar(state: displayState, isID: isID)

            if filtered.isEmpty {
                VStack(spacing: 5) {
                    Spacer(minLength: 6)
                    Image(systemName: viewModel.isScheduleSynced ? "checkmark.circle.fill" : "calendar.badge.clock")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(viewModel.isScheduleSynced ? palette.chargeColor : palette.text3)

                    Text(sessions.isEmpty
                         ? (viewModel.isScheduleSynced
                            ? (isID ? "Tersinkronisasi (0 kelas di semester aktif)" : "Synced (0 classes in active semester)")
                            : (isID ? "Jadwal belum tersinkron." : "Schedule not synced yet."))
                         : (isID ? "Tidak ada kelas di hari ini." : "No classes on this day."))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .multilineTextAlignment(.center)

                    if sessions.isEmpty && viewModel.isScheduleSynced {
                        Text(isID
                             ? "Jadwal mingguan sudah terhubung penuh. Tidak ada mata kuliah aktif yang tercatat."
                             : "Weekly schedule is fully synced. No active classes were found.")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text2)
                            .multilineTextAlignment(.center)
                    } else if !sessions.isEmpty && selectedWeekday != nil {
                        Button(isID ? "Lihat Mingguan" : "View Full Week") {
                            scheduleScope = .week
                            selectedWeekday = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.legibleAccent)
                    }

                    if sessions.isEmpty,
                       !viewModel.isScheduleSynced,
                       let schedErr = viewModel.scheduleSyncError,
                       viewModel.unifiedSSOSyncService.lastError == nil {
                        Text(schedErr)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.dangerColor)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 10)
                    }
                    Spacer(minLength: 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(filtered) { session in
                            HStack(alignment: .top, spacing: 8) {
                                Text(session.formattedTimeRange)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(palette.legibleAccent)
                                    .frame(width: 82, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.courseName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(palette.foreground)
                                        .lineLimit(1)
                                    if !session.location.isEmpty {
                                        Text(session.location)
                                            .font(.system(size: 10))
                                            .foregroundStyle(palette.text2)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func scheduleSyncSummaryBar(state: WeeklyScheduleDisplayState, isID: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.isSynced ? palette.chargeColor : palette.text3)
                .frame(width: 5.5, height: 5.5)

            VStack(alignment: .leading, spacing: 1) {
                Text(state.statusSummaryText(isID: isID))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    if let syncedAt = state.lastSyncedAt {
                        Text(formattedScheduleSyncTime(syncedAt, isID: isID))
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text2)
                    }
                    if state.sessions.isEmpty, let diagText = state.diagnosticsSummaryText(isID: isID) {
                        Text("· \(diagText)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text3)
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                triggerUnifiedSync()
            } label: {
                Text(isID ? "Sinkron" : "Sync Now")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.unifiedSSOSyncService.isSyncing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(palette.rim, lineWidth: 0.6)
                )
        )
    }

    private func scopePill(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? palette.onAccent : palette.text2)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3)
                .background(Capsule().fill(isSelected ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
    }

    private func formattedScheduleSyncTime(_ date: Date, isID: Bool) -> String {
        let fmt = DateFormatter()
        fmt.dateStyle = .short
        fmt.timeStyle = .short
        let stamp = fmt.string(from: date)
        return isID ? "Sync: \(stamp)" : "Synced: \(stamp)"
    }

    private func dayChip(label: String, isSelected: Bool, isToday: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? palette.onAccent : (isToday ? palette.legibleAccent : palette.text2))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(isSelected ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tasks Sub-Tab

    private func tasksContent(isID: Bool) -> some View {
        let deadlines = viewModel.activeLMSDeadlines

        return VStack(alignment: .leading, spacing: 6) {
            if deadlines.isEmpty {
                VStack(spacing: 4) {
                    Spacer(minLength: 8)
                    Text(isID ? "Tidak ada tenggat aktif saat ini." : "No active deadlines right now.")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(deadlines) { item in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(item.isSubmitted ? palette.chargeColor : palette.infoColor)
                                    .frame(width: 3, height: 26)

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(item.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(item.isSubmitted ? palette.text2 : palette.foreground)
                                        .lineLimit(1)
                                    Text(item.courseCode.isEmpty ? item.courseName : item.courseCode)
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 4)

                                if let url = item.sourceURL {
                                    Button {
                                        NSWorkspace.shared.open(url)
                                    } label: {
                                        Image(systemName: "arrow.up.right.square")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.text2)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    // MARK: - Actions

    private func currentSyncOptions(for campus: CampusProfile) -> UnifiedCampusSyncOptions {
        UnifiedCampusSyncOptions(
            campus: campus,
            uiFacultyMode: viewModel.settings.uiFacultyMode,
            includeUIEmas3: viewModel.settings.uiEmas3Enabled,
            includeITBTeams: viewModel.itbLMSProvider?.isTeamsEnabled ?? false
        )
    }

    private func triggerUnifiedSync() {
        viewModel.triggerUnifiedCampusSSOSync()
    }

    private func submitManualToken(campus: CampusProfile) {
        let token = manualTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        Task {
            if campus == .ui, let ui = viewModel.uiLMSProvider {
                let target: UILMSSource = viewModel.settings.uiFacultyMode == .nonFasilkom ? .emas3 : manualTokenTarget
                switch target {
                case .scele:
                    try? await ui.scele.connectWithToken(token)
                case .emas3:
                    try? await ui.emas3.connectWithToken(token)
                }
                ui.recomputeAggregatedDeadlines()
            } else if let moodle = viewModel.moodleLMSProvider {
                try? await moodle.connectWithToken(token)
            }
            manualTokenInput = ""
            viewModel.onCapsuleGeometryChanged?()
        }
    }
}
