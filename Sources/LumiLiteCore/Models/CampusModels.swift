import Foundation

// MARK: - Campus Profile (UI vs UGM vs ITB)

public enum CampusProfile: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case ui
    case ugm
    case itb

    public var id: String { rawValue }
    public var logoID: String { rawValue }

    public var shortName: String {
        switch self {
        case .ui: return "UI"
        case .ugm: return "UGM"
        case .itb: return "ITB"
        }
    }

    public var displayName: String {
        switch self {
        case .ui: return "Universitas Indonesia"
        case .ugm: return "Universitas Gadjah Mada"
        case .itb: return "Institut Teknologi Bandung"
        }
    }

    public var lmsName: String {
        switch self {
        case .ui: return "SCELE"
        case .ugm: return "eLOK"
        case .itb: return "Edunex + MS Teams"
        }
    }

    public var scheduleName: String {
        switch self {
        case .ui: return "SLCM"
        case .ugm: return "SIMASTER"
        case .itb: return "SIX"
        }
    }

    public var lmsAuthMethod: String {
        switch self {
        case .ui: return "SSO UI"
        case .ugm: return "SSO UGM / Token eLOK"
        case .itb: return "INA (MS365) / WebView"
        }
    }

    public var scheduleAuthMethod: String {
        switch self {
        case .ui: return "SSO UI"
        case .ugm: return "SSO UGM"
        case .itb: return "SIX ITB (MS365 / INA)"
        }
    }

    public var lmsTransportLabel: String {
        switch self {
        case .ui: return "Moodle Web Services REST API"
        case .ugm: return "Moodle REST / Token eLOK"
        case .itb: return "Edunex REST + MS Teams WebView"
        }
    }

    public var scheduleTransportLabel: String {
        switch self {
        case .ui: return "Ephemeral WKWebView Sync (SLCM)"
        case .ugm: return "Ephemeral WKWebView Sync (SIMASTER)"
        case .itb: return "Read-Only SIX Timetable Sync"
        }
    }

    public var accentHintHex: String {
        switch self {
        case .ui: return "#facc15"
        case .ugm: return "#60a5fa"
        case .itb: return "#38bdf8"
        }
    }

    public func loginMethodDescription(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .ui:
            return isID
                ? "Masuk lewat SSO UI untuk sinkronisasi SCELE & jadwal SLCM."
                : "Sign in with SSO UI to sync SCELE deadlines and SLCM schedule."
        case .ugm:
            return isID
                ? "Masuk lewat SSO UGM atau Token eLOK untuk eLOK & SIMASTER."
                : "Sign in with SSO UGM or an eLOK token to sync eLOK and SIMASTER."
        case .itb:
            return isID
                ? "Masuk lewat akun INA / MS365 untuk Edunex, MS Teams, & jadwal SIX."
                : "Sign in with INA / MS365 to sync Edunex, MS Teams, and SIX schedule."
        }
    }

    public func lmsSyncDescription(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .ui:
            return isID
                ? "Menyinkronkan mata kuliah aktif, tenggat tugas, jadwal kuis, dan status pengumpulan lewat Moodle Web Services REST API setelah SSO UI terhubung."
                : "Syncs active courses, assignment deadlines, quiz schedules, and submission status via Moodle Web Services REST API once SSO UI is connected."
        case .ugm:
            return isID
                ? "Menyinkronkan mata kuliah aktif, tenggat tugas, kuis, dan status pengumpulan eLOK lewat SSO UGM atau Token eLOK."
                : "Syncs active courses, assignment deadlines, quizzes, and submission status from eLOK once SSO UGM or an eLOK token is connected."
        case .itb:
            return isID
                ? "Menyinkronkan tugas & ujian Edunex serta tugas Microsoft Teams secara mandiri lewat sesi INA aman."
                : "Syncs Edunex tasks & exams plus Microsoft Teams assignments independently via secure INA sign-in."
        }
    }

    public func scheduleSyncDescription(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .ui:
            return isID
                ? "Menyinkronkan jadwal kuliah mingguan SLCM menggunakan ephemeral WKWebView via SSO UI dan memicu pengingat payung sebelum kelas saat hujan."
                : "Syncs your weekly SLCM class schedule using an ephemeral WKWebView via SSO UI and triggers umbrella alerts before rainy classes."
        case .ugm:
            return isID
                ? "Menyinkronkan jadwal kuliah mingguan SIMASTER menggunakan ephemeral WKWebView via SSO UGM dan memicu pengingat payung sebelum kelas saat hujan."
                : "Syncs your weekly SIMASTER class schedule using an ephemeral WKWebView via SSO UGM and triggers umbrella alerts before rainy classes."
        case .itb:
            return isID
                ? "Menyinkronkan jadwal kuliah mingguan SIX ITB secara read-only dan memicu pengingat payung sebelum kelas saat hujan."
                : "Syncs your weekly SIX ITB class schedule read-only and triggers umbrella alerts before rainy classes."
        }
    }

    public var isBeta: Bool {
        self == .ugm || self == .itb
    }

    public func lmsName(uiFacultyMode: UIFacultyMode, includeSecondary: Bool = false) -> String {
        switch self {
        case .ui:
            switch uiFacultyMode {
            case .fasilkom:
                return includeSecondary ? "SCELE + EMAS 3" : "SCELE"
            case .nonFasilkom:
                return includeSecondary ? "EMAS 3 + SCELE" : "EMAS 3"
            }
        case .ugm:
            return "eLOK"
        case .itb:
            return "Edunex + MS Teams"
        }
    }

    public func scheduleName(uiFacultyMode: UIFacultyMode) -> String {
        switch self {
        case .ui:
            return uiFacultyMode.schedulePortalName
        case .ugm:
            return "SIMASTER"
        case .itb:
            return "SIX"
        }
    }

    public func activeIntegrations(
        uiFacultyMode: UIFacultyMode,
        uiSceleEnabled: Bool = true,
        uiEmas3Enabled: Bool = false
    ) -> [String] {
        switch self {
        case .ui:
            var list: [String] = []
            switch uiFacultyMode {
            case .fasilkom:
                list.append("SCELE")
                if uiEmas3Enabled { list.append("EMAS 3") }
                list.append(uiFacultyMode.schedulePortalName)
            case .nonFasilkom:
                list.append("EMAS 3")
                if uiSceleEnabled { list.append("SCELE") }
                list.append(uiFacultyMode.schedulePortalName)
            }
            return list
        case .ugm:
            return ["eLOK", "SIMASTER"]
        case .itb:
            return ["Edunex", "MS Teams", "SIX"]
        }
    }

    public func profileSummary(
        uiFacultyMode: UIFacultyMode,
        uiSceleEnabled: Bool = true,
        uiEmas3Enabled: Bool = false,
        language: AppLanguage
    ) -> String {
        let integrations = activeIntegrations(
            uiFacultyMode: uiFacultyMode,
            uiSceleEnabled: uiSceleEnabled,
            uiEmas3Enabled: uiEmas3Enabled
        ).joined(separator: " + ")

        switch self {
        case .ui:
            return "\(uiFacultyMode.displayName(language: language)) · \(integrations)"
        case .ugm, .itb:
            return "\(displayName) · \(integrations)"
        }
    }

    public func loginMethodDescription(language: AppLanguage, uiFacultyMode: UIFacultyMode) -> String {
        guard self == .ui else {
            return loginMethodDescription(language: language)
        }
        let isID = language == .id
        switch uiFacultyMode {
        case .fasilkom:
            return isID
                ? "Masuk lewat SSO UI untuk sinkronisasi SCELE, jadwal SLCM, dan EMAS 3 opsional."
                : "Sign in with SSO UI to sync SCELE, SLCM schedule, and optional EMAS 3."
        case .nonFasilkom:
            return isID
                ? "Masuk lewat SSO UI untuk sinkronisasi EMAS 3 UI, jadwal UI, dan SCELE opsional."
                : "Sign in with SSO UI to sync UI EMAS 3, UI schedule, and optional SCELE."
        }
    }

    public func lmsSyncDescription(language: AppLanguage, uiFacultyMode: UIFacultyMode) -> String {
        guard self == .ui else {
            return lmsSyncDescription(language: language)
        }
        let isID = language == .id
        switch uiFacultyMode {
        case .fasilkom:
            return isID
                ? "Menyinkronkan tugas SCELE Fasilkom UI (dan EMAS 3 opsional untuk MK MPK/lintas fakultas) via Moodle REST API atau ephemeral SSO WebView."
                : "Syncs Fasilkom UI SCELE assignments (plus optional EMAS 3 for cross-faculty courses) via Moodle REST API or ephemeral SSO WebView."
        case .nonFasilkom:
            return isID
                ? "Menyinkronkan tugas EMAS 3 UI (dan SCELE opsional) via Moodle REST API, Security Key, atau ephemeral SSO WebView."
                : "Syncs UI EMAS 3 assignments (plus optional SCELE) via Moodle REST API, Security Key, or ephemeral SSO WebView."
        }
    }

    public func scheduleSyncDescription(language: AppLanguage, uiFacultyMode: UIFacultyMode) -> String {
        guard self == .ui else {
            return scheduleSyncDescription(language: language)
        }
        let isID = language == .id
        switch uiFacultyMode {
        case .fasilkom:
            return scheduleSyncDescription(language: language)
        case .nonFasilkom:
            return isID
                ? "Menyinkronkan jadwal kuliah UI secara aman lewat ephemeral WKWebView via SSO UI dan memicu pengingat payung sebelum kelas saat hujan."
                : "Syncs your UI class schedule safely via ephemeral WKWebView with SSO UI and triggers umbrella alerts before rainy classes."
        }
    }
}

