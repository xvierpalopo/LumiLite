import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("CampusOnboarding & AcademicProviders")
@MainActor
struct CampusOnboardingTests {
    @Test("CampusProfile exposes accurate UI, UGM, and ITB metadata and round-trips Codable")
    func campusProfileMetadataAndCoding() throws {
        #expect(CampusProfile.allCases == [.ui, .ugm, .itb])

        #expect(CampusProfile.ui.shortName == "UI")
        #expect(CampusProfile.ui.displayName == "Universitas Indonesia")
        #expect(CampusProfile.ui.lmsName == "SCELE")
        #expect(CampusProfile.ui.scheduleName == "SLCM")
        #expect(CampusProfile.ui.lmsAuthMethod == "SSO UI")
        #expect(CampusProfile.ui.scheduleAuthMethod == "SSO UI")
        #expect(CampusProfile.ui.logoID == "ui")

        #expect(CampusProfile.ugm.shortName == "UGM")
        #expect(CampusProfile.ugm.displayName == "Universitas Gadjah Mada")
        #expect(CampusProfile.ugm.lmsName == "eLOK")
        #expect(CampusProfile.ugm.scheduleName == "SIMASTER")
        #expect(CampusProfile.ugm.lmsAuthMethod == "SSO UGM / Token eLOK")
        #expect(CampusProfile.ugm.scheduleAuthMethod == "SSO UGM")
        #expect(CampusProfile.ugm.logoID == "ugm")

        #expect(CampusProfile.itb.shortName == "ITB")
        #expect(CampusProfile.itb.displayName == "Institut Teknologi Bandung")
        #expect(CampusProfile.itb.lmsName == "Edunex + MS Teams")
        #expect(CampusProfile.itb.scheduleName == "SIX")
        #expect(CampusProfile.itb.logoID == "itb")

        #expect(CampusLogoAssetResolver.fileStem(for: CampusProfile.ui.logoID) == "ui-logo")
        #expect(CampusLogoAssetResolver.fileStem(for: CampusProfile.ugm.logoID) == "ugm-logo")
        #expect(CampusLogoAssetResolver.fileStem(for: CampusProfile.itb.logoID) == "itb-logo")

        #expect(LumiPage.deadlines.title(language: .en, campus: .ui) == "SCELE")
        #expect(LumiPage.classes.title(language: .en, campus: .ui) == "SLCM")
        #expect(LumiPage.deadlines.title(language: .id, campus: .ugm) == "eLOK")
        #expect(LumiPage.classes.title(language: .id, campus: .ugm) == "SIMASTER")
        #expect(LumiPage.deadlines.title(language: .id, campus: .itb) == "Edunex + MS Teams")
        #expect(LumiPage.classes.title(language: .id, campus: .itb) == "SIX")

        for campus in CampusProfile.allCases {
            let encoded = try JSONEncoder().encode(campus)
            let decoded = try JSONDecoder().decode(CampusProfile.self, from: encoded)
            #expect(decoded == campus)
        }
    }

    @Test("Onboarding state defaults to false, decodes legacy JSON safely, and persists without resetting settings")
    func onboardingPersistence() throws {
        let defaults = LumiSettings()
        #expect(defaults.campusProfile == .ui)
        #expect(defaults.hasCompletedCampusOnboarding == false)

        let legacyJSON = ##"{"theme":"glass","accentHex":"#60a5fa","cardW":460}"##.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(LumiSettings.self, from: legacyJSON)
        #expect(decodedLegacy.campusProfile == .ui)
        #expect(decodedLegacy.hasCompletedCampusOnboarding == false)
        #expect(decodedLegacy.theme == .glass)
        #expect(decodedLegacy.cardW == 460)

        let suiteName = "com.lumilite.tests.campus.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: ud, key: "test.campus.settings")
        store.settings.theme = .gradient
        store.setAccentHex("#f472b6")
        store.settings.cardW = 450

        store.selectCampus(.ugm, completeOnboarding: true)
        #expect(store.settings.campusProfile == .ugm)
        #expect(store.settings.hasCompletedCampusOnboarding == true)
        // Unrelated settings must remain untouched
        #expect(store.settings.theme == .gradient)
        #expect(store.settings.accentHex == "#f472b6")
        #expect(store.settings.cardW == 450)

        let reloaded = SettingsStore(userDefaults: ud, key: "test.campus.settings")
        #expect(reloaded.settings.campusProfile == .ugm)
        #expect(reloaded.settings.hasCompletedCampusOnboarding == true)
        #expect(reloaded.settings.theme == .gradient)
        #expect(reloaded.settings.accentHex == "#f472b6")

        // Switching back to UI preserves onboarding completion and other settings
        reloaded.selectCampus(.ui, completeOnboarding: true)
        let reloadedAgain = SettingsStore(userDefaults: ud, key: "test.campus.settings")
        #expect(reloadedAgain.settings.campusProfile == .ui)
        #expect(reloadedAgain.settings.hasCompletedCampusOnboarding == true)
        #expect(reloadedAgain.settings.cardW == 450)
    }

    @Test("Skip campus onboarding marks flag complete without altering defaults")
    func skipCampusOnboarding() throws {
        let suiteName = "com.lumilite.tests.campus.skip.\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: suiteName))
        defer { ud.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: ud, key: "test.campus.skip")
        #expect(store.settings.hasCompletedCampusOnboarding == false)
        store.skipCampusOnboarding()
        #expect(store.settings.hasCompletedCampusOnboarding == true)
        #expect(store.settings.campusProfile == .ui)

        let reloaded = SettingsStore(userDefaults: ud, key: "test.campus.skip")
        #expect(reloaded.settings.hasCompletedCampusOnboarding == true)
    }

