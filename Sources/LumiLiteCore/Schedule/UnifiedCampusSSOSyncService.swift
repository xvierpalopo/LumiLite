import Foundation
import Observation

public enum UnifiedSyncServiceStepID: String, Equatable, Hashable, Sendable {
    case slcmSchedule = "ui-slcm"
    case sceleLMS = "ui-scele"
    case emas3LMS = "ui-emas3"
    case simasterSchedule = "ugm-simaster"
    case elokLMS = "ugm-elok"
    case sixSchedule = "itb-six"
    case edunexLMS = "itb-edunex"
    case teamsLMS = "itb-teams"
    case sibangkuExams = "ui-sibangku"

    public var displayName: String {
        switch self {
        case .slcmSchedule: return "SLCM"
        case .sceleLMS: return "SCELE"
        case .emas3LMS: return "EMAS 3"
        case .simasterSchedule: return "SIMASTER"
        case .elokLMS: return "eLOK"
        case .sixSchedule: return "SIX"
        case .edunexLMS: return "Edunex"
        case .teamsLMS: return "MS Teams"
        case .sibangkuExams: return "SIBANGKU"
        }
    }
}

public struct UnifiedCampusSyncOptions: Equatable, Sendable {
    public let campus: CampusProfile
    public let uiFacultyMode: UIFacultyMode
    public let includeUIEmas3: Bool
    public let includeITBTeams: Bool
    /// Reads SIBANGKU exam seats in the same SSO UI session. Only honoured for Fasilkom UI
    /// (`CampusExamsGate`); ignored for every other profile.
    public let includeSIBANGKU: Bool

    public init(
        campus: CampusProfile,
        uiFacultyMode: UIFacultyMode = .fasilkom,
        includeUIEmas3: Bool = false,
        includeITBTeams: Bool = false,
        includeSIBANGKU: Bool = false
    ) {
        self.campus = campus
        self.uiFacultyMode = uiFacultyMode
        self.includeUIEmas3 = includeUIEmas3
        self.includeITBTeams = includeITBTeams
        self.includeSIBANGKU = includeSIBANGKU
    }
}

public struct UnifiedCampusSyncPlan: Equatable, Sendable {
    public let options: UnifiedCampusSyncOptions
    public let stepIDs: [UnifiedSyncServiceStepID]
    public let sequenceRequest: EphemeralWebSequenceRequest

    public var primaryButtonTitleID: String {
        switch options.campus {
        case .ui: return "Login via SSO UI"
        case .ugm: return "Login via SSO UGM"
        case .itb: return "Login via INA / MS365 ITB"
        }
    }

    public var primaryButtonTitleEN: String {
        switch options.campus {
        case .ui: return "Sign in via SSO UI"
        case .ugm: return "Sign in via SSO UGM"
        case .itb: return "Sign in via INA / MS365 ITB"
        }
    }

    public var serviceSummary: String {
        stepIDs.map(\.displayName).joined(separator: " + ")
    }
}

public struct UnifiedCampusSyncReport: Equatable, Sendable {
    public let campus: CampusProfile
    public let syncedSessions: [ClassSession]
    public let syncedDeadlines: [AcademicDeadline]
    public let completedStepIDs: [UnifiedSyncServiceStepID]
    public let stepErrors: [UnifiedSyncServiceStepID: String]
    public let usedMoodleDOMFallback: Bool
    public let syncedAt: Date
    /// Raw Inbox/Grades/Forum/TA bundles captured per Moodle LMS in this session.
    public let campusExtrasPayloads: [CampusExtrasSource: String]
    /// SIBANGKU seats read in this session (Fasilkom UI only).
    public let sibangkuSnapshot: SibangkuSnapshot?

    public init(
        campus: CampusProfile,
        syncedSessions: [ClassSession] = [],
        syncedDeadlines: [AcademicDeadline] = [],
        completedStepIDs: [UnifiedSyncServiceStepID] = [],
        stepErrors: [UnifiedSyncServiceStepID: String] = [:],
        usedMoodleDOMFallback: Bool = false,
        syncedAt: Date = Date(),
        campusExtrasPayloads: [CampusExtrasSource: String] = [:],
        sibangkuSnapshot: SibangkuSnapshot? = nil
    ) {
        self.campusExtrasPayloads = campusExtrasPayloads
        self.sibangkuSnapshot = sibangkuSnapshot
        self.campus = campus
        self.syncedSessions = syncedSessions
        self.syncedDeadlines = syncedDeadlines
        self.completedStepIDs = completedStepIDs
        self.stepErrors = stepErrors
        self.usedMoodleDOMFallback = usedMoodleDOMFallback
        self.syncedAt = syncedAt
    }
}