// MARK: - Campus-Neutral Academic Models

public enum AcademicSubmissionStatus: String, Codable, Equatable, Sendable {
    case notSubmitted
    case draft
    case submitted
    case graded
}

public struct AcademicDeadline: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let campus: CampusProfile
    public let courseCode: String
    public let courseName: String
    public let title: String
    public let dueDate: Date
    public let submissionStatus: AcademicSubmissionStatus
    public let sourceURL: URL?

    public init(
        id: String,
        campus: CampusProfile,
        courseCode: String = "",
        courseName: String = "",
        title: String,
        dueDate: Date,
        submissionStatus: AcademicSubmissionStatus = .notSubmitted,
        sourceURL: URL? = nil
    ) {
        self.id = id
        self.campus = campus
        self.courseCode = courseCode
        self.courseName = courseName
        self.title = title
        self.dueDate = dueDate
        self.submissionStatus = submissionStatus
        self.sourceURL = sourceURL
    }

    public var isSubmitted: Bool {
        submissionStatus == .submitted || submissionStatus == .graded
    }

    public var resolvedSourceName: String {
        if campus == .ui && id.hasPrefix(Emas3UIProvider.deadlineIDPrefix) {
            return "EMAS 3"
        }
        return campus.lmsName
    }

    public func urgencyTier(now: Date = Date()) -> DeadlineUrgencyTier {
        DeadlineUrgencyTier.from(
            timeRemaining: dueDate.timeIntervalSince(now),
            isSubmitted: isSubmitted
        )
    }

    public func toDeadlineAlertState(now: Date = Date(), language: AppLanguage = .en) -> DeadlineAlertState {
        let tier = urgencyTier(now: now)
        let isID = language == .id
        let courseLabel = courseCode.isEmpty ? courseName : courseCode
        let lms = resolvedSourceName

        let alertTitle: String
        let alertSubtitle: String

        switch tier {
        case .submitted:
            alertTitle = isID ? "\(title) sudah terkumpul" : "\(title) submitted"
            alertSubtitle = isID
                ? "\(lms) · \(submissionStatus == .graded ? "Sudah dinilai" : "Pengingat dimatikan")"
                : "\(lms) · \(submissionStatus == .graded ? "Graded" : "Reminders are off")"
        case .overdue:
            alertTitle = isID ? "\(title) sudah lewat tenggat" : "\(title) is overdue"
            alertSubtitle = isID
                ? "\(lms) mungkin masih menerimanya. Coba kumpulkan."
                : "\(lms) may still take it. Try submitting."
        case .due1h:
            alertTitle = isID ? "\(title) deadline < 2 jam" : "\(title) due soon"
            alertSubtitle = statusSubtitle(lms: lms, isID: isID)
        case .due3h:
            alertTitle = isID ? "\(title) deadline 3 jam lagi" : "\(title) due in ~3 hours"
            alertSubtitle = statusSubtitle(lms: lms, isID: isID)
        case .due6h:
            alertTitle = isID ? "\(title) deadline 6 jam lagi" : "\(title) due in ~6 hours"
            alertSubtitle = statusSubtitle(lms: lms, isID: isID)
        case .due12h:
            alertTitle = isID ? "\(title) deadline 12 jam lagi" : "\(title) due in ~12 hours"
            alertSubtitle = isID ? "\(lms) · \(tier.tagline(language: language))" : "\(lms) · \(tier.tagline(language: language))"
        case .due24h:
            alertTitle = isID ? "\(title) deadline besok" : "\(title) due tomorrow"
            alertSubtitle = "\(lms) · \(tier.tagline(language: language))"
        case .due2d:
            alertTitle = isID ? "\(title) deadline 2 hari lagi" : "\(title) due in 2 days"
            alertSubtitle = "\(lms) · \(tier.tagline(language: language))"
        case .due3d:
            alertTitle = isID ? "\(title) deadline 3 hari lagi" : "\(title) due in 3 days"
            alertSubtitle = "\(lms) · \(tier.tagline(language: language))"
        case .none, .allClear:
            alertTitle = title
            alertSubtitle = courseLabel.isEmpty ? lms : "\(lms) · \(courseLabel)"
        }

        return DeadlineAlertState(
            tier: tier,
            title: alertTitle,
            subtitle: alertSubtitle,
            course: courseLabel,
            dueDate: dueDate,
            isSimulated: false
        )
    }

    private func statusSubtitle(lms: String, isID: Bool) -> String {
        switch submissionStatus {
        case .draft:
            return isID ? "\(lms) · Masih draf · belum dikumpulkan" : "\(lms) · Still a draft · not submitted"
        case .notSubmitted:
            return isID ? "\(lms) · Belum dikumpulkan" : "\(lms) · Not submitted yet"
        case .submitted:
            return isID ? "\(lms) · Terkumpul" : "\(lms) · Submitted"
        case .graded:
            return isID ? "\(lms) · Sudah dinilai" : "\(lms) · Graded"
        }
    }
}

