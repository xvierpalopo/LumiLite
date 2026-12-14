import Foundation
import Observation

// MARK: - Academic Profile Selection (Campus + Optional UI Faculty)

public struct AcademicProfileSelection: Equatable, Hashable, Codable, Sendable {
    public let campus: CampusProfile
    public let uiFacultyMode: UIFacultyMode?

    public init(campus: CampusProfile, uiFacultyMode: UIFacultyMode? = nil) {
        self.campus = campus
        if campus == .ui {
            self.uiFacultyMode = uiFacultyMode ?? .fasilkom
        } else {
            self.uiFacultyMode = nil
        }
    }

    public static func ui(_ mode: UIFacultyMode = .fasilkom) -> AcademicProfileSelection {
        AcademicProfileSelection(campus: .ui, uiFacultyMode: mode)
    }

    public static let ugm = AcademicProfileSelection(campus: .ugm, uiFacultyMode: nil)
    public static let itb = AcademicProfileSelection(campus: .itb, uiFacultyMode: nil)

    public func title(language: AppLanguage) -> String {
        switch campus {
        case .ui:
            let mode = uiFacultyMode ?? .fasilkom
            return mode == .fasilkom
                ? "UI · Fasilkom"
                : (language == .id ? "UI · Fakultas Lain" : "UI · Other Faculties")
        case .ugm:
            return "UGM"
        case .itb:
            return "ITB"
        }
    }

    public func subtitle(language: AppLanguage) -> String {
        switch campus {
        case .ui:
            let mode = uiFacultyMode ?? .fasilkom
            switch mode {
            case .fasilkom:
                return language == .id ? "SCELE + Jadwal SLCM" : "SCELE + SLCM Schedule"
            case .nonFasilkom:
                return language == .id ? "EMAS 3 UI" : "EMAS 3 UI"
            }
        case .ugm:
            return "eLOK + SIMASTER"
        case .itb:
            return "Edunex + MS Teams + SIX"
        }
    }
}

// MARK: - 2-Step Campus / UI Faculty Switch Confirmation State Machine

public enum CampusSwitchStep: Int, Equatable, Sendable {
    case reviewImpact = 1
    case finalConfirmation = 2
}

public struct CampusSwitchDecision: Equatable, Sendable {
    public let from: AcademicProfileSelection
    public let to: AcademicProfileSelection
    public let clearPreviousKeychainCredentials: Bool

    public init(
        from: AcademicProfileSelection,
        to: AcademicProfileSelection,
        clearPreviousKeychainCredentials: Bool
    ) {
        self.from = from
        self.to = to
        self.clearPreviousKeychainCredentials = clearPreviousKeychainCredentials
    }
}

public enum CampusSwitchError: LocalizedError, Equatable, Sendable {
    case noChangeRequested
    case stepOneNotCompleted
    case alreadyCompleted
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .noChangeRequested:
            return "Target campus or faculty is already active."
        case .stepOneNotCompleted:
            return "Step 1 review must be completed before final confirmation."
        case .alreadyCompleted:
            return "This profile switch has already been confirmed."
        case .cancelled:
            return "This profile switch was cancelled."
        }
    }
}

/// Enforces an explicit 2-step confirmation flow ("Konfirmasi 2 Kali") before switching
/// Campus (UI / UGM / ITB) or UI Faculty (Fasilkom / Non-Fasilkom).
/// Refuses final confirmation until Step 1 -> Step 2 has been completed.
@MainActor
@Observable
public final class CampusSwitchConfirmationStateMachine {
    public let currentProfile: AcademicProfileSelection
    public let targetProfile: AcademicProfileSelection

    public private(set) var step: CampusSwitchStep = .reviewImpact
    public var clearPreviousKeychainCredentials: Bool = false
    public private(set) var hasCompletedStepOne: Bool = false
    public private(set) var isCompleted: Bool = false
    public private(set) var isCancelled: Bool = false

    public init(
        currentProfile: AcademicProfileSelection,
        targetProfile: AcademicProfileSelection,
        clearPreviousKeychainCredentials: Bool = false
    ) {
        self.currentProfile = currentProfile
        self.targetProfile = targetProfile
        self.clearPreviousKeychainCredentials = clearPreviousKeychainCredentials
    }

    public var hasProfileChange: Bool {
        currentProfile != targetProfile
    }

    public var isFacultyOnlySwitch: Bool {
        currentProfile.campus == .ui
            && targetProfile.campus == .ui
            && currentProfile.uiFacultyMode != targetProfile.uiFacultyMode
    }

    public var canAdvanceToStepTwo: Bool {
        step == .reviewImpact && hasProfileChange && !isCompleted && !isCancelled
    }

    public var canConfirmFinal: Bool {
        step == .finalConfirmation && hasCompletedStepOne && hasProfileChange && !isCompleted && !isCancelled
    }

    @discardableResult
    public func proceedToStepTwo() -> Bool {
        guard canAdvanceToStepTwo else { return false }
        hasCompletedStepOne = true
        step = .finalConfirmation
        return true
    }

    public func goBackToStepOne() {
        guard step == .finalConfirmation, !isCompleted, !isCancelled else { return }
        step = .reviewImpact
        hasCompletedStepOne = false
    }

    public func confirmSwitch() throws -> CampusSwitchDecision {
        guard !isCancelled else {
            throw CampusSwitchError.cancelled
        }
        guard !isCompleted else {
            throw CampusSwitchError.alreadyCompleted
        }
        guard hasProfileChange else {
            throw CampusSwitchError.noChangeRequested
        }
        guard step == .finalConfirmation && hasCompletedStepOne else {
            throw CampusSwitchError.stepOneNotCompleted
        }

        isCompleted = true
        return CampusSwitchDecision(
            from: currentProfile,
            to: targetProfile,
            clearPreviousKeychainCredentials: clearPreviousKeychainCredentials
        )
    }