/// 1-Door Ephemeral SSO Sync Orchestrator:
/// Opens a single non-persistent `WKWebView` session per campus, completes SSO once,
/// pulls schedule + LMS deadlines sequentially in that same session, caches results offline,
/// and immediately destroys the `WKWebView` and `WKWebsiteDataStore.nonPersistent()`.
@MainActor
@Observable
public final class UnifiedCampusSSOSyncService {
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil
    public private(set) var lastReport: UnifiedCampusSyncReport? = nil

    private let sequenceEngine: any EphemeralWebSequenceRunning
    /// Single-flight: a second `sync` while one runs awaits this same task (no second window).
    private var inFlight: Task<UnifiedCampusSyncReport, Error>?
    public private(set) var coalescedCallCount: Int = 0
    private let scheduleCache: ScheduleOfflineCache
    private let lmsCache: LMSOfflineCache
    private let emas3Cache: Emas3OfflineCache
    private let itbCache: ITBLMSOfflineCache

    public init(
        sequenceEngine: (any EphemeralWebSequenceRunning)? = nil,
        scheduleCache: ScheduleOfflineCache = ScheduleOfflineCache(),
        lmsCache: LMSOfflineCache = LMSOfflineCache(),
        emas3Cache: Emas3OfflineCache = Emas3OfflineCache(),
        itbCache: ITBLMSOfflineCache = ITBLMSOfflineCache()
    ) {
        self.sequenceEngine = sequenceEngine ?? EphemeralWebSyncEngine()
        self.scheduleCache = scheduleCache
        self.lmsCache = lmsCache
        self.emas3Cache = emas3Cache
        self.itbCache = itbCache
    }

    /// Cancel button / window close: stops the task, tears the WebView down, frees the lock.
    public func cancel() {
        inFlight?.cancel()
        inFlight = nil
        sequenceEngine.cancel()
        isSyncing = false
    }

    /// Surfaces the active ephemeral SSO login window above other apps (essential for `LSUIElement`).
    public func bringToFront() {
        guard isSyncing else { return }
        sequenceEngine.bringToFront()
    }

    // MARK: - SSO Host Allowlists

    /// SSO UI hosts shared by every UI step. Explicit (not `ui.ac.id`) so non-Fasilkom
    /// never reaches SCELE/SIBANGKU.
    nonisolated public static let uiSSOHosts: Set<String> = [
        "sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id",
        "academic.ui.ac.id", "slcm.ui.ac.id"
    ]

    /// Core SSO UI hosts without SLCM, used when `uiFacultyMode.supportsSLCM == false`.
    nonisolated public static let uiCoreSSOHosts: Set<String> = [
        "sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id",
        "academic.ui.ac.id"
    ]

    /// Every UGM portal sits under `ugm.ac.id` (sso, simaster, oauth.simaster, elok).
    nonisolated public static let ugmSSOHosts: Set<String> = ["ugm.ac.id"]

    /// Shared ITB Microsoft Entra / INA / MFA hosts.
    nonisolated public static let itbEntraSSOHosts: Set<String> = [
        "login.microsoftonline.com",
        "login.microsoft.com",
        "login.live.com",
        "account.live.com",
        "sso.itb.ac.id",
        "sts.itb.ac.id"
    ]