public struct ClassSession: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let campus: CampusProfile
    public let courseCode: String
    public let courseName: String
    public let weekday: Int // 1 = Sunday ... 7 = Saturday
    public let startHour: Int
    public let startMinute: Int
    public let endHour: Int
    public let endMinute: Int
    public let location: String
    public let lecturer: String

    public init(
        id: String,
        campus: CampusProfile,
        courseCode: String = "",
        courseName: String,
        weekday: Int,
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int,
        location: String = "",
        lecturer: String = ""
    ) {
        self.id = id
        self.campus = campus
        self.courseCode = courseCode
        self.courseName = courseName
        self.weekday = min(max(weekday, 1), 7)
        self.startHour = min(max(startHour, 0), 23)
        self.startMinute = min(max(startMinute, 0), 59)
        self.endHour = min(max(endHour, 0), 23)
        self.endMinute = min(max(endMinute, 0), 59)
        self.location = location
        self.lecturer = lecturer
    }

    public var formattedTimeRange: String {
        String(format: "%02d:%02d - %02d:%02d", startHour, startMinute, endHour, endMinute)
    }
}

// MARK: - Generic Campus Provider Protocols (Phase 2 Plug-In Foundation)

public enum CampusConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(accountLabel: String)
    case error(String)
}

@MainActor
public protocol LMSProvider: AnyObject {
    var campus: CampusProfile { get }
    var providerName: String { get }
    var connectionState: CampusConnectionState { get }