    public func cancel() {
        guard !isCompleted else { return }
        isCancelled = true
        hasCompletedStepOne = false
    }

    public func reset() {
        step = .reviewImpact
        clearPreviousKeychainCredentials = false
        hasCompletedStepOne = false
        isCompleted = false
        isCancelled = false
    }
}

// MARK: - Official Campus Domain Registry (Security Transparency)

public struct CampusOfficialDomain: Identifiable, Equatable, Sendable {
    public let host: String
    public let roleID: String
    public let roleEN: String

    public var id: String { host }

    public init(host: String, roleID: String, roleEN: String) {
        self.host = host
        self.roleID = roleID
        self.roleEN = roleEN
    }

    public func roleLabel(language: AppLanguage) -> String {
        language == .id ? roleID : roleEN
    }
}

public enum CampusOfficialDomainRegistry {
    public static func officialDomains(
        for campus: CampusProfile,
        uiFacultyMode: UIFacultyMode? = nil
    ) -> [CampusOfficialDomain] {
        switch campus {
        case .ui:
            let sso = CampusOfficialDomain(
                host: "sso.ui.ac.id",
                roleID: "Autentikasi SSO UI resmi",
                roleEN: "Official UI SSO authentication"
            )
            let scele = CampusOfficialDomain(
                host: "scele.cs.ui.ac.id",
                roleID: "LMS SCELE Fasilkom UI",
                roleEN: "Fasilkom UI SCELE LMS"
            )
            let emas3 = CampusOfficialDomain(
                host: "emas3.ui.ac.id",
                roleID: "LMS EMAS 3 Universitas Indonesia",
                roleEN: "UI EMAS 3 LMS"
            )
            let slcm = CampusOfficialDomain(
                host: "slcm.ui.ac.id",
                roleID: "Jadwal Kuliah SLCM UI",
                roleEN: "UI SLCM Class Schedule"
            )
            if uiFacultyMode == .nonFasilkom {
                return [sso, emas3, scele, slcm]
            }
            return [sso, scele, emas3, slcm]

        case .ugm:
            return [
                CampusOfficialDomain(
                    host: "sso.ugm.ac.id",
                    roleID: "Autentikasi SSO UGM resmi",
                    roleEN: "Official UGM SSO authentication"
                ),
                CampusOfficialDomain(
                    host: "elok.ugm.ac.id",
                    roleID: "LMS eLOK Moodle UGM",
                    roleEN: "UGM eLOK Moodle LMS"
                ),
                CampusOfficialDomain(
                    host: "simaster.ugm.ac.id",
                    roleID: "Jadwal Kuliah SIMASTER UGM",
                    roleEN: "UGM SIMASTER Class Schedule"
                )
            ]

        case .itb:
            return [
                CampusOfficialDomain(
                    host: "sso.itb.ac.id",
                    roleID: "Autentikasi INA / SSO ITB resmi",
                    roleEN: "Official ITB INA / SSO authentication"
                ),
                CampusOfficialDomain(
                    host: "edunex.itb.ac.id",
                    roleID: "Portal LMS Edunex ITB",
                    roleEN: "ITB Edunex LMS portal"
                ),
                CampusOfficialDomain(
                    host: "api-edunex.cognisia.id",
                    roleID: "API Resmi Tugas & Ujian Edunex",
                    roleEN: "Official Edunex Tasks & Exams API"
                ),
                CampusOfficialDomain(
                    host: "six.itb.ac.id",
                    roleID: "Jadwal Kuliah SIX ITB (Read-Only)",
                    roleEN: "ITB SIX Class Schedule (Read-Only)"
                ),
                CampusOfficialDomain(
                    host: "teams.microsoft.com",
                    roleID: "Microsoft Teams Assignments ITB",
                    roleEN: "ITB Microsoft Teams Assignments"
                )
            ]
        }
    }
}

// MARK: - Profile Switch Executor (State Reset + Optional Keychain Cleanup)

/// Executes a confirmed `CampusSwitchDecision` in deterministic order:
/// 1. Resets active in-memory UI state (deadlines, schedule, alerts, briefing).
/// 2. Optionally clears previous campus/source Keychain tokens & sessions when opted in.
/// 3. Persists the new campus/faculty profile into `SettingsStore`.
public enum CampusProfileSwitchExecutor {
    @MainActor
    public static func execute(
        decision: CampusSwitchDecision,
        settingsStore: SettingsStore,
        currentLMSProvider: (any LMSProvider)?,
        currentUILMSProvider: UIAggregatedLMSProvider?,
        currentScheduleProvider: (any ScheduleProvider)?,
        onResetUIState: () -> Void
    ) async {
        onResetUIState()

        if decision.clearPreviousKeychainCredentials {
            if decision.from.campus != decision.to.campus {
                await currentLMSProvider?.disconnect()
                await currentScheduleProvider?.disconnect()
            } else if decision.from.campus == .ui && decision.to.campus == .ui {
                let previousPrimary = decision.from.uiFacultyMode?.primarySource ?? .scele
                await currentUILMSProvider?.disconnect(source: previousPrimary)
                if decision.from.uiFacultyMode == .fasilkom {
                    await currentScheduleProvider?.disconnect()
                }
            }
        }

        settingsStore.applyProfileSwitch(decision)
    }
}
