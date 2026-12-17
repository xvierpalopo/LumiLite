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
    @State private var showAdvancedTokenFallback: Bool = false
    @State private var showConnectionManager: Bool = false
    @State private var manualTokenInput: String = ""
    @State private var manualTokenTarget: UILMSSource = .scele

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
        let hasConnectedView = hasAnyData || viewModel.campusHub.lastExtrasSyncedAt != nil || viewModel.campusHub.sibangku != nil

        VStack(alignment: .leading, spacing: 8) {
            headerRow(campus: campus, isID: isID, hasAnyData: hasAnyData, hasConnectedView: hasConnectedView)

            if viewModel.unifiedSSOSyncService.isSyncing {
                activeSSOSyncBar(isID: isID)
            }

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

            if hasConnectedView {
                subPageBar(isID: isID)
                switch currentPage {
                case .classes:
                    CampusClassesPage(viewModel: viewModel, palette: palette)
                case .due:
                    CampusDuePage(viewModel: viewModel, palette: palette)
                case .exams:
                    CampusExamsPage(viewModel: viewModel, palette: palette)
                case .inbox:
                    CampusInboxPage(viewModel: viewModel, palette: palette)
                case .grades:
                    CampusGradesPage(viewModel: viewModel, palette: palette)
                case .forum:
                    CampusForumPage(viewModel: viewModel, palette: palette)
                }
            } else {
                unifiedConnectPanel(campus: campus, isID: isID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            viewModel.campusHub.setUIFacultyMode(viewModel.settings.uiFacultyMode)
            if let initialSubTab {
                viewModel.selectedAcademicSubTab = initialSubTab
                viewModel.campusHub.selectedPage = CampusSubPage(academicSubTab: initialSubTab)
                self.initialSubTab = nil
            }
            Task { await viewModel.refreshCampusExtrasIfNeeded() }
        }
        .onChange(of: viewModel.settings.uiFacultyMode) { _, mode in
            viewModel.campusHub.setUIFacultyMode(mode)
        }
        .onChange(of: viewModel.selectedAcademicSubTab) { _, tab in
            // Dock/page shortcuts (Classes, Deadlines) still drive the legacy sub-tab value,
            // including when the user is currently on Exams, Inbox, Grades, or Forum.
            let target = CampusSubPage(academicSubTab: tab)
            if target != viewModel.campusHub.selectedPage {
                viewModel.campusHub.selectedPage = target
            }
        }
    }

    private var visiblePages: [CampusSubPage] {
        CampusSubPage.visiblePages(campus: viewModel.settings.campusProfile, uiFacultyMode: viewModel.settings.uiFacultyMode, hiddenPages: viewModel.settings.hiddenPages)
    }

    /// Falls back to Due when the stored page isn't offered for this campus (e.g. Exams after leaving Fasilkom).
    private var currentPage: CampusSubPage {
        let page = viewModel.campusHub.selectedPage
        return visiblePages.contains(page) ? page : (visiblePages.contains(.due) ? .due : visiblePages.first ?? .due)
    }

    // MARK: - Sub-page bar (Classes · Due · Exams · Inbox · Grades · Forum)

    private func subPageBar(isID: Bool) -> some View {
        let now = viewModel.currentMinuteDate
        let hub = viewModel.campusHub
        let period = hub.examPeriod(now: now)?.kind
        let unread = hub.inboxUnreadCount(now: now)
        let dueCount = CampusDueSections.build(viewModel.activeLMSDeadlines, now: now).urgentBadgeCount(now: now)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                ForEach(visiblePages) { page in
                    let active = currentPage == page
                    Button {
                        hub.selectedPage = page
                        if let legacy = page.academicSubTab { viewModel.selectedAcademicSubTab = legacy }
                        if page == .inbox || page == .grades || page == .forum {
                            Task { await viewModel.refreshCampusExtrasIfNeeded() }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(page.title(isID: isID, examPeriod: page == .exams ? period : nil))
                                .font(.system(size: 10, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            let badge = page == .inbox ? unread : (page == .due ? dueCount : 0)
                            if page == .exams, hub.isExamsFresh, !active {
                                // Lumi `fresh`: new or changed exam seats since Exams was last opened.
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 5, height: 5)
                                    .accessibilityLabel(isID ? "Jadwal ujian baru" : "New exam schedule")
                            }
                            if badge > 0 {
                                Text(badge > 99 ? "99+" : "\(badge)")
                                    .font(.system(size: 8.5, weight: .heavy))
                                    .foregroundStyle(active ? palette.accent : palette.onAccent)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(active ? palette.onAccent : (page == .due ? palette.dangerColor : palette.accent)))
                            }
                        }
                        .foregroundStyle(active ? palette.onAccent : palette.text2)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(active ? palette.accent : palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Header

    private func headerRow(campus: CampusProfile, isID: Bool, hasAnyData: Bool, hasConnectedView: Bool) -> some View {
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

            if hasConnectedView {
                Button {
                    showConnectionManager.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.raised))
                }
                .buttonStyle(.plain)
                .help(isID ? "Kelola koneksi, token, & putuskan akun" : "Manage connection, token, & disconnect")
                .popover(isPresented: $showConnectionManager, arrowEdge: .bottom) {
                    connectionManagerPopover(campus: campus, isID: isID)
                }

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
            }
        }
    }

    private func activeSSOSyncBar(isID: Bool) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
            Text(isID ? "Jendela SSO aktif" : "SSO window active")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                viewModel.unifiedSSOSyncService.bringToFront()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 9, weight: .semibold))
                    Text(isID ? "Fokus Jendela SSO" : "Show SSO Window")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.unifiedSSOSyncService.cancel()
            } label: {
                Text(isID ? "Batal" : "Cancel")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.dangerColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.dangerColor.opacity(0.14)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(palette.accent.opacity(0.35), lineWidth: 0.7)
                )
        )
    }

    private func connectionManagerPopover(campus: CampusProfile, isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isID ? "Kelola Koneksi Kampus" : "Manage Campus Connection")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(palette.foreground)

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

            if campus == .ui || campus == .ugm {
                Divider()
                advancedManualTokenSection(campus: campus, isID: isID)
            }

            Divider()

            Button {
                showConnectionManager = false
                disconnectCurrentCampus()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text(isID ? "Putuskan Akun & Hapus Cache" : "Disconnect & Clear Cache")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(palette.dangerColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.dangerColor.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(width: 265)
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

    // MARK: - Actions

    private func currentSyncOptions(for campus: CampusProfile) -> UnifiedCampusSyncOptions {
        UnifiedCampusSyncOptions(
            campus: campus,
            uiFacultyMode: viewModel.settings.uiFacultyMode,
            includeUIEmas3: viewModel.settings.uiEmas3Enabled,
            includeITBTeams: viewModel.itbLMSProvider?.isTeamsEnabled ?? false,
            includeSIBANGKU: CampusExamsGate.isSibangkuAvailable(campus: campus, uiFacultyMode: viewModel.settings.uiFacultyMode)
        )
    }

    private func triggerUnifiedSync() {
        viewModel.triggerUnifiedCampusSSOSync()
    }

    private func disconnectCurrentCampus() {
        viewModel.unifiedSSOSyncService.cancel()
        Task {
            await viewModel.scheduleProvider.disconnect()
            await viewModel.uiLMSProvider?.disconnect()
            await viewModel.moodleLMSProvider?.disconnect()
            await viewModel.itbLMSProvider?.disconnect()
            viewModel.campusHub.clearSyncedData()
            viewModel.refreshCampusDerivedState()
            viewModel.onCapsuleGeometryChanged?()
        }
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
