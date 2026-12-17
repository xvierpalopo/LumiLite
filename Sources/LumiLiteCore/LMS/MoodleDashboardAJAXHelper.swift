import Foundation

public enum MoodleDashboardAJAXSource: String, CaseIterable, Equatable, Sendable {
    case elokUGM
    case sceleUI
    case emas3UI

    public var campus: CampusProfile {
        switch self {
        case .elokUGM: return .ugm
        case .sceleUI, .emas3UI: return .ui
        }
    }

    public var baseURL: URL {
        switch self {
        case .elokUGM: return URL(string: "https://elok.ugm.ac.id")!
        case .sceleUI: return URL(string: "https://scele.cs.ui.ac.id")!
        case .emas3UI: return URL(string: "https://emas3.ui.ac.id")!
        }
    }

    public var host: String {
        baseURL.host ?? ""
    }

    public var displayName: String {
        switch self {
        case .elokUGM: return "eLOK UGM"
        case .sceleUI: return "SCELE UI"
        case .emas3UI: return "EMAS 3 UI"
        }
    }

    public var deadlineIDPrefix: String {
        switch self {
        case .emas3UI: return Emas3UIProvider.deadlineIDPrefix
        case .elokUGM, .sceleUI: return ""
        }
    }

    public var dashboardURL: URL {
        baseURL.appendingPathComponent("my/")
    }

    public var ssoAllowedHosts: Set<String> {
        switch self {
        case .elokUGM:
            return ["elok.ugm.ac.id", "sso.ugm.ac.id"]
        case .sceleUI:
            return ["scele.cs.ui.ac.id", "sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id", "academic.ui.ac.id"]
        case .emas3UI:
            return ["emas3.ui.ac.id", "sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id", "academic.ui.ac.id"]
        }
    }
}

public enum MoodleDashboardAJAXHelper {
    public static let ajaxPayloadKey = "moodle_dashboard_ajax"
    public static let domFallbackHTMLKey = "moodle_dashboard_html"

    /// Generates a self-contained JS script that runs on an authenticated Moodle `/my/` page,
    /// reads `M.cfg.sesskey`, calls `/lib/ajax/service.php` for `core_calendar_get_action_events_by_timesort`
    /// and `core_course_get_enrolled_courses_by_timeline_classification`, and always posts both
    /// the AJAX response and `/my/` HTML back to `WKScriptMessageHandler` so DOM fallback can run if needed.
    public static func makeDashboardAJAXScript(
        handlerName: String = "lumiSync",
        payloadKey: String = ajaxPayloadKey,
        allowedHosts: [String] = []
    ) -> String {
        let hostGuard = EphemeralWebSyncEngine.makeHostGuardJS(allowedHosts: allowedHosts)
        let escapedHandler = handlerName.replacingOccurrences(of: "'", with: "\\'")
        let escapedKey = payloadKey.replacingOccurrences(of: "'", with: "\\'")
        return """
        (function() {
          \(hostGuard)
          if (window.__lumiMoodleAjaxDispatched) return;
          var path = (location.pathname || '').toLowerCase();
          if (path.indexOf('/login') !== -1) return;
          if (document.body && document.body.classList && document.body.classList.contains('notloggedin')) return;

          function postMessage(kind, key, url, body) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['\(escapedHandler)']) {
                window.webkit.messageHandlers['\(escapedHandler)'].postMessage({
                  kind: kind,
                  key: key,
                  url: url,
                  body: body
                });
              }
            } catch (_) {}
          }

          function resolveSesskey() {
            try {
              if (window.M && window.M.cfg && window.M.cfg.sesskey) {
                return String(window.M.cfg.sesskey);
              }
            } catch (_) {}
            try {
              var html = document.documentElement ? document.documentElement.innerHTML : '';
              var m1 = html.match(/"sesskey"\\s*:\\s*"([^"]+)"/);
              if (m1 && m1[1]) return m1[1];
              var m2 = html.match(/sesskey=([A-Za-z0-9_-]+)/);
              if (m2 && m2[1]) return m2[1];
            } catch (_) {}
            return null;
          }

          var sesskey = resolveSesskey();
          if (!sesskey) return;
          window.__lumiMoodleAjaxDispatched = true;

          var nowSec = Math.floor(Date.now() / 1000);
          var fromSec = nowSec - (7 * 86400);
          var toSec = nowSec + (21 * 86400);
          var endpoint = '/lib/ajax/service.php?sesskey=' + encodeURIComponent(sesskey) + '&info=core_calendar_get_action_events_by_timesort';
          var batchBody = [
            {
              index: 0,
              methodname: 'core_calendar_get_action_events_by_timesort',
              args: {
                limitnum: 50,
                timesortfrom: fromSec,
                timesortto: toSec,
                limittononsuspendedevents: true
              }
            },
            {
              index: 1,
              methodname: 'core_course_get_enrolled_courses_by_timeline_classification',
              args: {
                offset: 0,
                limit: 50,
                classification: 'inprogress',
                sort: 'fullname'
              }
            }
          ];

          function sendHTML() {
            var fullHTML = document.documentElement ? document.documentElement.outerHTML : '';
            if (fullHTML) {
              postMessage('html', '/my', location.href, fullHTML);
            }
          }

          \(MoodleCampusExtrasScript.makeCollectorJS())

          // Inbox, grades, forum and TA roles ride along in the same signed-in page, then the
          // deadline payload is posted last so the ephemeral WebView only closes once both are in.
          function sendMainAfterExtras(mainBody) {
            var sendMain = function() {
              sendHTML();
              postMessage('intercept', '\(escapedKey)', endpoint, mainBody);
            };
            try {
              lumiCollectCampusExtras(sesskey, function(extras) {
                postMessage('intercept', '\(CampusExtrasParser.ajaxPayloadKey)', 'lumi://moodle/campus-extras', extras);
                sendMain();
              });
            } catch (_) {
              sendMain();
            }
          }

          fetch(endpoint, {
            method: 'POST',
            credentials: 'same-origin',
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json'
            },
            body: JSON.stringify(batchBody)
          }).then(function(response) {
            return response.text().then(function(txt) {
              sendMainAfterExtras(txt || '[{"error":true}]');
            });
          }).catch(function() {
            sendMainAfterExtras('[{"error":true}]');
          });
        })();
        """
    }

