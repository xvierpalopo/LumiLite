import AppKit
import LumiLiteCore
import SwiftUI

public struct LMSTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var syncService: UnifiedCampusSSOSyncService
    @State private var showAccounts: Bool = false
    @State private var showAdvancedTokenFallback: Bool = false
    @State private var securityKey: String = ""
    @State private var manualTokenTarget: UILMSSource = .scele

    public init(
        viewModel: NotchViewModel,
        palette: ThemePalette,
        syncService: UnifiedCampusSSOSyncService? = nil
    ) {
        self.viewModel = viewModel
        self.palette = palette
        self._syncService = State(initialValue: syncService ?? UnifiedCampusSSOSyncService())
    }

    public var body: some View {
        let isID = viewModel.settings.language == .id
        let campus = viewModel.settings.campusProfile
        let isConnected = viewModel.isLMSConnected
        let showingConnect = showAccounts || !isConnected

        VStack(alignment: .leading, spacing: 8) {
            headerRow(campus: campus, isConnected: isConnected, showingConnect: showingConnect, isID: isID)

            if showingConnect {
                unifiedConnectBody(campus: campus, isConnected: isConnected, isID: isID)
            } else {
                deadlinesBody(campus: campus, isID: isID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Header

    private func headerRow(campus: CampusProfile, isConnected: Bool, showingConnect: Bool, isID: Bool) -> some View {
        let badgeLabel: String = {
            if campus == .ui {
                return viewModel.settings.uiFacultyMode == .fasilkom
                    ? "UI · Fasilkom"
                    : (isID ? "UI · Lainnya" : "UI · Other")
            }
            return campus.shortName
        }()

        let titleText: String = {
            if campus == .ui {
                return viewModel.uiLMSProvider?.providerName ?? campus.lmsName(uiFacultyMode: viewModel.settings.uiFacultyMode)
            }
            return campus.lmsName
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

            Text(titleText)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isConnected && !showingConnect {
                Button {
                    triggerUnifiedSync()
                } label: {
                    if syncService.isSyncing {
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
                .disabled(syncService.isSyncing)
                .help(isID ? "Sinkronkan sekarang" : "Refresh deadlines")
            }

            if isConnected {
                HStack(spacing: 3) {
                    Button(isID ? "Tugas" : "Tasks") {
                        showAccounts = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: !showingConnect ? .semibold : .medium))
                    .foregroundStyle(!showingConnect ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(!showingConnect ? palette.accent : palette.raised))

                    Button(isID ? "Koneksi" : "Connect") {
                        showAccounts = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: showingConnect ? .semibold : .medium))
                    .foregroundStyle(showingConnect ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(showingConnect ? palette.accent : palette.raised))
                }
            }
        }
    }

    // MARK: - 1-Door SSO Connect Body

    private func unifiedConnectBody(campus: CampusProfile, isConnected: Bool, isID: Bool) -> some View {
        let options = currentSyncOptions(for: campus)
        let plan = UnifiedCampusSSOSyncService.buildPlan(options: options)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(isID ? "Login 1-Pintu (\(plan.serviceSummary))" : "1-Door Sign-In (\(plan.serviceSummary))")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.foreground)

                    Text(isID
                         ? "Masuk sekali lewat browser resmi kampus. WebView langsung dihancurkan setelah jadwal & tugas tersimpan offline."
                         : "Sign in once via your official campus portal. The ephemeral WebView is destroyed immediately after syncing.")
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
                            Text(isID ? "Sertakan EMAS 3 (MK MPK / lintas fakultas)" : "Include EMAS 3 (cross-faculty courses)")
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

                    HStack(spacing: 6) {
                        Button {
                            triggerUnifiedSync()
                        } label: {
                            HStack(spacing: 5) {
                                if syncService.isSyncing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "person.badge.key.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(isID ? plan.primaryButtonTitleID : plan.primaryButtonTitleEN)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(syncService.isSyncing)

                        if isConnected {
                            Button(isID ? "Putuskan" : "Disconnect") {
                                Task {
                                    await viewModel.lmsProvider.disconnect()
                                    await viewModel.scheduleProvider.disconnect()
                                    securityKey = ""
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ThemePalette.danger)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
                        }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(palette.raised)
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(palette.rim, lineWidth: 0.7))
                )

                if let err = syncService.lastError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ThemePalette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.danger.opacity(0.12)))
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
                        text: $securityKey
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
                    .disabled(securityKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
            }
        }
    }

    // MARK: - Connected Deadlines Body

    private func deadlinesBody(campus: CampusProfile, isID: Bool) -> some View {
        let deadlines = viewModel.activeLMSDeadlines

        return VStack(alignment: .leading, spacing: 6) {
            if deadlines.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 8)
                    LumiPixelMascotView(
                        look: viewModel.settings.lumiLook,
                        height: 36,
                        body: true,
                        mood: .allClear,
                        isCalm: viewModel.settings.lumiCalm
                    )
                    Text(isID ? "Tidak ada tenggat aktif saat ini." : "No active deadlines right now.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(isID ? "Semua tugas terpantau bersih." : "You are all caught up.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(deadlines) { item in
                            deadlineRow(item, isID: isID)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }

            HStack(spacing: 8) {
                Text(isID ? "Cache offline" : "Offline cache")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                Spacer()
                Text("\(deadlines.filter { !$0.isSubmitted }.count) \(isID ? "aktif" : "open")")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.text2)
            }
        }
    }

    private func deadlineRow(_ item: AcademicDeadline, isID: Bool) -> some View {
        let now = viewModel.currentMinuteDate
        let tier = item.urgencyTier(now: now)
        let accent: Color = {
            if item.isSubmitted { return ThemePalette.charge }
            switch tier {
            case .overdue, .due1h, .due3h: return ThemePalette.danger
            case .due6h, .due12h, .due24h: return ThemePalette.warn
            default: return ThemePalette.info
            }
        }()

        let statusText: String = {
            switch item.submissionStatus {
            case .draft: return isID ? "Draf" : "Draft"
            case .notSubmitted: return isID ? "Belum" : "Open"
            case .submitted: return isID ? "Terkumpul" : "Submitted"
            case .graded: return isID ? "Dinilai" : "Graded"
            }
        }()

        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(item.isSubmitted ? palette.text2 : palette.foreground)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if item.campus == .ui {
                        Text(item.resolvedSourceName)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.text2)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(palette.pressed))
                    }
                    let courseLabel = item.courseCode.isEmpty ? item.courseName : item.courseCode
                    if !courseLabel.isEmpty {
                        Text(courseLabel)
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(relativeDueText(dueDate: item.dueDate, now: now, isID: isID))
                        .foregroundStyle(item.isSubmitted ? palette.text3 : accent)
                        .fontWeight(.medium)
                }
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
            }

            Spacer(minLength: 4)

            Text(statusText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(item.submissionStatus == .draft ? ThemePalette.warn : (item.isSubmitted ? ThemePalette.charge : palette.text2))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(
                        item.submissionStatus == .draft
                            ? ThemePalette.warn.opacity(0.16)
                            : (item.isSubmitted ? ThemePalette.charge.opacity(0.15) : palette.pressed)
                    )
                )

            if let url = item.sourceURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(isID ? "Buka tugas di browser" : "Open assignment in browser")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.raised)
        )
    }

    // MARK: - Actions & Formatters

    private func currentSyncOptions(for campus: CampusProfile) -> UnifiedCampusSyncOptions {
        UnifiedCampusSyncOptions(
            campus: campus,
            uiFacultyMode: viewModel.settings.uiFacultyMode,
            includeUIEmas3: viewModel.settings.uiEmas3Enabled,
            includeITBTeams: viewModel.itbLMSProvider?.isTeamsEnabled ?? false
        )
    }

    private func triggerUnifiedSync() {
        let campus = viewModel.settings.campusProfile
        let options = currentSyncOptions(for: campus)
        Task {
            _ = try? await syncService.sync(
                options: options,
                scheduleProvider: viewModel.scheduleProvider,
                uiLMSProvider: viewModel.uiLMSProvider,
                moodleLMSProvider: viewModel.moodleLMSProvider,
                itbLMSProvider: viewModel.itbLMSProvider
            )
            showAccounts = false
        }
    }

    private func submitManualToken(campus: CampusProfile) {
        let key = securityKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Task {
            if campus == .ui, let ui = viewModel.uiLMSProvider {
                let target: UILMSSource = viewModel.settings.uiFacultyMode == .nonFasilkom ? .emas3 : manualTokenTarget
                switch target {
                case .scele:
                    try? await ui.scele.connectWithToken(key)
                case .emas3:
                    try? await ui.emas3.connectWithToken(key)
                }
                ui.recomputeAggregatedDeadlines()
            } else if let moodle = viewModel.moodleLMSProvider {
                try? await moodle.connectWithToken(key)
            }
            securityKey = ""
        }
    }

    private func relativeDueText(dueDate: Date, now: Date, isID: Bool) -> String {
        let delta = dueDate.timeIntervalSince(now)
        if delta <= 0 {
            let mins = max(1, Int((-delta) / 60))
            if mins < 60 { return isID ? "Lewat \(mins)m" : "Overdue \(mins)m" }
            let hrs = mins / 60
            return isID ? "Lewat \(hrs)j" : "Overdue \(hrs)h"
        }
        let mins = Int(delta / 60)
        if mins < 60 { return isID ? "\(mins)m lagi" : "\(mins)m left" }
        let hrs = mins / 60
        if hrs < 24 {
            let remMin = mins % 60
            return remMin > 0
                ? (isID ? "\(hrs)j \(remMin)m lagi" : "\(hrs)h \(remMin)m left")
                : (isID ? "\(hrs)j lagi" : "\(hrs)h left")
        }
        let days = hrs / 24
        return isID ? "\(days) hari lagi" : "in \(days)d"
    }
}