    @Test("AcademicDeadline maps accurately to DeadlineAlertState across urgency tiers and campuses")
    func academicDeadlineToAlertStateMapping() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let uiUrgent = AcademicDeadline(
            id: "ui-1",
            campus: .ui,
            courseCode: "CSGE602022",
            courseName: "Sistem Operasi",
            title: "Lab 3",
            dueDate: now.addingTimeInterval(3600),
            submissionStatus: .draft
        )
        let uiAlert = uiUrgent.toDeadlineAlertState(now: now, language: .en)
        #expect(uiAlert.tier == .due1h)
        #expect(uiAlert.isSimulated == false)
        #expect(uiAlert.course == "CSGE602022")
        #expect(uiAlert.subtitle.contains("SCELE"))

        let ugmOverdue = AcademicDeadline(
            id: "ugm-1",
            campus: .ugm,
            courseCode: "MII-2201",
            courseName: "Basis Data",
            title: "Tugas ERD",
            dueDate: now.addingTimeInterval(-600),
            submissionStatus: .notSubmitted
        )
        let ugmOverdueAlert = ugmOverdue.toDeadlineAlertState(now: now, language: .id)
        #expect(ugmOverdueAlert.tier == .overdue)
        #expect(ugmOverdueAlert.isSimulated == false)
        #expect(ugmOverdueAlert.subtitle.contains("eLOK"))

        let ugmSixHours = AcademicDeadline(
            id: "ugm-2",
            campus: .ugm,
            courseName: "Jaringan Komputer",
            title: "Kuis 2",
            dueDate: now.addingTimeInterval(6 * 3600),
            submissionStatus: .notSubmitted
        )
        let sixHourAlert = ugmSixHours.toDeadlineAlertState(now: now, language: .en)
        #expect(sixHourAlert.tier == .due6h)
        #expect(sixHourAlert.course == "Jaringan Komputer")
        #expect(sixHourAlert.subtitle.contains("eLOK"))

        let submitted = AcademicDeadline(
            id: "ui-2",
            campus: .ui,
            courseCode: "PBD",
            courseName: "Pengantar Basis Data",
            title: "Tugas 1",
            dueDate: now.addingTimeInterval(1800),
            submissionStatus: .submitted
        )
        let submittedAlert = submitted.toDeadlineAlertState(now: now, language: .en)
        #expect(submittedAlert.tier == .submitted)
        #expect(submittedAlert.subtitle.contains("SCELE"))

        let graded = AcademicDeadline(
            id: "ugm-3",
            campus: .ugm,
            courseCode: "PBO",
            courseName: "Pemrograman Berorientasi Objek",
            title: "Praktikum 4",
            dueDate: now.addingTimeInterval(-7200),
            submissionStatus: .graded
        )
        let gradedAlert = graded.toDeadlineAlertState(now: now, language: .id)
        #expect(gradedAlert.tier == .submitted)
        #expect(gradedAlert.subtitle.contains("eLOK"))

        let itbDue = AcademicDeadline(
            id: "itb-1",
            campus: .itb,
            courseCode: "IF2211",
            courseName: "Strategi Algoritma",
            title: "Tucil 2",
            dueDate: now.addingTimeInterval(3 * 3600),
            submissionStatus: .notSubmitted
        )
        let itbAlert = itbDue.toDeadlineAlertState(now: now, language: .id)
        #expect(itbAlert.tier == .due3h)
        #expect(itbAlert.course == "IF2211")
        #expect(itbAlert.subtitle.contains("Edunex + MS Teams"))
    }

    @Test("ClassSession formatting and placeholder providers work cleanly without network")
    func classSessionAndPlaceholderProviders() async throws {
        let session = ClassSession(
            id: "cls-1",
            campus: .ugm,
            courseCode: "MII-2101",
            courseName: "Algoritma",
            weekday: 2,
            startHour: 8,
            startMinute: 0,
            endHour: 9,
            endMinute: 40,
            location: "S2.104",
            lecturer: "Dr. Budi"
        )
        #expect(session.formattedTimeRange == "08:00 - 09:40")

        let lms = PlaceholderLMSProvider(campus: .ugm)
        #expect(lms.campus == .ugm)
        #expect(lms.providerName == "eLOK")
        #expect(lms.connectionState == .disconnected)
        let deadlines = try await lms.fetchDeadlines()
        #expect(deadlines.isEmpty)

        let schedule = PlaceholderScheduleProvider(campus: .ui)
        #expect(schedule.campus == .ui)
        #expect(schedule.providerName == "SLCM")
        #expect(schedule.connectionState == .disconnected)
        let classes = try await schedule.fetchWeeklySchedule()
        #expect(classes.isEmpty)
    }

    @Test("LumiPixelRenderer caches identical render inputs and prewarms idle mascot frames")
    func mascotPixelRendererCacheAndPrewarm() {
        LumiPixelRenderer.clearRenderCache()
        LumiPixelRenderer.prewarm(look: .classicDefault, isCalm: false)

        let controller = LumiMascotPlaybackController(isCalm: false)
        let input = controller.renderInput(look: .classicDefault, body: true)
        let first = LumiPixelRenderer.renderCGImage(state: input)
        let second = LumiPixelRenderer.renderCGImage(state: input)

        #expect(first != nil)
        #expect(second != nil)
        #expect(first?.width == LumiPixelRenderer.gridWidth)
        #expect(first?.height == LumiPixelRenderer.gridHeight)
        #expect(first === second)
    }
}