    /// Parses Moodle `/lib/ajax/service.php` batch JSON (`[{"error":false,"data":...}, ...]`)
    /// or direct `events`/`courses` JSON objects into `[AcademicDeadline]`.
    public static func parseActionEventsAJAX(
        data: Data,
        coursesData: Data? = nil,
        campus: CampusProfile,
        baseURL: URL,
        idPrefix: String = "",
        now: Date = Date()
    ) throws -> [AcademicDeadline] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw MoodleClientError.decodingError("Invalid Moodle AJAX JSON payload.")
        }

        var candidateObjects: [Any] = []
        if let batch = root as? [[String: Any]] {
            for entry in batch {
                let isError = (entry["error"] as? Bool) ?? false
                if !isError, let inner = entry["data"] {
                    candidateObjects.append(inner)
                }
            }
        } else if let dict = root as? [String: Any] {
            if let isError = dict["error"] as? Bool, isError {
                throw MoodleClientError.decodingError("Moodle AJAX returned error envelope.")
            }
            if let inner = dict["data"] {
                candidateObjects.append(inner)
            } else {
                candidateObjects.append(dict)
            }
        }

        var courses: [MoodleCourse] = []
        var events: [MoodleActionEvent] = []
        var assignments: [MoodleAssignment] = []
        var decodedAny = false

        if let coursesData, let parsed = try? MoodleRESTClient.parseCourses(coursesData) {
            courses.append(contentsOf: parsed)
            decodedAny = true
        }

        for candidate in candidateObjects {
            guard JSONSerialization.isValidJSONObject(candidate),
                  let subData = try? JSONSerialization.data(withJSONObject: candidate) else {
                continue
            }
            if let parsedEvents = try? MoodleRESTClient.parseActionEvents(subData) {
                decodedAny = true
                events.append(contentsOf: parsedEvents.events)
                continue
            }
            if let parsedAssignments = try? MoodleRESTClient.parseAssignments(subData) {
                decodedAny = true
                assignments.append(contentsOf: parsedAssignments)
                continue
            }
            if let parsedCourses = try? MoodleRESTClient.parseCourses(subData) {
                decodedAny = true
                courses.append(contentsOf: parsedCourses)
            }
        }

        guard decodedAny else {
            throw MoodleClientError.decodingError("Unable to decode Moodle dashboard AJAX response.")
        }

        let merged = MoodleRESTClient.mergeDeadlines(
            campus: campus,
            baseURL: baseURL,
            courses: courses,
            events: events,
            assignments: assignments,
            submissionStatuses: [:],
            now: now
        )
        return applyIDPrefix(idPrefix, to: merged)
    }

    /// Fallback DOM parser for Moodle `/my/` timeline blocks when `/lib/ajax/service.php`
    /// fails or changes response structure.
    public static func parseTimelineDOMFallback(
        html: String,
        campus: CampusProfile,
        baseURL: URL,
        idPrefix: String = "",
        now: Date = Date()
    ) -> [AcademicDeadline] {
        guard !html.isEmpty else { return [] }

        let blockPattern = #"<(?:div|li)\b[^>]*(?:data-region="event-list-item"|data-event-id="[^"]+"|class="[^"]*(?:event-name-container|timeline-event-list-item|list-group-item)[^"]*")[^>]*>[\s\S]*?</(?:div|li)>"#
        guard let blockRegex = try? NSRegularExpression(pattern: blockPattern, options: [.caseInsensitive]) else {
            return []
        }

        let linkRegex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href="([^"]*(?:mod/(?:assign|quiz)/view\.php\?id=\d+|calendar/view\.php[^"]*)?)"[^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        )
        let timestampRegex = try? NSRegularExpression(
            pattern: #"data-timestamp="(\d{9,12})""#,
            options: [.caseInsensitive]
        )
        let isoTimeRegex = try? NSRegularExpression(
            pattern: #"<time\b[^>]*datetime="([^"]+)"[^>]*>"#,
            options: [.caseInsensitive]
        )
        let dateTextRegex = try? NSRegularExpression(
            pattern: #"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(?::(\d{2}))?"#
        )
        let smallCourseRegex = try? NSRegularExpression(
            pattern: #"<small\b[^>]*>([\s\S]*?)</small>"#,
            options: [.caseInsensitive]
        )
        let eventIDRegex = try? NSRegularExpression(
            pattern: #"data-event-id="(\d+)""#,
            options: [.caseInsensitive]
        )

        let nsHTML = html as NSString
        let blocks = blockRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        var byID: [String: AcademicDeadline] = [:]

        for (idx, match) in blocks.enumerated() {
            let block = nsHTML.substring(with: match.range)
            let nsBlock = block as NSString
            let blockRange = NSRange(location: 0, length: nsBlock.length)

            guard let linkRegex,
                  let linkMatch = linkRegex.firstMatch(in: block, range: blockRange) else {
                continue
            }

            let href = CampusIDResolver.decodeHTMLText(nsBlock.substring(with: linkMatch.range(at: 1)))
            let title = CampusIDResolver.stripHTMLTags(nsBlock.substring(with: linkMatch.range(at: 2)))
            guard !title.isEmpty else { continue }

            var dueDate: Date? = nil
            if let timestampRegex,
               let tsMatch = timestampRegex.firstMatch(in: block, range: blockRange),
               let epoch = Double(nsBlock.substring(with: tsMatch.range(at: 1))) {
                dueDate = Date(timeIntervalSince1970: epoch)
            } else if let isoTimeRegex,
                      let isoMatch = isoTimeRegex.firstMatch(in: block, range: blockRange) {
                let rawISO = nsBlock.substring(with: isoMatch.range(at: 1))
                dueDate = parseFlexibleDate(rawISO)
            } else if let dateTextRegex,
                      let dtMatch = dateTextRegex.firstMatch(in: block, range: blockRange) {
                let day = nsBlock.substring(with: dtMatch.range(at: 1))
                let hm = nsBlock.substring(with: dtMatch.range(at: 2))
                let sec = dtMatch.range(at: 3).location != NSNotFound ? nsBlock.substring(with: dtMatch.range(at: 3)) : "00"
                dueDate = parseFlexibleDate("\(day)T\(hm):\(sec)+07:00")
            }

            guard let resolvedDueDate = dueDate else { continue }
            guard resolvedDueDate >= now.addingTimeInterval(-7 * 86_400) else { continue }

            var courseName = ""
            if let smallCourseRegex,
               let smallMatch = smallCourseRegex.firstMatch(in: block, range: blockRange) {
                let cleaned = CampusIDResolver.stripHTMLTags(nsBlock.substring(with: smallMatch.range(at: 1)))
                if !cleaned.isEmpty {
                    courseName = cleaned
                }
            }

            let rawEventID: String
            if let eventIDRegex,
               let idMatch = eventIDRegex.firstMatch(in: block, range: blockRange) {
                rawEventID = "dom-event-\(nsBlock.substring(with: idMatch.range(at: 1)))"
            } else {
                rawEventID = "dom-item-\(idx)-\(Int(resolvedDueDate.timeIntervalSince1970))"
            }

            let finalID = idPrefix.isEmpty ? rawEventID : "\(idPrefix)\(rawEventID)"
            let resolvedURL = URL(string: href, relativeTo: baseURL)?.absoluteURL

            byID[finalID] = AcademicDeadline(
                id: finalID,
                campus: campus,
                courseCode: "",
                courseName: courseName,
                title: title,
                dueDate: resolvedDueDate,
                submissionStatus: .notSubmitted,
                sourceURL: resolvedURL
            )
        }

        return byID.values.sorted { lhs, rhs in
            if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
            if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
            return lhs.title < rhs.title
        }
    }

    /// Attempts AJAX JSON parsing first across all intercepted payloads, falling back to `/my/` DOM parsing
    /// if the AJAX response is unavailable or its schema changed.
    public static func parseDashboardCapture(
        ajaxPayloads: [String],
        fallbackHTML: String?,
        campus: CampusProfile,
        baseURL: URL,
        idPrefix: String = "",
        now: Date = Date()
    ) throws -> (deadlines: [AcademicDeadline], usedDOMFallback: Bool) {
        var allAJAXDeadlines: [AcademicDeadline] = []
        var parsedAnyAJAX = false

        for payload in ajaxPayloads {
            guard let data = payload.data(using: .utf8) else { continue }
            if let parsed = try? parseActionEventsAJAX(
                data: data,
                campus: campus,
                baseURL: baseURL,
                idPrefix: idPrefix,
                now: now
            ) {
                parsedAnyAJAX = true
                allAJAXDeadlines.append(contentsOf: parsed)
            }
        }

        if parsedAnyAJAX {
            var deduped: [String: AcademicDeadline] = [:]
            for item in allAJAXDeadlines {
                deduped[item.id] = item
            }
            let sorted = deduped.values.sorted { lhs, rhs in
                if lhs.isSubmitted != rhs.isSubmitted { return !lhs.isSubmitted }
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                return lhs.title < rhs.title
            }
            return (sorted, false)
        }

        if let html = fallbackHTML, !html.isEmpty {
            let domDeadlines = parseTimelineDOMFallback(
                html: html,
                campus: campus,
                baseURL: baseURL,
                idPrefix: idPrefix,
                now: now
            )
            if !domDeadlines.isEmpty {
                return (domDeadlines, true)
            }
        }

        throw EphemeralWebSyncError.missingExpectedData(
            "Unable to decode \(campus.lmsName) dashboard AJAX or DOM timeline."
        )
    }

    public static func extractDisplayName(from html: String?) -> String? {
        guard let html, !html.isEmpty else { return nil }
        let pattern = #"<span[^>]*class="[^"]*usertext[^"]*"[^>]*>(.*?)</span>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let rawName = ns.substring(with: match.range(at: 1))
        let cleaned = CampusIDResolver.stripHTMLTags(rawName)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func applyIDPrefix(_ prefix: String, to items: [AcademicDeadline]) -> [AcademicDeadline] {
        guard !prefix.isEmpty else { return items }
        return items.map { item in
            let prefixedID = item.id.hasPrefix(prefix) ? item.id : "\(prefix)\(item.id)"
            return AcademicDeadline(
                id: prefixedID,
                campus: item.campus,
                courseCode: item.courseCode,
                courseName: item.courseName,
                title: item.title,
                dueDate: item.dueDate,
                submissionStatus: item.submissionStatus,
                sourceURL: item.sourceURL
            )
        }
    }

    private static func parseFlexibleDate(_ raw: String) -> Date? {
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFractional.date(from: raw) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }
}
