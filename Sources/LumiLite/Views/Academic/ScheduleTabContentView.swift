import LumiLiteCore
import SwiftUI

/// Standalone daily/weekly class schedule view ready to receive any `ScheduleProvider`
/// (`SlcmUIProvider`, `SimasterUGMProvider`, `SixITBScheduleProvider`, or `PlaceholderScheduleProvider`).
public struct ScheduleTabContentView: View {
    private let provider: any ScheduleProvider
    private let campusIDOverride: String?
    private let uiFacultyMode: UIFacultyMode?
    private let palette: ThemePalette
    private let language: AppLanguage
    private let onOpenCampusSettings: (() -> Void)?

    @State private var scheduleScope: ScheduleViewScope = .today
    @State private var selectedWeekday: Int? = Calendar.current.component(.weekday, from: Date())
    @State private var localSessions: [ClassSession] = []
    @State private var localSyncing: Bool = false
    @State private var localLastSyncedAt: Date? = nil
    @State private var localError: String? = nil
    @State private var showSecurityInfo: Bool = false

    private static let orderedWeekdays: [(id: Int, en: String, idLabel: String)] = [
        (2, "Mon", "Sen"),
        (3, "Tue", "Sel"),
        (4, "Wed", "Rab"),
        (5, "Thu", "Kam"),
        (6, "Fri", "Jum"),
        (7, "Sat", "Sab")
    ]

    public init(
        provider: any ScheduleProvider,
        campusID: String? = nil,
        uiFacultyMode: UIFacultyMode? = nil,
        palette: ThemePalette,
        language: AppLanguage = .id,
        onOpenCampusSettings: (() -> Void)? = nil
    ) {
        self.provider = provider
        self.campusIDOverride = campusID
        self.uiFacultyMode = uiFacultyMode
        self.palette = palette
        self.language = language
        self.onOpenCampusSettings = onOpenCampusSettings
    }

    private var identifiableProvider: (any CampusIdentifiable)? {
        provider as? any CampusIdentifiable
    }

    private var resolvedCampusID: String {
        campusIDOverride ?? identifiableProvider?.campusID ?? provider.campus.rawValue
    }

    private var sessions: [ClassSession] {
        identifiableProvider?.cachedSessions ?? localSessions
    }

    private var isSyncing: Bool {
        identifiableProvider?.isSyncing ?? localSyncing
    }

    private var lastSyncedAt: Date? {
        identifiableProvider?.lastSyncedAt ?? localLastSyncedAt
    }

    private var activeError: String? {
        identifiableProvider?.lastError ?? localError
    }

    private var isConnected: Bool {
        if case .connected = provider.connectionState { return true }
        return !sessions.isEmpty
    }

    private var simasterProvider: SimasterUGMProvider? {
        provider as? SimasterUGMProvider
    }

    private var filteredSessions: [ClassSession] {
        if scheduleScope == .week && selectedWeekday == nil {
            return sessions
        }
        guard let selectedWeekday else { return sessions }
        return sessions.filter { $0.weekday == selectedWeekday }
    }