    /// Portal-side "Sign in with SSO" auto-continue: on a portal login page (host-guarded, so never
    /// on the CAS form itself), follows the SSO link at most twice per tab so the CAS session (`CASTGC`) carries
    /// the user through without another click.
    nonisolated public static func ssoAutoContinueScript(portalHosts: [String]) -> String {
        let hostGuard = EphemeralWebSyncEngine.makeHostGuardJS(allowedHosts: portalHosts)
        return #"""
        (function() {
          \#(hostGuard)
          try {
            if (/[?&]ticket=/.test(location.search)) return;
            var path = (location.pathname || '').toLowerCase();
            var body = document.body;
            var hasSimasterSignIn = Boolean(document.querySelector('a[href*="/ugmfw/signin_simaster/signin_proses"]'));
            var loginPage = /login|signin|sign-in|auth|accounts/.test(path) ||
              (body && body.classList && body.classList.contains('notloggedin')) ||
              ((path === '/' || path === '') && hasSimasterSignIn);
            if (!loginPage) return;
            var n = Number(sessionStorage.getItem('lumi-sso-continue') || 0);
            if (n >= 2) return;
            var links = document.querySelectorAll('a[href]');
            for (var i = 0; i < links.length; i++) {
              var href = String(links[i].href || '');
              var text = String((links[i].textContent || '')).toLowerCase();
              if (/logout|signout|help|bantuan|faq|forgot|lupa|reset|register|daftar|panduan|guide/i.test(href)) continue;
              if (/\b(lupa|forgot|reset|bantuan|help|faq|panduan|daftar|register)\b/i.test(text)) continue;
              if (/[?&]authCAS=CAS\b/i.test(href) ||
                  /\/ugmfw\/signin_simaster\/signin_proses(?:[/?#]|$)/i.test(href) ||
                  /^https:\/\/sso\.(ui|ugm)\.ac\.id\/(?:cas\d*\/)?login(?:[/?#]|$)/i.test(href)) {
                sessionStorage.setItem('lumi-sso-continue', String(n + 1));
                location.assign(href);
                return;
              }
            }
          } catch (_) {}
        })();
        """#
    }

    // MARK: - Pure Plan Builder (Unit-Testable)

    public static func buildPlan(options: UnifiedCampusSyncOptions) -> UnifiedCampusSyncPlan {
        switch options.campus {
        case .ui:
            return buildUIPlan(options: options)
        case .ugm:
            return buildUGMPlan(options: options)
        case .itb:
            return buildITBPlan(options: options)
        }
    }

    private static func buildUIPlan(options: UnifiedCampusSyncOptions) -> UnifiedCampusSyncPlan {
        var steps: [EphemeralWebSyncStep] = []
        var stepIDs: [UnifiedSyncServiceStepID] = []
        var allowedHosts: Set<String> = options.uiFacultyMode.supportsSLCM ? uiSSOHosts : uiCoreSSOHosts

        if options.uiFacultyMode.supportsSLCM {
            let slcmBase = SlcmUIProvider.makeSyncRequest()
            let slcmStep = EphemeralWebSyncStep(
                id: UnifiedSyncServiceStepID.slcmSchedule.rawValue,
                title: "Login via SSO UI · SLCM",
                startURL: slcmBase.startURL,
                allowedHosts: slcmBase.allowedHosts,
                userScripts: slcmBase.userScripts,
                messageHandlerName: slcmBase.messageHandlerName,
                cookiesTargetURL: slcmBase.cookiesTargetURL,
                cookieNamesToCapture: slcmBase.cookieNamesToCapture,
                completionHostSuffixes: slcmBase.completionHostSuffixes,
                requiredPayloadKeys: slcmBase.requiredPayloadKeys,
                capturePageHTMLOnCompletion: false,
                timeout: 240
            )
            let slcmStepWithSSO = slcmStep.addingUserScripts([
                EphemeralUserScript(source: ssoAutoContinueScript(portalHosts: ["slcm.ui.ac.id"]), injectionTime: .atDocumentEnd)
            ])
            steps.append(slcmStepWithSSO)
            stepIDs.append(.slcmSchedule)
            allowedHosts.formUnion(slcmBase.allowedHosts)
        }

        switch options.uiFacultyMode {
        case .fasilkom:
            let sceleStep = makeMoodleStep(
                id: .sceleLMS,
                source: .sceleUI,
                title: "Sync SCELE UI",
                startURLOverride: casLoginURL(for: .sceleUI)
            )
            steps.append(sceleStep)
            stepIDs.append(.sceleLMS)
            allowedHosts.formUnion(MoodleDashboardAJAXSource.sceleUI.ssoAllowedHosts)

            if options.includeUIEmas3 {
                let emasStep = makeMoodleStep(
                    id: .emas3LMS,
                    source: .emas3UI,
                    title: "Sync EMAS 3 UI",
                    startURLOverride: casLoginURL(for: .emas3UI)
                )
                steps.append(emasStep)
                stepIDs.append(.emas3LMS)
                allowedHosts.formUnion(MoodleDashboardAJAXSource.emas3UI.ssoAllowedHosts)
            }

            if options.includeSIBANGKU && CampusExamsGate.isSibangkuAvailable(campus: .ui, uiFacultyMode: options.uiFacultyMode) {
                // Last step: a slow or empty SIBANGKU never holds up schedule or deadlines.
                steps.append(SibangkuSync.makeSequenceStep(id: UnifiedSyncServiceStepID.sibangkuExams.rawValue).addingUserScripts([
                    EphemeralUserScript(source: ssoAutoContinueScript(portalHosts: ["ujian.cs.ui.ac.id"]), injectionTime: .atDocumentEnd)
                ]))
                stepIDs.append(.sibangkuExams)
                allowedHosts.formUnion(SibangkuSync.allowedHosts)
            }

        case .nonFasilkom:
            // Non-Fasilkom UI: EMAS 3 only (no SLCM when supportsSLCM == false). NEVER touch or allow SCELE/SIBANGKU.
            let emasStep = makeMoodleStep(
                id: .emas3LMS,
                source: .emas3UI,
                title: "Login via SSO UI · EMAS 3",
                startURLOverride: casLoginURL(for: .emas3UI),
                timeout: 240
            )
            steps.append(emasStep)
            stepIDs.append(.emas3LMS)
            allowedHosts.formUnion(MoodleDashboardAJAXSource.emas3UI.ssoAllowedHosts)
        }

        let sequence = EphemeralWebSequenceRequest(
            windowTitle: "Login via SSO UI",
            allowedHosts: allowedHosts,
            steps: steps,
            totalTimeout: 900
        )
        return UnifiedCampusSyncPlan(options: options, stepIDs: stepIDs, sequenceRequest: sequence)
    }

    /// Moodle `auth_cas` entry: skips the local login form and goes straight to CAS, which
    /// passes through silently once the first step has set the SSO session.
    public static func casLoginURL(for source: MoodleDashboardAJAXSource) -> URL {
        URL(string: source.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/login/index.php?authCAS=CAS")!
    }

    public static let ugmElokLoginURL = URL(string: "https://elok.ugm.ac.id/login/index.php?authCAS=CAS")!

    private static func buildUGMPlan(options: UnifiedCampusSyncOptions) -> UnifiedCampusSyncPlan {
        let elokStep = makeMoodleStep(
            id: .elokLMS,
            source: .elokUGM,
            title: "Login via SSO UGM · eLOK",
            startURLOverride: ugmElokLoginURL,
            timeout: 240
        )

        let simasterBase = SimasterUGMProvider.makeSyncRequest()
        let simasterStep = EphemeralWebSyncStep(
            id: UnifiedSyncServiceStepID.simasterSchedule.rawValue,
            title: "Sync SIMASTER UGM",
            startURL: simasterBase.startURL,
            allowedHosts: simasterBase.allowedHosts,
            userScripts: simasterBase.userScripts,
            messageHandlerName: simasterBase.messageHandlerName,
            cookiesTargetURL: simasterBase.cookiesTargetURL,
            cookieNamesToCapture: simasterBase.cookieNamesToCapture,
            completionHostSuffixes: simasterBase.completionHostSuffixes,
            requiredPayloadKeys: simasterBase.requiredPayloadKeys,
            capturePageHTMLOnCompletion: true,
            notFoundFallbackURL: SimasterUGMProvider.portalEntrypointURL,
            timeout: 300
        )

        let allowedHosts = simasterBase.allowedHosts
            .union(MoodleDashboardAJAXSource.elokUGM.ssoAllowedHosts)
            .union(ugmSSOHosts)
        let simasterWithSSO = simasterStep.addingUserScripts([
            EphemeralUserScript(source: ssoAutoContinueScript(portalHosts: ["simaster.ugm.ac.id"]), injectionTime: .atDocumentEnd)
        ])
        let sequence = EphemeralWebSequenceRequest(
            windowTitle: "Login via SSO UGM",
            allowedHosts: allowedHosts,
            steps: [elokStep, simasterWithSSO],
            totalTimeout: 900
        )
        return UnifiedCampusSyncPlan(
            options: options,
            stepIDs: [.elokLMS, .simasterSchedule],
            sequenceRequest: sequence
        )
    }

    private static func buildITBPlan(options: UnifiedCampusSyncOptions) -> UnifiedCampusSyncPlan {
        let sixBase = SixITBScheduleProvider.makeSignInRequest()
        let sixStep = EphemeralWebSyncStep(
            id: UnifiedSyncServiceStepID.sixSchedule.rawValue,
            title: "Login via INA / MS365 ITB · SIX",
            startURL: sixBase.startURL,
            allowedHosts: sixBase.allowedHosts,
            cookiesTargetURL: sixBase.cookiesTargetURL,
            cookieNamesToCapture: sixBase.cookieNamesToCapture,
            completionHostSuffixes: sixBase.completionHostSuffixes,
            timeout: 240
        )

        let edunexBase = EdunexITBProvider.makeSignInRequest()
        let edunexStep = EphemeralWebSyncStep(
            id: UnifiedSyncServiceStepID.edunexLMS.rawValue,
            title: "Sync Edunex ITB",
            startURL: edunexBase.startURL,
            allowedHosts: edunexBase.allowedHosts,
            userScripts: edunexBase.userScripts,
            localStorageKey: edunexBase.localStorageKey,
            completionHostSuffixes: edunexBase.completionHostSuffixes,
            timeout: 180
        )

        var steps: [EphemeralWebSyncStep] = [sixStep, edunexStep]
        var stepIDs: [UnifiedSyncServiceStepID] = [.sixSchedule, .edunexLMS]
        var allowedHosts = sixBase.allowedHosts.union(edunexBase.allowedHosts).union(itbEntraSSOHosts)

        if options.includeITBTeams {
            let teamsBase = TeamsAssignmentsProvider.makeSyncRequest()
            let teamsStep = EphemeralWebSyncStep(
                id: UnifiedSyncServiceStepID.teamsLMS.rawValue,
                title: "Sync Microsoft Teams Assignments",
                startURL: teamsBase.startURL,
                allowedHosts: teamsBase.allowedHosts,
                userScripts: teamsBase.userScripts,
                completionHostSuffixes: teamsBase.completionHostSuffixes,
                requiredPayloadKeys: teamsBase.requiredPayloadKeys,
                timeout: 180
            )
            steps.append(teamsStep)
            stepIDs.append(.teamsLMS)
            allowedHosts.formUnion(teamsBase.allowedHosts)
        }

        let sequence = EphemeralWebSequenceRequest(
            windowTitle: "Login via INA / MS365 ITB",
            allowedHosts: allowedHosts,
            steps: steps,
            totalTimeout: 360
        )
        return UnifiedCampusSyncPlan(options: options, stepIDs: stepIDs, sequenceRequest: sequence)
    }

    private static func makeMoodleStep(
        id: UnifiedSyncServiceStepID,
        source: MoodleDashboardAJAXSource,
        title: String,
        startURLOverride: URL? = nil,
        timeout: TimeInterval = 180
    ) -> EphemeralWebSyncStep {
        let ajaxScript = MoodleDashboardAJAXHelper.makeDashboardAJAXScript(allowedHosts: [source.host])
        return EphemeralWebSyncStep(
            id: id.rawValue,
            title: title,
            startURL: startURLOverride ?? source.dashboardURL,
            allowedHosts: source.ssoAllowedHosts,
            userScripts: [
                EphemeralUserScript(source: ajaxScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true),
                EphemeralUserScript(source: ssoAutoContinueScript(portalHosts: [source.host]), injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            ],
            cookiesTargetURL: source.baseURL,
            completionHostSuffixes: [source.host],
            requiredPayloadKeys: [MoodleDashboardAJAXHelper.ajaxPayloadKey],
            capturePageHTMLOnCompletion: true,
            postLoadJavaScript: ajaxScript,
            timeout: timeout
        )
    }

    // MARK: - Unified 1-Door Execution

    @discardableResult
    public func sync(
        options: UnifiedCampusSyncOptions,
        scheduleProvider: (any ScheduleProvider)? = nil,
        uiLMSProvider: UIAggregatedLMSProvider? = nil,
        moodleLMSProvider: MoodleLMSProvider? = nil,
        itbLMSProvider: ITBAggregatedLMSProvider? = nil,
        now: Date = Date()
    ) async throws -> UnifiedCampusSyncReport {
        if let running = inFlight {
            coalescedCallCount += 1
            EphemeralWebSyncEngine.log.info("unified sync: coalesced into the running session")
            return try await running.value
        }

        let task = Task<UnifiedCampusSyncReport, Error> { @MainActor [weak self] in
            guard let self else { throw EphemeralWebSyncError.cancelled }
            return try await self.performSync(
                options: options,
                scheduleProvider: scheduleProvider,
                uiLMSProvider: uiLMSProvider,
                moodleLMSProvider: moodleLMSProvider,
                itbLMSProvider: itbLMSProvider,
                now: now
            )
        }
        inFlight = task
        isSyncing = true
        lastError = nil
        do {
            let report = try await task.value
            release(task)
            return report
        } catch {
            release(task)
            throw error
        }
    }

    private func release(_ task: Task<UnifiedCampusSyncReport, Error>) {
        guard inFlight == task else { return }
        inFlight = nil
        isSyncing = false
    }

    private func performSync(
        options: UnifiedCampusSyncOptions,
        scheduleProvider: (any ScheduleProvider)?,
        uiLMSProvider: UIAggregatedLMSProvider?,
        moodleLMSProvider: MoodleLMSProvider?,
        itbLMSProvider: ITBAggregatedLMSProvider?,
        now: Date
    ) async throws -> UnifiedCampusSyncReport {
        let plan = Self.buildPlan(options: options)

        do {
            let sequenceResult = try await sequenceEngine.runSequence(plan.sequenceRequest)
            let outcomesByID = Dictionary(
                uniqueKeysWithValues: sequenceResult.stepOutcomes.map { ($0.stepID, $0) }
            )

            var syncedSessions: [ClassSession] = []
            var syncedDeadlines: [AcademicDeadline] = []
            var completedStepIDs: [UnifiedSyncServiceStepID] = []
            var stepErrors: [UnifiedSyncServiceStepID: String] = [:]
            var usedDOMFallback = false
            var extrasPayloads: [CampusExtrasSource: String] = [:]
            var sibangkuSnapshot: SibangkuSnapshot? = nil

            for stepID in plan.stepIDs {
                guard let outcome = outcomesByID[stepID.rawValue] else {
                    stepErrors[stepID] = "Step did not produce a result."
                    continue
                }
                if let errMsg = outcome.errorMessage, outcome.result == nil {
                    stepErrors[stepID] = errMsg
                    if stepID == .simasterSchedule {
                        (scheduleProvider as? SimasterUGMProvider)?.recordSyncFailure(errMsg)
                    }
                    continue
                }
                guard let result = outcome.result else {
                    let msg = "Missing WebView result."
                    stepErrors[stepID] = msg
                    if stepID == .simasterSchedule {
                        (scheduleProvider as? SimasterUGMProvider)?.recordSyncFailure(
                            SimasterUGMProvider.formatSafeError(stage: "sync", reason: msg)
                        )
                    }
                    continue
                }

                switch stepID {
                case .sceleLMS, .emas3LMS, .elokLMS:
                    if let extras = result.interceptedPayloads[CampusExtrasParser.ajaxPayloadKey] {
                        let source: CampusExtrasSource = stepID == .sceleLMS ? .scele : (stepID == .emas3LMS ? .emas3 : .elok)
                        extrasPayloads[source] = extras
                    }
                default:
                    break
                }

                switch stepID {
                case .sibangkuExams:
                    do {
                        guard let raw = SibangkuSync.payload(from: result.interceptedPayloads),
                              let data = raw.data(using: .utf8) else {
                            throw EphemeralWebSyncError.missingExpectedData("SIBANGKU did not return exam seats.")
                        }
                        sibangkuSnapshot = try SibangkuParser.parse(json: data, checkedAt: now)
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .slcmSchedule:
                    do {
                        guard let schedulePayload = result.interceptedPayloads.first(where: {
                            $0.key.localizedCaseInsensitiveContains("schedule")
                        })?.value, let scheduleData = schedulePayload.data(using: .utf8) else {
                            throw SlcmScheduleError.missingSchedulePayload
                        }
                        let classesData = result.interceptedPayloads.first(where: {
                            $0.key.localizedCaseInsensitiveContains("classes")
                        })?.value.data(using: .utf8)
                        let sessions = try SlcmUIProvider.parseSchedule(scheduleData: scheduleData, classesData: classesData)
                        syncedSessions = sessions
                        if let slcm = scheduleProvider as? SlcmUIProvider {
                            slcm.applySyncedSessions(sessions, cookies: result.cookies, accountLabel: "SSO UI", syncedAt: now)
                        } else {
                            scheduleCache.save(ScheduleCachePayload(
                                campusID: "ui",
                                providerName: "SLCM",
                                accountLabel: "SSO UI",
                                sessions: sessions,
                                syncedAt: now
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .sceleLMS:
                    do {
                        let parsed = try MoodleDashboardAJAXHelper.parseDashboardCapture(
                            ajaxPayloads: Array(result.interceptedPayloads.values),
                            fallbackHTML: result.pageHTML,
                            campus: .ui,
                            baseURL: MoodleDashboardAJAXSource.sceleUI.baseURL,
                            idPrefix: "",
                            now: now
                        )
                        usedDOMFallback = usedDOMFallback || parsed.usedDOMFallback
                        let displayName = MoodleDashboardAJAXHelper.extractDisplayName(from: result.pageHTML)
                        let label = displayName ?? "SSO UI"
                        syncedDeadlines.append(contentsOf: parsed.deadlines)
                        if let scele = uiLMSProvider?.scele {
                            scele.applyEphemeralSSOSync(
                                deadlines: parsed.deadlines,
                                accountLabel: label,
                                fullName: displayName,
                                syncedAt: now
                            )
                        } else {
                            lmsCache.save(LMSCachePayload(
                                campus: .ui,
                                accountLabel: label,
                                fullName: displayName,
                                deadlines: parsed.deadlines,
                                syncedAt: now,
                                isEphemeralSSOSync: true
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .emas3LMS:
                    do {
                        let parsed = try MoodleDashboardAJAXHelper.parseDashboardCapture(
                            ajaxPayloads: Array(result.interceptedPayloads.values),
                            fallbackHTML: result.pageHTML,
                            campus: .ui,
                            baseURL: MoodleDashboardAJAXSource.emas3UI.baseURL,
                            idPrefix: Emas3UIProvider.deadlineIDPrefix,
                            now: now
                        )
                        usedDOMFallback = usedDOMFallback || parsed.usedDOMFallback
                        let displayName = MoodleDashboardAJAXHelper.extractDisplayName(from: result.pageHTML)
                        let label = displayName ?? "SSO UI"
                        syncedDeadlines.append(contentsOf: parsed.deadlines)
                        if let emas3 = uiLMSProvider?.emas3 {
                            emas3.applyEphemeralSSOSync(
                                deadlines: parsed.deadlines,
                                accountLabel: label,
                                fullName: displayName,
                                syncedAt: now
                            )
                        } else {
                            emas3Cache.save(Emas3CachePayload(
                                sourceID: Emas3UIProvider.keychainNamespace,
                                accountLabel: label,
                                fullName: displayName,
                                authMode: .ephemeralWebView,
                                deadlines: parsed.deadlines,
                                syncedAt: now
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .simasterSchedule:
                    do {
                        let contentPayload = result.interceptedPayloads.first(where: {
                            $0.key.localizedCaseInsensitiveContains("mhs_jadwal_kuliah/content")
                        })
                        let usedContentEndpoint = contentPayload != nil
                        let contentHTML = contentPayload?.value ?? result.pageHTML
                        guard let html = contentHTML else {
                            throw SimasterScheduleError.missingScheduleHTML
                        }
                        try SimasterUGMProvider.validateSchedulePayloadHTML(
                            html,
                            url: result.finalURL,
                            httpStatus: result.lastHTTPStatusCode
                        )
                        let parsed = SimasterUGMProvider.parseScheduleHTMLWithDiagnostics(
                            html,
                            usedContentEndpoint: usedContentEndpoint
                        )
                        let sessions = parsed.sessions
                        syncedSessions = sessions
                        if let simaster = scheduleProvider as? SimasterUGMProvider {
                            simaster.applySyncedSessions(
                                sessions,
                                cookies: result.cookies,
                                accountLabel: "SSO UGM",
                                syncedAt: now,
                                diagnostics: parsed.diagnostics
                            )
                        } else {
                            scheduleCache.save(ScheduleCachePayload(
                                campusID: "ugm",
                                providerName: "SIMASTER",
                                accountLabel: "SSO UGM",
                                sessions: sessions,
                                syncedAt: now,
                                diagnostics: parsed.diagnostics
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        let safeDiagnostic: String
                        if case SimasterScheduleError.unauthenticatedPage(let diag) = error {
                            safeDiagnostic = diag
                        } else {
                            safeDiagnostic = SimasterUGMProvider.formatSafeError(
                                stage: "parse",
                                httpStatus: result.lastHTTPStatusCode,
                                url: result.finalURL,
                                reason: error.localizedDescription
                            )
                        }
                        stepErrors[stepID] = safeDiagnostic
                        (scheduleProvider as? SimasterUGMProvider)?.recordSyncFailure(safeDiagnostic)
                    }

                case .elokLMS:
                    do {
                        let parsed = try MoodleDashboardAJAXHelper.parseDashboardCapture(
                            ajaxPayloads: Array(result.interceptedPayloads.values),
                            fallbackHTML: result.pageHTML,
                            campus: .ugm,
                            baseURL: MoodleDashboardAJAXSource.elokUGM.baseURL,
                            idPrefix: "",
                            now: now
                        )
                        usedDOMFallback = usedDOMFallback || parsed.usedDOMFallback
                        let displayName = MoodleDashboardAJAXHelper.extractDisplayName(from: result.pageHTML)
                        let label = displayName ?? "SSO UGM"
                        syncedDeadlines.append(contentsOf: parsed.deadlines)
                        if let elok = moodleLMSProvider {
                            elok.applyEphemeralSSOSync(
                                deadlines: parsed.deadlines,
                                accountLabel: label,
                                fullName: displayName,
                                syncedAt: now
                            )
                        } else {
                            lmsCache.save(LMSCachePayload(
                                campus: .ugm,
                                accountLabel: label,
                                fullName: displayName,
                                deadlines: parsed.deadlines,
                                syncedAt: now,
                                isEphemeralSSOSync: true
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .sixSchedule:
                    do {
                        guard let cookie = result.cookies.first(where: {
                            $0.name == "khongguan" && SixITBScheduleProvider.isValidCookieValue($0.value)
                        }) else {
                            throw SixScheduleError.missingSessionCookie
                        }
                        if let six = scheduleProvider as? SixITBScheduleProvider {
                            let sessions = try await six.applyCapturedSessionCookie(cookie.value)
                            syncedSessions = sessions
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .edunexLMS:
                    do {
                        guard let authRaw = result.localStorageValue else {
                            throw EdunexClientError.missingAccessToken
                        }
                        let token = try EdunexRESTClient.extractAccessToken(fromLocalStorageAuthJSON: authRaw)
                        if let edunex = itbLMSProvider?.edunex {
                            try await edunex.connectWithAccessToken(token)
                            syncedDeadlines.append(contentsOf: edunex.deadlines)
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }

                case .teamsLMS:
                    do {
                        let payloads = result.interceptedPayloads.filter {
                            $0.key.localizedCaseInsensitiveContains("assignment")
                        }.map(\.value)
                        guard !payloads.isEmpty else {
                            throw TeamsAssignmentsError.missingAssignmentsPayload
                        }
                        var merged: [String: AcademicDeadline] = [:]
                        for raw in payloads {
                            guard let data = raw.data(using: .utf8),
                                  let parsed = try? TeamsAssignmentsProvider.parseAssignmentsJSON(data, campus: .itb) else {
                                continue
                            }
                            for item in parsed {
                                merged[item.id] = item
                            }
                        }
                        let sorted = merged.values.sorted { lhs, rhs in
                            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
                            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                            return lhs.title < rhs.title
                        }
                        syncedDeadlines.append(contentsOf: sorted)
                        if let teams = itbLMSProvider?.teams {
                            teams.applySyncedDeadlines(sorted, accountLabel: "Teams INA", syncedAt: now)
                        } else {
                            itbCache.save(ITBLMSCachePayload(
                                sourceID: TeamsAssignmentsProvider.cacheSourceID,
                                accountLabel: "Teams INA",
                                fullName: nil,
                                deadlines: sorted,
                                syncedAt: now
                            ))
                        }
                        completedStepIDs.append(stepID)
                    } catch {
                        stepErrors[stepID] = error.localizedDescription
                    }
                }
            }

            uiLMSProvider?.recomputeAggregatedDeadlines()
            itbLMSProvider?.recomputeAggregatedDeadlines()

            let report = UnifiedCampusSyncReport(
                campus: options.campus,
                syncedSessions: syncedSessions,
                syncedDeadlines: syncedDeadlines,
                completedStepIDs: completedStepIDs,
                stepErrors: stepErrors,
                usedMoodleDOMFallback: usedDOMFallback,
                syncedAt: now,
                campusExtrasPayloads: extrasPayloads,
                sibangkuSnapshot: sibangkuSnapshot
            )
            lastReport = report
            if !stepErrors.isEmpty {
                let summary = plan.stepIDs.compactMap { stepID -> String? in
                    guard let msg = stepErrors[stepID] else { return nil }
                    return "\(stepID.displayName): \(msg)"
                }.joined(separator: " | ")
                lastError = summary.isEmpty ? stepErrors.values.joined(separator: " | ") : summary
            } else {
                lastError = nil
            }
            return report
        } catch {
            // A user-closed window is not an error worth a red banner.
            lastError = (error as? EphemeralWebSyncError) == .cancelled ? nil : error.localizedDescription
            throw error
        }
    }
}

extension EphemeralWebSyncStep {
    func addingUserScripts(_ extra: [EphemeralUserScript]) -> EphemeralWebSyncStep {
        EphemeralWebSyncStep(
            id: id, title: title, startURL: startURL, allowedHosts: allowedHosts,
            userScripts: userScripts + extra, messageHandlerName: messageHandlerName,
            cookiesTargetURL: cookiesTargetURL, cookieNamesToCapture: cookieNamesToCapture,
            localStorageKey: localStorageKey, completionHostSuffixes: completionHostSuffixes,
            requiredPayloadKeys: requiredPayloadKeys, capturePageHTMLOnCompletion: capturePageHTMLOnCompletion,
            postLoadJavaScript: postLoadJavaScript, notFoundFallbackURL: notFoundFallbackURL, timeout: timeout
        )
    }
}