    func connect() async throws
    func disconnect() async
    func fetchDeadlines() async throws -> [AcademicDeadline]
}

@MainActor
public protocol ScheduleProvider: AnyObject {
    var campus: CampusProfile { get }
    var providerName: String { get }
    var connectionState: CampusConnectionState { get }

    func connect() async throws
    func disconnect() async
    func fetchWeeklySchedule() async throws -> [ClassSession]
}

// MARK: - Zero-Network Phase 1 Placeholder Providers

@MainActor
public final class PlaceholderLMSProvider: LMSProvider {
    public let campus: CampusProfile
    public var providerName: String { campus.lmsName }
    public private(set) var connectionState: CampusConnectionState = .disconnected

    public init(campus: CampusProfile) {
        self.campus = campus
    }

    public func connect() async throws {
        connectionState = .disconnected
    }

    public func disconnect() async {
        connectionState = .disconnected
    }

    public func fetchDeadlines() async throws -> [AcademicDeadline] {
        []
    }
}

@MainActor
public final class PlaceholderScheduleProvider: ScheduleProvider {
    public let campus: CampusProfile
    public var providerName: String { campus.scheduleName }
    public private(set) var connectionState: CampusConnectionState = .disconnected

    public init(campus: CampusProfile) {
        self.campus = campus
    }

    public func connect() async throws {
        connectionState = .disconnected
    }

    public func disconnect() async {
        connectionState = .disconnected
    }

    public func fetchWeeklySchedule() async throws -> [ClassSession] {
        []
    }
}