    public var body: some View {
        let isID = language == .id

        VStack(alignment: .leading, spacing: 8) {
            headerRow(isID: isID)
            weekdayFilterRow(isID: isID)

            if let error = activeError, !error.isEmpty {
                errorBanner(error)
            }

            if sessions.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        syncSummaryCard(isID: isID)
                        emptyState(isID: isID)
                        SecurityTrustBannerView(
                            campus: provider.campus,
                            uiFacultyMode: uiFacultyMode,
                            palette: palette,
                            language: language
                        )
                    }
                    .padding(.bottom, 6)
                }
            } else if filteredSessions.isEmpty {
                noClassesForDayState(isID: isID)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(filteredSessions) { session in
                            sessionRow(session, showDayTag: selectedWeekday == nil, isID: isID)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }

            if !sessions.isEmpty && showSecurityInfo {
                SecurityTrustBannerView(
                    campus: provider.campus,
                    uiFacultyMode: uiFacultyMode,
                    palette: palette,
                    language: language
                )
            }

            footerRow(isID: isID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Header

    private func headerRow(isID: Bool) -> some View {
        let titleText: String = {
            if provider.campus == .ui && uiFacultyMode == .nonFasilkom {
                return isID ? "Jadwal UI" : "UI Schedule"
            }
            return provider.providerName
        }()

        let badgeLabel: String = {
            if provider.campus == .ui {
                return uiFacultyMode == .nonFasilkom
                    ? (isID ? "UI · Lainnya" : "UI · Other")
                    : "UI · Fasilkom"
            }
            return provider.campus.shortName
        }()

        return HStack(spacing: 6) {
            if let onOpenCampusSettings {
                Button(action: onOpenCampusSettings) {
                    HStack(spacing: 4) {
                        CampusLogoView(campusID: resolvedCampusID, size: 15)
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
            } else {
                CampusLogoView(campusID: resolvedCampusID, size: 22)
            }

            Text(titleText)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)

            statusBadge(isID: isID)

            Spacer(minLength: 4)

            Button {
                triggerSync()
            } label: {
                HStack(spacing: 4) {
                    if isSyncing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    Text(isID ? "Sync WebView" : "Sync WebView")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(isSyncing)

            if isConnected {
                Button {
                    Task {
                        await provider.disconnect()
                        localSessions = []
                        localLastSyncedAt = nil
                        localError = nil
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.dangerColor)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.dangerColor.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help(isID ? "Hapus sesi & cache jadwal" : "Clear session & schedule cache")
            }
        }
    }

    private func statusBadge(isID: Bool) -> some View {
        let (dotColor, text): (Color, String) = {
            switch provider.connectionState {
            case .connected(let label):
                return (palette.chargeColor, label)
            case .connecting:
                return (palette.warnColor, isID ? "Sinkronisasi..." : "Syncing...")
            case .error:
                return (palette.dangerColor, isID ? "Perlu sync ulang" : "Reconnect")
            case .disconnected:
                return (palette.text3, isID ? "Belum tersinkron" : "Not synced")
            }
        }()

        return HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.raised))
    }

    // MARK: - Day Filter

    private func weekdayFilterRow(isID: Bool) -> some View {
        let today = Calendar.current.component(.weekday, from: Date())
        return HStack(spacing: 4) {
            scopeChip(
                label: isID ? "Hari Ini" : "Today",
                isSelected: scheduleScope == .today
            ) {
                scheduleScope = .today
                selectedWeekday = today
            }

            scopeChip(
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
    }

    private func scopeChip(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? palette.onAccent : palette.text2)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(isSelected ? palette.accent : palette.raised)
                )
        }
        .buttonStyle(.plain)
    }

    private func syncSummaryCard(isID: Bool) -> some View {
        let state = WeeklyScheduleDisplayState(
            scope: scheduleScope,
            selectedWeekday: selectedWeekday,
            sessions: sessions,
            isSynced: isConnected,
            lastSyncedAt: lastSyncedAt,
            campusName: provider.campus.shortName,
            providerName: provider.providerName,
            semesterLabel: simasterProvider?.activeSemesterLabel,
            diagnostics: simasterProvider?.lastParseDiagnostics
        )

        return HStack(spacing: 8) {
            Circle()
                .fill(isConnected ? palette.chargeColor : palette.text3)
                .frame(width: 6, height: 6)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(state.statusSummaryText(isID: isID))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    if let synced = lastSyncedAt {
                        Text(formattedSyncTimestamp(synced, isID: isID))
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text2)
                    } else {
                        Text(isID ? "Belum pernah sinkron" : "Not synced yet")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text3)
                    }
                    if let diagText = state.diagnosticsSummaryText(isID: isID) {
                        Text("· \(diagText)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text3)
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                triggerSync()
            } label: {
                Text(isID ? "Sync Now" : "Sync Now")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(isSyncing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.rim, lineWidth: 0.6)
                )
        )
    }

    private func dayChip(label: String, isSelected: Bool, isToday: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? palette.onAccent : (isToday ? palette.legibleAccent : palette.text2))
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(isSelected ? palette.accent : palette.raised)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Session Cards

    private func sessionRow(_ session: ClassSession, showDayTag: Bool, isID: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.formattedTimeRange)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.legibleAccent)
                if showDayTag {
                    Text(dayName(for: session.weekday, isID: isID))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(palette.text3)
                }
            }
            .frame(width: 84, alignment: .leading)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    if !session.courseCode.isEmpty {
                        Text(session.courseCode)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.pressed))
                    }
                    Text(session.courseName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    if !session.location.isEmpty {
                        Label(session.location, systemImage: "mappin.and.ellipse")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }
                    if !session.lecturer.isEmpty {
                        Label(session.lecturer, systemImage: "person")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.rim, lineWidth: 0.6)
                )
        )
    }

    // MARK: - Empty / Error / Footer States

    private func emptyState(isID: Bool) -> some View {
        VStack(alignment: .center, spacing: 7) {
            Image(systemName: isConnected ? "checkmark.circle" : "calendar.badge.clock")
                .font(.system(size: 22))
                .foregroundStyle(isConnected ? palette.chargeColor : palette.text3)
            Text(isConnected
                 ? (isID ? "Tersinkronisasi (0 kelas di semester aktif)" : "Synced (0 classes in active semester)")
                 : (isID ? "Jadwal \(provider.providerName) belum tersimpan" : "\(provider.providerName) schedule not synced yet"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.foreground)
            Text(isConnected
                 ? (isID ? "Tidak ada jadwal kuliah aktif yang ditemukan pada semester ini." : "No active class sessions were found for this semester.")
                 : (isID
                    ? "Klik Sync WebView untuk masuk sekali saja. WebView langsung dihancurkan setelah jadwal tersimpan offline."
                    : "Click Sync WebView for a one-time login. The WebView is destroyed immediately after caching offline."))
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func noClassesForDayState(isID: Bool) -> some View {
        VStack(spacing: 4) {
            Text(isID ? "Tidak ada kelas di hari ini" : "No classes on this day")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.foreground)
            Text(isID ? "Pilih 'Semua' untuk melihat seluruh jadwal mingguan." : "Choose 'All' to view your full weekly timetable.")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.dangerColor)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(palette.foreground)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.dangerColor.opacity(0.14))
        )
    }

    private func footerRow(isID: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "internaldrive")
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text3)
            if let synced = lastSyncedAt {
                Text(formattedSyncTimestamp(synced, isID: isID))
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            } else {
                Text(isID ? "Cache offline siap setelah sync pertama" : "Offline cache ready after first sync")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            }
            Spacer(minLength: 0)
            if !sessions.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showSecurityInfo.toggle()
                    }
                } label: {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(showSecurityInfo ? palette.chargeColor : palette.text3)
                }
                .buttonStyle(.plain)
                .help(isID ? "Info keamanan & domain resmi" : "Security & official domains")
            }
            Text("\(sessions.count) \(isID ? "kelas" : "classes")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text3)
        }
    }

    // MARK: - Actions & Formatters

    private func triggerSync() {
        Task {
            localSyncing = true
            localError = nil
            defer { localSyncing = false }
            do {
                let fetched = try await provider.fetchWeeklySchedule()
                localSessions = fetched
                localLastSyncedAt = Date()
            } catch {
                localError = error.localizedDescription
            }
        }
    }

    private func dayName(for weekday: Int, isID: Bool) -> String {
        switch weekday {
        case 1: return isID ? "Minggu" : "Sun"
        case 2: return isID ? "Senin" : "Mon"
        case 3: return isID ? "Selasa" : "Tue"
        case 4: return isID ? "Rabu" : "Wed"
        case 5: return isID ? "Kamis" : "Thu"
        case 6: return isID ? "Jumat" : "Fri"
        case 7: return isID ? "Sabtu" : "Sat"
        default: return ""
        }
    }

    private func formattedSyncTimestamp(_ date: Date, isID: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        let stamp = formatter.string(from: date)
        return isID ? "Cache: \(stamp)" : "Cached: \(stamp)"
    }
}
