import Foundation
import Observation

public enum SimasterScheduleError: LocalizedError, Equatable, Sendable {
    case missingScheduleHTML
    case emptySchedule
    case notFoundPage
    case unauthenticatedPage(String)

    public var errorDescription: String? {
        switch self {
        case .missingScheduleHTML:
            return "SIMASTER schedule content was not captured during WebView sync."
        case .emptySchedule:
            return "No class schedule rows were found on the SIMASTER schedule page."
        case .notFoundPage:
            return "SIMASTER returned a 404 Not Found page."
        case .unauthenticatedPage(let diagnostic):
            return diagnostic
        }
    }
}

public enum SimasterPageAuthState: Equatable, Sendable {
    case notFound
    case waitingForAuthOrVerification(reason: String)
    case authenticatedDashboard
    case authenticatedSchedulePage
}

private struct SimasterStoredSession: Codable, Sendable {
    let accountLabel: String
    let cookies: [CapturedCookie]
    let savedAt: Date
}

/// Universitas Gadjah Mada SIMASTER schedule provider (Phase 2B).
/// Uses verified endpoints:
/// - Portal entrypoint: `https://simaster.ugm.ac.id/` (lets official SSO redirect/session cookie run cleanly)
/// - Schedule page: `https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/`
/// - Schedule content partial: `https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/content/`
@MainActor
@Observable
public final class SimasterUGMProvider: ScheduleProvider, CampusIdentifiable {
    public static let portalEntrypointURL = URL(string: "https://simaster.ugm.ac.id/")!
    public static let casEntrypointURL = portalEntrypointURL
    public static let schedulePageURL = URL(string: "https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/")!
    public static let scheduleContentPath = "/akademik/mhs_jadwal_kuliah/content/"
    public static let keychainService = "com.lumilite.schedule.ugm.simaster"
    public static let keychainAccount = "session"

    public let campus: CampusProfile = .ugm
    public let campusID: String = "ugm"
    public var providerName: String { "SIMASTER" }

    public private(set) var connectionState: CampusConnectionState = .disconnected
    public private(set) var cachedSessions: [ClassSession] = []
    public private(set) var elearningDeadlines: [AcademicDeadline] = []
    public private(set) var lastSyncedAt: Date? = nil
    public private(set) var lastParseDiagnostics: ScheduleParseDiagnostics? = nil
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String? = nil

    public var activeSemesterLabel: String? {
        lastParseDiagnostics?.semesterLabel
    }

    private let syncEngine: any EphemeralWebSyncRunning
    private let credentialStore: any ScheduleCredentialStore
    private let cache: ScheduleOfflineCache

    private let credentialRestore: CampusCredentialRestore
    /// Background Keychain read started by `init` (`.background` only); tests await it.
    public private(set) var credentialRestoreTask: Task<Void, Never>?
    public func waitForCredentialRestore() async { await credentialRestoreTask?.value }

    public init(
        syncEngine: (any EphemeralWebSyncRunning)? = nil,
        credentialStore: any ScheduleCredentialStore = KeychainScheduleCredentialStore(),
        cache: ScheduleOfflineCache = ScheduleOfflineCache(),
        credentialRestore: CampusCredentialRestore = .immediate
    ) {
        self.syncEngine = syncEngine ?? EphemeralWebSyncEngine()
        self.credentialStore = credentialStore
        self.cache = cache
        self.credentialRestore = credentialRestore
        restoreOfflineState()
    }

    public static func isNotFoundPageHTML(_ html: String) -> Bool {
        let stripped = CampusIDResolver.stripHTMLTags(html)
        if EphemeralWebSyncEngine.isNotFoundPage(title: "", bodyText: stripped) {
            return true
        }
        let lower = html.lowercased()
        if lower.contains("ugmfw") && lower.contains("not found") {
            return true
        }
        if lower.contains("404") && lower.contains("not found") {
            return true
        }
        return lower.contains("halaman tidak ditemukan")
    }

    public static func formatSafeError(
        stage: String,
        httpStatus: Int? = nil,
        url: URL? = nil,
        reason: String
    ) -> String {
        EphemeralWebSyncEngine.formatSafeDiagnostic(
            stage: "SIMASTER/\(stage)",
            httpStatus: httpStatus,
            url: url,
            reason: reason
        )
    }

    public static func hasLoginOrVerificationChallenge(path: String, html: String) -> Bool {
        let lowerPath = path.lowercased()
        let challengePaths = ["/login", "/signin", "/auth", "/logout", "/signout", "/verif", "/otp", "/2fa", "/captcha", "/ftpass", "/registrasi"]
        if challengePaths.contains(where: { lowerPath.contains($0) }) {
            return true
        }

        let lowerHTML = html.lowercased()
        let challengeMarkers = [
            "type=\"password\"", "type='password'",
            "id=\"captcha\"", "id='captcha'",
            "name=\"captcha\"", "name='captcha'",
            "captchaview",
            "signin_proses",
            "masuk dengan ugm id",
            "autocomplete=\"one-time-code\"", "autocomplete='one-time-code'",
            "inputmode=\"numeric\"", "inputmode='numeric'",
            "kode verifikasi", "masukkan angka", "masukkan kode"
        ]
        if challengeMarkers.contains(where: { lowerHTML.contains($0) }) {
            return true
        }

        if let challengeInputRegex = try? NSRegularExpression(
            pattern: #"<input\b[^>]*(?:id|name|placeholder)=["'][^"']*(?:captcha|otp|verif|pin|kode|2fa|mfa|challenge)[^"']*["'][^>]*>"#,
            options: [.caseInsensitive]
        ) {
            let nsHTML = html as NSString
            if challengeInputRegex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)) != nil {
                return true
            }
        }

        return false
    }

    public static func hasPositiveAuthenticatedProof(html: String) -> Bool {
        let lowerHTML = html.lowercased()
        let positiveMarkers = [
            "signout_proses",
            "/ugmfw/signin/signout",
            "id=\"px-demo-nav\"",
            "class=\"px-nav-content\"",
            "id=\"user_tipe_nomor\"",
            "id=\"subcontent-element\"",
            "/akademik/mhs_jadwal_kuliah",
            "/portal/beranda",
            "name=\"sesiid\"",
            "name='sesiid'",
            "id=\"sesiid\"",
            "id='sesiid'",
            "id=\"content-detail\""
        ]
        return positiveMarkers.contains(where: { lowerHTML.contains($0) })
    }

    public static func classifyPageAuthState(url: URL?, title: String, html: String) -> SimasterPageAuthState {
        guard let host = url?.host?.lowercased(),
              host == "simaster.ugm.ac.id" || host.hasSuffix(".simaster.ugm.ac.id") else {
            return .waitingForAuthOrVerification(reason: "sso-host")
        }

        if isNotFoundPageHTML(html) || EphemeralWebSyncEngine.isNotFoundPage(
            title: title,
            bodyText: CampusIDResolver.stripHTMLTags(html),
            url: url
        ) {
            return .notFound
        }

        let path = url?.path ?? "/"
        if hasLoginOrVerificationChallenge(path: path, html: html) {
            return .waitingForAuthOrVerification(reason: "auth-or-verification")
        }

        guard hasPositiveAuthenticatedProof(html: html) else {
            return .waitingForAuthOrVerification(reason: "awaiting-dashboard-proof")
        }

        if path.lowercased().contains("/akademik/mhs_jadwal_kuliah") {
            return .authenticatedSchedulePage
        }
        return .authenticatedDashboard
    }

    public static func validateSchedulePayloadHTML(
        _ html: String,
        url: URL? = nil,
        httpStatus: Int? = nil
    ) throws {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SimasterScheduleError.missingScheduleHTML
        }
        if isNotFoundPageHTML(trimmed) {
            throw SimasterScheduleError.notFoundPage
        }
        let path = url?.path ?? "/akademik/mhs_jadwal_kuliah/"
        if hasLoginOrVerificationChallenge(path: path, html: trimmed) {
            throw SimasterScheduleError.unauthenticatedPage(
                formatSafeError(
                    stage: "extract",
                    httpStatus: httpStatus,
                    url: url,
                    reason: "Page still requires SIMASTER login or verification"
                )
            )
        }
    }

    public static func navigationAndRecoveryScript() -> String {
        """
        (function() {
          try {
            var __host = (location.hostname || '').toLowerCase().replace(/\\.$/, '');
            if (__host !== 'simaster.ugm.ac.id' && !__host.endsWith('.simaster.ugm.ac.id')) return;
            var path = (location.pathname || '/').toLowerCase();
            var title = (document.title || '').toLowerCase();
            var bodyText = (document.body && document.body.innerText ? document.body.innerText.slice(0, 1200) : '').toLowerCase();
            var combined = title + ' ' + bodyText;

            var is404 = (combined.indexOf('ugmfw') !== -1 && combined.indexOf('not found') !== -1) ||
              (combined.indexOf('404') !== -1 && combined.indexOf('not found') !== -1) ||
              combined.indexOf('halaman tidak ditemukan') !== -1;

            if (is404) {
              var count = Number(sessionStorage.getItem('__lumiSimaster404Count') || '0');
              if (count < 2 && path !== '/') {
                sessionStorage.setItem('__lumiSimaster404Count', String(count + 1));
                window.location.replace('https://simaster.ugm.ac.id/');
              }
              return;
            }

            function hasAuthOrVerificationChallenge() {
              var authPaths = ['/login', '/signin', '/auth', '/logout', '/signout', '/verif', '/otp', '/2fa', '/captcha', '/ftpass', '/registrasi'];
              for (var i = 0; i < authPaths.length; i++) {
                if (path.indexOf(authPaths[i]) !== -1) return true;
              }
              if (document.querySelector('input[type="password"], img#captchaView, input#captcha, img[src*="captcha" i], input[autocomplete="one-time-code"], a[href*="signin_proses"]')) {
                return true;
              }
              var inputs = document.querySelectorAll('input');
              for (var j = 0; j < inputs.length; j++) {
                var inp = inputs[j];
                var meta = ((inp.id || '') + ' ' + (inp.name || '') + ' ' + (inp.placeholder || '')).toLowerCase();
                if (/(captcha|otp|verif|pin|kode|2fa|mfa|challenge)/.test(meta)) return true;
                if ((inp.getAttribute('inputmode') || '').toLowerCase() === 'numeric') return true;
              }
              if (bodyText.indexOf('masuk dengan ugm id') !== -1 || bodyText.indexOf('kode verifikasi') !== -1) {
                return true;
              }
              return false;
            }

            function hasPositiveAuthProof() {
              return Boolean(
                document.querySelector(
                  'a[href*="signout_proses"], a[href*="signout"], a[href*="logout"], #px-demo-nav, .px-nav-content, #user_tipe_nomor, #subcontent-element, a[href*="/akademik/mhs_jadwal_kuliah"], a[href*="/portal/beranda"], select#sesiId, select[name="sesiId"], #content-detail'
                )
              );
            }

            if (hasAuthOrVerificationChallenge() || !hasPositiveAuthProof()) {
              return;
            }

            var isSchedulePage = path.indexOf('/akademik/mhs_jadwal_kuliah') !== -1;
            if (!isSchedulePage) {
              var navCount = Number(sessionStorage.getItem('__lumiSimasterJadwalNav') || '0');
              if (navCount < 2) {
                sessionStorage.setItem('__lumiSimasterJadwalNav', String(navCount + 1));
                window.location.assign('https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/');
              }
              return;
            }

            if (window.__lumiSimasterExtractionStarted) return;
            window.__lumiSimasterExtractionStarted = true;

            function escapeAttr(s) {
              return String(s || '').replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
            }

            function resolveSemesterInfo() {
              var sel = document.querySelector('select[name="sesiId"], select#sesiId, select[name="sesi_id"], select[name="semester"]');
              if (!sel) return { value: '', label: '' };
              var val = sel.value ? String(sel.value).trim() : '';
              var label = '';
              if (sel.selectedIndex >= 0 && sel.options && sel.options[sel.selectedIndex]) {
                label = (sel.options[sel.selectedIndex].text || '').trim();
              }
              if (!val && sel.options) {
                for (var i = 0; i < sel.options.length; i++) {
                  var optVal = (sel.options[i].value || '').trim();
                  if (optVal && optVal !== '0') {
                    val = optVal;
                    if (!label) label = (sel.options[i].text || '').trim();
                    break;
                  }
                }
              }
              return { value: val, label: label };
            }

            function hasValidScheduleRows(root) {
              if (!root) return false;
              var rows = root.querySelectorAll('table tbody tr, table tr');
              for (var i = 0; i < rows.length; i++) {
                var r = rows[i];
                if (r.querySelector('td.dataTables_empty, .dataTables_empty')) continue;
                var cells = r.querySelectorAll('td');
                if (!cells || cells.length < 2) continue;
                var rowText = (r.innerText || '').trim().toLowerCase();
                if (!rowText) continue;
                if (rowText.indexOf('memuat') !== -1 || rowText.indexOf('loading') !== -1 || rowText.indexOf('sedang memproses') !== -1) continue;
                return true;
              }
              return false;
            }

            function hasExplicitEmptyMessage(root) {
              if (!root) return false;
              var txt = (root.innerText || '').trim().toLowerCase();
              if (!txt) return false;
              return txt.indexOf('tidak ada jadwal') !== -1 ||
                txt.indexOf('data tidak ditemukan') !== -1 ||
                txt.indexOf('belum ada jadwal') !== -1 ||
                txt.indexOf('tidak ditemukan data') !== -1 ||
                txt.indexOf('no matching records') !== -1 ||
                txt.indexOf('no data available') !== -1;
            }

            function publishSchedule(html, sourcePath) {
              if (window.__lumiSimasterPublished) return;
              if (!html || typeof html !== 'string' || html.length < 10) return;
              var lower = html.toLowerCase();
              if (lower.indexOf('signin_proses') !== -1 || lower.indexOf('captchaview') !== -1 || (lower.indexOf('ugmfw') !== -1 && lower.indexOf('not found') !== -1)) {
                return;
              }
              var sem = resolveSemesterInfo();
              var metaPrefix = sem.label ? ('<meta name="lumi-semester" content="' + escapeAttr(sem.label) + '">') : '';
              var enrichedHTML = metaPrefix + html;
              window.__lumiSimasterPublished = true;
              try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['lumiSync']) {
                  window.webkit.messageHandlers['lumiSync'].postMessage({
                    kind: 'html',
                    key: '/akademik/mhs_jadwal_kuliah',
                    url: location.href,
                    body: enrichedHTML
                  });
                  window.webkit.messageHandlers['lumiSync'].postMessage({
                    kind: 'intercept',
                    key: '/akademik/mhs_jadwal_kuliah/content/',
                    url: sourcePath || '/akademik/mhs_jadwal_kuliah/content/',
                    body: enrichedHTML
                  });
                }
              } catch (_) {}
            }

            var attempts = 0;
            function pollScheduleSettle() {
              if (window.__lumiSimasterPublished) return;
              attempts += 1;

              var busy = document.querySelector('.busy-indicator, .loading, #loading, .pace-active, .dataTables_processing, .spinner-border');
              var isBusy = busy && window.getComputedStyle(busy).display !== 'none' && window.getComputedStyle(busy).visibility !== 'hidden';
              var detail = document.querySelector('#content-detail');
              var readyInDetail = detail ? (hasValidScheduleRows(detail) || (attempts >= 4 && hasExplicitEmptyMessage(detail))) : hasValidScheduleRows(document);

              if (!isBusy && readyInDetail) {
                publishSchedule(detail ? detail.outerHTML : (document.documentElement ? document.documentElement.outerHTML : ''), location.pathname);
                return;
              }

              if (attempts < 16) {
                setTimeout(pollScheduleSettle, 450);
                return;
              }

              var sem = resolveSemesterInfo();
              var sesiVal = sem.value;
              var candidates = [];
              if (sesiVal) {
                candidates.push({ url: '/akademik/mhs_jadwal_kuliah/content/' + encodeURIComponent(sesiVal), method: 'GET' });
                candidates.push({ url: '/akademik/mhs_jadwal_kuliah/content/?sesiId=' + encodeURIComponent(sesiVal), method: 'GET' });
              }
              var form = document.querySelector('form[action*="mhs_jadwal_kuliah"]');
              if (form) {
                var params = new URLSearchParams();
                var fields = form.querySelectorAll('input[name], select[name]');
                for (var f = 0; f < fields.length; f++) {
                  var el = fields[f];
                  if (el.name && el.value !== undefined) params.set(el.name, el.value);
                }
                if (sesiVal && !params.get('sesiId')) params.set('sesiId', sesiVal);
                var actionUrl = form.getAttribute('action') || '/akademik/mhs_jadwal_kuliah/content/';
                candidates.push({ url: actionUrl, method: 'POST', body: params.toString() });
              }
              candidates.push({ url: '/akademik/mhs_jadwal_kuliah/content/', method: 'GET' });

              function tryNext(idx) {
                if (window.__lumiSimasterPublished) return;
                if (idx >= candidates.length) {
                  var fallbackHTML = (detail && (detail.querySelector('table') || (detail.innerText || '').trim().length > 0))
                    ? detail.outerHTML
                    : (document.documentElement ? document.documentElement.outerHTML : '');
                  publishSchedule(fallbackHTML, location.pathname);
                  return;
                }
                var c = candidates[idx];
                var opts = { method: c.method, credentials: 'same-origin' };
                if (c.method === 'POST') {
                  opts.headers = { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' };
                  opts.body = c.body || '';
                }
                fetch(c.url, opts)
                  .then(function(res) { return res.ok ? res.text() : ''; })
                  .then(function(txt) {
                    var trimmed = (txt || '').trim();
                    if (trimmed.length > 40 && trimmed.toLowerCase().indexOf('signin_proses') === -1 && trimmed.toLowerCase().indexOf('ugmfw') === -1) {
                      if (trimmed.toLowerCase().indexOf('<tr') !== -1 || idx === candidates.length - 1) {
                        publishSchedule(trimmed, c.url);
                        return;
                      }
                    }
                    tryNext(idx + 1);
                  })
                  .catch(function() { tryNext(idx + 1); });
              }

              tryNext(0);
            }

            setTimeout(pollScheduleSettle, 350);
          } catch (_) {}
        })();
        """
    }

    public static func makeSyncRequest() -> EphemeralWebSyncRequest {
        let interceptor = EphemeralWebSyncEngine.fetchXHRInterceptorScript(
            urlPatterns: [
                #"\/akademik\/mhs_jadwal_kuliah\/content\/?"#,
                #"\/elearning\/.*tugas"#
            ],
            allowedHosts: ["simaster.ugm.ac.id"]
        )
        let recoveryScript = navigationAndRecoveryScript()
        return EphemeralWebSyncRequest(
            title: "Sync SIMASTER Schedule (SSO UGM)",
            startURL: portalEntrypointURL,
            allowedHosts: ["simaster.ugm.ac.id", "oauth.simaster.ugm.ac.id", "sso.ugm.ac.id"],
            userScripts: [
                EphemeralUserScript(source: interceptor, injectionTime: .atDocumentStart, forMainFrameOnly: true),
                EphemeralUserScript(source: recoveryScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            ],
            cookiesTargetURL: portalEntrypointURL,
            completionHostSuffixes: ["simaster.ugm.ac.id"],
            requiredPayloadKeys: ["mhs_jadwal_kuliah/content"],
            capturePageHTMLOnCompletion: true,
            notFoundFallbackURL: portalEntrypointURL,
            timeout: 300
        )
    }

    // MARK: - ScheduleProvider

    public func connect() async throws {
        _ = try await fetchWeeklySchedule()
    }

    public func disconnect() async {
        syncEngine.cancel()
        try? credentialStore.delete(service: Self.keychainService, account: Self.keychainAccount)
        cache.clear(for: campusID)
        cachedSessions = []
        elearningDeadlines = []
        lastSyncedAt = nil
        lastParseDiagnostics = nil
        lastError = nil
        connectionState = .disconnected
    }

    public func fetchWeeklySchedule() async throws -> [ClassSession] {
        isSyncing = true
        connectionState = .connecting
        lastError = nil
        defer { isSyncing = false }

        do {
            let result = try await syncEngine.run(request: Self.makeSyncRequest())

            let contentPayload = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("mhs_jadwal_kuliah/content")
            })
            let usedContentEndpoint = contentPayload != nil
            let contentHTML = contentPayload?.value ?? result.pageHTML

            guard let html = contentHTML else {
                throw SimasterScheduleError.missingScheduleHTML
            }
            try Self.validateSchedulePayloadHTML(
                html,
                url: result.finalURL,
                httpStatus: result.lastHTTPStatusCode
            )

            let parsed = Self.parseScheduleHTMLWithDiagnostics(html, usedContentEndpoint: usedContentEndpoint)
            let sessions = parsed.sessions
            if let elearningHTML = result.interceptedPayloads.first(where: {
                $0.key.localizedCaseInsensitiveContains("elearning")
            })?.value {
                elearningDeadlines = Self.parseELearningTasksHTML(elearningHTML)
            }

            let now = Date()
            let accountLabel = "SSO UGM"

            if !result.cookies.isEmpty,
               let encoded = try? JSONEncoder().encode(
                   SimasterStoredSession(accountLabel: accountLabel, cookies: result.cookies, savedAt: now)
               ) {
                try? credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
            }

            cachedSessions = sessions
            lastSyncedAt = now
            lastParseDiagnostics = parsed.diagnostics
            connectionState = .connected(accountLabel: accountLabel)
            cache.save(
                ScheduleCachePayload(
                    campusID: campusID,
                    providerName: providerName,
                    accountLabel: accountLabel,
                    sessions: sessions,
                    syncedAt: now,
                    diagnostics: parsed.diagnostics
                )
            )
            return sessions
        } catch {
            let safeError: String
            if case SimasterScheduleError.unauthenticatedPage(let diag) = error {
                safeError = diag
            } else {
                safeError = Self.formatSafeError(stage: "sync", reason: error.localizedDescription)
            }
            recordSyncFailure(safeError)
            throw error
        }
    }

    public func recordSyncFailure(_ safeMessage: String) {
        lastError = safeMessage
        connectionState = (lastSyncedAt != nil)
            ? .connected(accountLabel: "SSO UGM (Offline)")
            : .error(safeMessage)
    }

    public func applySyncedSessions(
        _ sessions: [ClassSession],
        cookies: [CapturedCookie] = [],
        accountLabel: String = "SSO UGM",
        syncedAt: Date = Date(),
        diagnostics: ScheduleParseDiagnostics? = nil
    ) {
        if !cookies.isEmpty,
           let encoded = try? JSONEncoder().encode(
               SimasterStoredSession(accountLabel: accountLabel, cookies: cookies, savedAt: syncedAt)
           ) {
            try? credentialStore.save(encoded, service: Self.keychainService, account: Self.keychainAccount)
        }

        cachedSessions = sessions
        lastSyncedAt = syncedAt
        lastParseDiagnostics = diagnostics
        lastError = nil
        connectionState = .connected(accountLabel: accountLabel)
        cache.save(
            ScheduleCachePayload(
                campusID: campusID,
                providerName: providerName,
                accountLabel: accountLabel,
                sessions: sessions,
                syncedAt: syncedAt,
                diagnostics: diagnostics
            )
        )
    }

    // MARK: - Pure HTML Parsers (Unit-Testable)

    /// Parses HTML from `/akademik/mhs_jadwal_kuliah/content/` (supporting both day-header grouped tables
    /// and flat row tables with Indonesian weekday names: Senin..Sabtu/Minggu).
    public static func parseScheduleHTML(_ html: String) -> [ClassSession] {
        parseScheduleHTMLWithDiagnostics(html).sessions
    }

    public static func parseScheduleHTMLWithDiagnostics(
        _ html: String,
        usedContentEndpoint: Bool = true
    ) -> (sessions: [ClassSession], diagnostics: ScheduleParseDiagnostics) {
        var sessions: [ClassSession] = []
        var activeWeekday: Int? = nil

        let tableRegex = try? NSRegularExpression(pattern: #"<table\b"#, options: [.caseInsensitive])
        let trCountRegex = try? NSRegularExpression(pattern: #"<tr\b"#, options: [.caseInsensitive])
        let rowRegex = try? NSRegularExpression(
            pattern: #"<(h[1-6]|tr)\b[^>]*>([\s\S]*?)<\/\1>"#,
            options: [.caseInsensitive]
        )
        let cellRegex = try? NSRegularExpression(
            pattern: #"<(th|td)\b[^>]*>([\s\S]*?)<\/\1>"#,
            options: [.caseInsensitive]
        )
        let timeRangeRegex = try? NSRegularExpression(
            pattern: #"(\d{1,2}[:.]\d{2})(?::\d{2})?\s*(?:-|–|—|s\/d|sd|sampai|to)\s*(\d{1,2}[:.]\d{2})(?::\d{2})?"#,
            options: [.caseInsensitive]
        )
        let courseCodeRegex = try? NSRegularExpression(
            pattern: #"\b([A-Z]{2,5}[- ]?\d{3,5}[A-Z]?)\b"#
        )

        let nsHTML = html as NSString
        let tableCount = tableRegex?.numberOfMatches(in: html, range: NSRange(location: 0, length: nsHTML.length)) ?? 0
        let trCount = trCountRegex?.numberOfMatches(in: html, range: NSRange(location: 0, length: nsHTML.length)) ?? 0
        let semesterLabel = extractSemesterLabel(from: html)

        guard let rowRegex, let cellRegex, let timeRangeRegex else {
            let diag = ScheduleParseDiagnostics(
                tableCount: tableCount,
                rowCount: trCount,
                parsedSessionCount: 0,
                semesterLabel: semesterLabel,
                usedContentEndpoint: usedContentEndpoint
            )
            return ([], diag)
        }
        let matches = rowRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for (rowIdx, match) in matches.enumerated() {
            let tag = nsHTML.substring(with: match.range(at: 1)).lowercased()
            let inner = nsHTML.substring(with: match.range(at: 2))

            if tag.hasPrefix("h") {
                let headingText = CampusIDResolver.stripHTMLTags(inner)
                if let wd = CampusIDResolver.parseIndonesianWeekday(headingText) {
                    activeWeekday = wd
                }
                continue
            }

            let nsInner = inner as NSString
            let cellMatches = cellRegex.matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
            let rawCellStrings = cellMatches.map { nsInner.substring(with: $0.range(at: 2)) }
            let cells = rawCellStrings.map { CampusIDResolver.stripHTMLTags($0) }
            guard !cells.isEmpty else { continue }

            // Check if this row is a pure day section header (e.g. `<th colspan="5">Senin</th>`)
            if cells.count == 1, let wd = CampusIDResolver.parseIndonesianWeekday(cells[0]) {
                activeWeekday = wd
                continue
            }

            // Real SIMASTER 8-column table:
            // [0] No | [1] Kode MK | [2] Nama Mata Kuliah | [3] SKS | [4] Kelas | [5] Pengambilan Ke | [6] Dosen | [7] Jadwal Kuliah
            let rowNumberToken = cells[0].trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n\r"))
            if rawCellStrings.count >= 8,
               Int(rowNumberToken) != nil,
               !cells[2].isEmpty {
                let code = cells[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let rawTitle = cells[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let className = cells[4].trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = (!className.isEmpty && !rawTitle.localizedCaseInsensitiveContains(className))
                    ? "\(rawTitle) (\(className))"
                    : rawTitle
                let lecturer = cells[6].trimmingCharacters(in: .whitespacesAndNewlines)
                let parsedMeetings = Self.parsePackedScheduleCell(
                    rawCellStrings[7],
                    timeRangeRegex: timeRangeRegex
                )
                for (mIdx, meeting) in parsedMeetings.enumerated() {
                    let id = "ugm-simaster-\(meeting.weekday)-\(meeting.start.hour)\(meeting.start.minute)-\(code.isEmpty ? String(rowIdx) : code)-\(mIdx)"
                    sessions.append(
                        ClassSession(
                            id: id,
                            campus: .ugm,
                            courseCode: code,
                            courseName: displayName,
                            weekday: meeting.weekday,
                            startHour: meeting.start.hour,
                            startMinute: meeting.start.minute,
                            endHour: meeting.end.hour,
                            endMinute: meeting.end.minute,
                            location: meeting.location,
                            lecturer: lecturer
                        )
                    )
                }
                if !parsedMeetings.isEmpty {
                    continue
                }
            }

            // Generalized packed-schedule cell scan for 5..9-column SIMASTER variants
            if rawCellStrings.count >= 4 {
                var packedIdx: Int? = nil
                var packedMeetings: [(weekday: Int, start: (hour: Int, minute: Int), end: (hour: Int, minute: Int), location: String)] = []
                for idx in stride(from: rawCellStrings.count - 1, through: 0, by: -1) {
                    let meetings = Self.parsePackedScheduleCell(rawCellStrings[idx], timeRangeRegex: timeRangeRegex)
                    if !meetings.isEmpty {
                        packedIdx = idx
                        packedMeetings = meetings
                        break
                    }
                }
                if let pIdx = packedIdx, !packedMeetings.isEmpty {
                    let remaining = cells.enumerated().compactMap { idx, text -> String? in
                        if idx == pIdx { return nil }
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty { return nil }
                        let numToken = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        if idx == 0 && Int(numToken) != nil { return nil }
                        return trimmed
                    }
                    if !remaining.isEmpty {
                        var courseCode = ""
                        var courseName = remaining[0]
                        if let codeMatch = courseCodeRegex?.firstMatch(in: remaining[0], range: NSRange(location: 0, length: (remaining[0] as NSString).length)),
                           remaining.count >= 2 {
                            courseCode = (remaining[0] as NSString).substring(with: codeMatch.range(at: 1))
                            courseName = remaining[1]
                        }
                        let lecturer = remaining.last != courseName ? (remaining.last ?? "") : ""
                        for (mIdx, meeting) in packedMeetings.enumerated() {
                            let id = "ugm-simaster-\(meeting.weekday)-\(meeting.start.hour)\(meeting.start.minute)-\(courseCode.isEmpty ? String(rowIdx) : courseCode)-\(mIdx)"
                            sessions.append(
                                ClassSession(
                                    id: id,
                                    campus: .ugm,
                                    courseCode: courseCode,
                                    courseName: courseName,
                                    weekday: meeting.weekday,
                                    startHour: meeting.start.hour,
                                    startMinute: meeting.start.minute,
                                    endHour: meeting.end.hour,
                                    endMinute: meeting.end.minute,
                                    location: meeting.location,
                                    lecturer: lecturer
                                )
                            )
                        }
                        continue
                    }
                }
            }

            // Detect day column if present in the row
            var rowWeekday = activeWeekday
            var dayColumnIndex: Int? = nil
            for (idx, cell) in cells.enumerated() {
                if let wd = CampusIDResolver.parseIndonesianWeekday(cell), cell.count <= 16 {
                    rowWeekday = wd
                    activeWeekday = wd
                    dayColumnIndex = idx
                    break
                }
            }

            // Find time range cell (e.g., "07:30 - 09:10" or "08.00-09.40")
            var timeColumnIndex: Int? = nil
            var parsedStart: (hour: Int, minute: Int)? = nil
            var parsedEnd: (hour: Int, minute: Int)? = nil

            for (idx, cell) in cells.enumerated() {
                let nsCell = cell as NSString
                if let tMatch = timeRangeRegex.firstMatch(in: cell, range: NSRange(location: 0, length: nsCell.length)) {
                    let sStr = nsCell.substring(with: tMatch.range(at: 1))
                    let eStr = nsCell.substring(with: tMatch.range(at: 2))
                    if let s = CampusIDResolver.parseTimeToken(sStr),
                       let e = CampusIDResolver.parseTimeToken(eStr) {
                        timeColumnIndex = idx
                        parsedStart = s
                        parsedEnd = e
                        break
                    }
                }
            }

            guard let weekday = rowWeekday,
                  let start = parsedStart,
                  let end = parsedEnd,
                  let tIdx = timeColumnIndex else {
                continue
            }

            // Remaining non-empty cells (excluding day column, time column, and pure row numbers)
            let remaining = cells.enumerated().compactMap { idx, text -> String? in
                if idx == dayColumnIndex || idx == tIdx { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return nil }
                if Int(trimmed) != nil && idx == 0 { return nil } // skip index number column "1", "2", ...
                return trimmed
            }

            guard !remaining.isEmpty else { continue }

            var courseCode = ""
            var courseName = ""
            var location = ""
            var lecturer = ""

            let firstText = remaining[0]
            let nsFirst = firstText as NSString
            if let codeMatch = courseCodeRegex?.firstMatch(in: firstText, range: NSRange(location: 0, length: nsFirst.length)) {
                courseCode = nsFirst.substring(with: codeMatch.range(at: 1))
                let remainderName = firstText
                    .replacingOccurrences(of: courseCode, with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -–|:"))
                if !remainderName.isEmpty {
                    courseName = remainderName
                    if remaining.count >= 2 { location = remaining[1] }
                    if remaining.count >= 3 { lecturer = remaining[2] }
                } else if remaining.count >= 2 {
                    courseName = remaining[1]
                    if remaining.count >= 3 { location = remaining[2] }
                    if remaining.count >= 4 { lecturer = remaining[3] }
                } else {
                    courseName = firstText
                }
            } else {
                courseName = firstText
                if remaining.count >= 2 { location = remaining[1] }
                if remaining.count >= 3 { lecturer = remaining[2] }
            }

            guard !courseName.isEmpty else { continue }

            let id = "ugm-simaster-\(weekday)-\(start.hour)\(start.minute)-\(courseCode.isEmpty ? String(rowIdx) : courseCode)"
            sessions.append(
                ClassSession(
                    id: id,
                    campus: .ugm,
                    courseCode: courseCode,
                    courseName: courseName,
                    weekday: weekday,
                    startHour: start.hour,
                    startMinute: start.minute,
                    endHour: end.hour,
                    endMinute: end.minute,
                    location: location,
                    lecturer: lecturer
                )
            )
        }

        let sorted = sessions.sorted { lhs, rhs in
            if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
            if lhs.startHour != rhs.startHour { return lhs.startHour < rhs.startHour }
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.courseName < rhs.courseName
        }
        let diagnostics = ScheduleParseDiagnostics(
            tableCount: tableCount,
            rowCount: trCount,
            parsedSessionCount: sorted.count,
            semesterLabel: semesterLabel,
            usedContentEndpoint: usedContentEndpoint
        )
        return (sorted, diagnostics)
    }

    private static func extractSemesterLabel(from html: String) -> String? {
        if let metaRegex = try? NSRegularExpression(
            pattern: #"<meta\b[^>]*name=["']lumi-semester["'][^>]*content=["']([^"']+)["'][^>]*>"#,
            options: [.caseInsensitive]
        ) {
            let ns = html as NSString
            if let m = metaRegex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges >= 2 {
                let raw = CampusIDResolver.decodeHTMLText(ns.substring(with: m.range(at: 1)))
                if let sanitized = ScheduleParseDiagnostics.sanitizeSemesterLabel(raw) {
                    return sanitized
                }
            }
        }
        if let optRegex = try? NSRegularExpression(
            pattern: #"<select\b[^>]*(?:sesiId|sesi_id|semester)[^>]*>[\s\S]*?<option\b[^>]*selected[^>]*>([\s\S]*?)<\/option>"#,
            options: [.caseInsensitive]
        ) {
            let ns = html as NSString
            if let m = optRegex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges >= 2 {
                let raw = CampusIDResolver.stripHTMLTags(ns.substring(with: m.range(at: 1)))
                if let sanitized = ScheduleParseDiagnostics.sanitizeSemesterLabel(raw) {
                    return sanitized
                }
            }
        }
        return nil
    }

    private static func parsePackedScheduleCell(
        _ rawCellHTML: String,
        timeRangeRegex: NSRegularExpression
    ) -> [(weekday: Int, start: (hour: Int, minute: Int), end: (hour: Int, minute: Int), location: String)] {
        let withNewlines = rawCellHTML.replacingOccurrences(
            of: #"<(?:br\s*/?|/li|/p|/div)>"#,
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        let lines = withNewlines
            .components(separatedBy: .newlines)
            .map {
                CampusIDResolver.stripHTMLTags($0)
                    .replacingOccurrences(of: #"^(?:[-*•]+|\d+[.)]\s*|hari\s*:\s*)"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        var results: [(weekday: Int, start: (hour: Int, minute: Int), end: (hour: Int, minute: Int), location: String)] = []
        for line in lines {
            guard let commaOrSpaceRange = line.range(of: #"^([A-Za-z'']+)"#, options: .regularExpression),
                  let weekday = CampusIDResolver.parseIndonesianWeekday(String(line[commaOrSpaceRange])) else {
                continue
            }
            let nsLine = line as NSString
            guard let tMatch = timeRangeRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) else {
                continue
            }
            let sStr = nsLine.substring(with: tMatch.range(at: 1))
            let eStr = nsLine.substring(with: tMatch.range(at: 2))
            guard let start = CampusIDResolver.parseTimeToken(sStr),
                  let end = CampusIDResolver.parseTimeToken(eStr) else {
                continue
            }
            let afterTime = nsLine.substring(from: tMatch.range.location + tMatch.range.length)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let location: String
            if let ruangRange = afterTime.range(of: "Ruang", options: .caseInsensitive) {
                location = afterTime[ruangRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                location = afterTime
            }
            results.append((weekday, start, end, location))
        }
        return results
    }

    /// Optional best-effort parser for SIMASTER E-Learning task rows (`<tr>` with course, title, ISO/WIB date).
    public static func parseELearningTasksHTML(_ html: String, now: Date = Date()) -> [AcademicDeadline] {
        guard let rowRegex = try? NSRegularExpression(pattern: #"<tr\b[^>]*>([\s\S]*?)<\/tr>"#, options: [.caseInsensitive]),
              let cellRegex = try? NSRegularExpression(pattern: #"<td\b[^>]*>([\s\S]*?)<\/td>"#, options: [.caseInsensitive]),
              let dateRegex = try? NSRegularExpression(pattern: #"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(?::(\d{2}))?"#) else {
            return []
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        var results: [AcademicDeadline] = []
        let nsHTML = html as NSString
        let matches = rowRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for (idx, match) in matches.enumerated() {
            let inner = nsHTML.substring(with: match.range(at: 1))
            let nsInner = inner as NSString
            let cells = cellRegex
                .matches(in: inner, range: NSRange(location: 0, length: nsInner.length))
                .map { CampusIDResolver.stripHTMLTags(nsInner.substring(with: $0.range(at: 1))) }
            guard cells.count >= 3 else { continue }

            var parsedDate: Date? = nil
            var dateIdx: Int? = nil
            for (cIdx, cell) in cells.enumerated() {
                let nsCell = cell as NSString
                if let dm = dateRegex.firstMatch(in: cell, range: NSRange(location: 0, length: nsCell.length)) {
                    let day = nsCell.substring(with: dm.range(at: 1))
                    let hm = nsCell.substring(with: dm.range(at: 2))
                    let sec = dm.range(at: 3).location != NSNotFound ? nsCell.substring(with: dm.range(at: 3)) : "00"
                    if let dt = formatter.date(from: "\(day)T\(hm):\(sec)+07:00") {
                        parsedDate = dt
                        dateIdx = cIdx
                        break
                    }
                }
            }

            guard let dueDate = parsedDate, let dIdx = dateIdx else { continue }
            let courseName = cells[0]
            let title = cells[1]
            let statusCell = cells.enumerated().first(where: { $0.offset != 0 && $0.offset != 1 && $0.offset != dIdx })?.element.lowercased() ?? ""
            let status: AcademicSubmissionStatus = (statusCell.contains("terkumpul") || statusCell.contains("submitted") || statusCell.contains("selesai"))
                ? .submitted
                : .notSubmitted

            guard !title.isEmpty else { continue }
            _ = now
            results.append(
                AcademicDeadline(
                    id: "ugm-simaster-task-\(idx)-\(Int(dueDate.timeIntervalSince1970))",
                    campus: .ugm,
                    courseCode: "",
                    courseName: courseName,
                    title: title,
                    dueDate: dueDate,
                    submissionStatus: status,
                    sourceURL: URL(string: "https://simaster.ugm.ac.id/elearning/")
                )
            )
        }

        return results.sorted { $0.dueDate < $1.dueDate }
    }

    // MARK: - Offline Restore

    private func restoreOfflineState() {
        if let cached = cache.load(for: campusID) {
            cachedSessions = cached.sessions
            lastSyncedAt = cached.syncedAt
            lastParseDiagnostics = cached.diagnostics
            connectionState = .connected(accountLabel: cached.accountLabel)
            return
        }
        let store = credentialStore
        let service = Self.keychainService
        let account = Self.keychainAccount
        let read: @Sendable () -> Data? = { try? store.load(service: service, account: account) }
        let apply: (Data?) -> Void = { [weak self] data in
            guard let self, let data, let stored = try? JSONDecoder().decode(SimasterStoredSession.self, from: data) else { return }
            self.connectionState = .connected(accountLabel: stored.accountLabel)
        }
        guard credentialRestore == .background else { return apply(read()) }
        let initial = connectionState
        credentialRestoreTask = Task { [weak self] in
            let data = await CampusKeychainRead.offMain(read)
            guard let self, self.connectionState == initial else { return }
            apply(data)
        }
    }
}
