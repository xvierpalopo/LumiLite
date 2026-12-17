import Foundation

// MARK: - Gating

/// SIBANGKU (`ujian.cs.ui.ac.id`) only publishes exam seats for Fasilkom UI. Every other
/// profile (UI non-Fasilkom, UGM, ITB) never sees the Exams sub-page, so nobody lands on an
/// empty or failing SIBANGKU screen.
public enum CampusExamsGate {
    public static func isSibangkuAvailable(campus: CampusProfile, uiFacultyMode: UIFacultyMode) -> Bool {
        campus == .ui && uiFacultyMode == .fasilkom
    }
}

// MARK: - Models

public enum ExamPeriodKind: String, Codable, Equatable, Sendable {
    case midterm
    case final

    public func title(isID: Bool) -> String {
        switch self {
        case .midterm: return isID ? "UTS" : "Midterms"
        case .final: return isID ? "UAS" : "Finals"
        }
    }
}

public enum ExamSeatStatus: Equatable, Sendable {
    case upcoming
    case ongoing
    case past
}

public struct SibangkuExamSeat: Codable, Equatable, Identifiable, Sendable {
    public let title: String
    public let course: String
    public let classLabel: String
    public let seat: String
    public let room: String
    public let building: String
    public let start: Date
    public let end: Date
    public let isTimed: Bool
    public let seatMapURL: URL?

    public var id: String { "\(title)|\(Int(start.timeIntervalSince1970))" }

    public init(
        title: String,
        course: String,
        classLabel: String = "",
        seat: String,
        room: String,
        building: String = "",
        start: Date,
        end: Date,
        isTimed: Bool,
        seatMapURL: URL? = nil
    ) {
        self.title = title
        self.course = course
        self.classLabel = classLabel
        self.seat = seat
        self.room = room
        self.building = building
        self.start = start
        self.end = end
        self.isTimed = isTimed
        self.seatMapURL = seatMapURL
    }

    public func status(now: Date = Date(), calendar: Calendar = .current) -> ExamSeatStatus {
        if isTimed {
            if now < start { return .upcoming }
            if now <= end { return .ongoing }
            return .past
        }
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? end
        if now < calendar.startOfDay(for: start) { return .upcoming }
        if now < dayEnd { return .ongoing }
        return .past
    }
}

public struct SibangkuSnapshot: Codable, Equatable, Sendable {
    public let seats: [SibangkuExamSeat]
    public let checkedAt: Date

    public init(seats: [SibangkuExamSeat], checkedAt: Date) {
        self.seats = seats
        self.checkedAt = checkedAt
    }
}

public struct ExamPeriod: Equatable, Sendable {
    public let kind: ExamPeriodKind
    public let key: String
    public let seats: [SibangkuExamSeat]
    public let first: Date
    public let last: Date
}

public struct ExamDayGroup: Equatable, Identifiable, Sendable {
    public let day: Date
    public let seats: [SibangkuExamSeat]
    public var id: Date { day }
}

// MARK: - Parser (1:1 with Lumi `n$` / `i$`)

public enum SibangkuParser {
    public static let baseURL = URL(string: "https://ujian.cs.ui.ac.id")!
    public static let scheduleURL = URL(string: "https://ujian.cs.ui.ac.id/jadwal/")!
    public static let payloadKey = "sibangku_cards"

    private static let monthPrefixes: [(String, Int)] = [
        ("jan", 1), ("feb", 2), ("mar", 3), ("apr", 4), ("mei", 5), ("may", 5), ("jun", 6), ("jul", 7),
        ("agu", 8), ("agt", 8), ("aug", 8), ("sep", 9), ("okt", 10), ("oct", 10), ("nov", 11), ("des", 12), ("dec", 12)
    ]

    /// Parses the `{ cards: [{ title, fields: [[label, value]], map }] }` payload produced by the
    /// SIBANGKU capture script. An empty `cards` array is a valid answer (seats are not out yet).
    public static func parse(json data: Data, checkedAt: Date = Date(), calendar: Calendar = .current) throws -> SibangkuSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MoodleClientError.decodingError("Invalid SIBANGKU payload.")
        }
        let cards = root["cards"] as? [Any] ?? []
        var seats: [SibangkuExamSeat] = []

        for rawCard in cards {
            guard let card = rawCard as? [String: Any] else { continue }
            let title = clean(card["title"])
            let fields = normalizeFields(card["fields"])
            func field(_ pattern: String) -> String {
                fields.first(where: { $0.0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil })?.1 ?? ""
            }
            guard !title.isEmpty, let day = parseDate(field("tanggal|date|hari"), calendar: calendar) else { continue }

            let times = parseTimes(field("waktu|jam|time|pukul"))
            let rawRoom = field("ruang|room")
            var room = rawRoom
            var building = ""
            if let sep = rawRoom.range(of: " - ", options: .backwards) {
                let tail = rawRoom[sep.upperBound...].trimmingCharacters(in: .whitespaces)
                if tail.range(of: #"^gedung\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    building = tail
                    room = rawRoom[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
                }
            }

            var course = title
            var label = ""
            if let match = title.range(of: #"^(.*\S)\s+([A-Z])$"#, options: .regularExpression), match == title.startIndex..<title.endIndex {
                label = String(title.suffix(1))
                course = String(title.dropLast()).trimmingCharacters(in: .whitespaces)
            }

            let mapPath = clean(card["map"])
            let mapURL: URL? = (mapPath.hasPrefix("/") && !mapPath.hasPrefix("//"))
                ? URL(string: baseURL.absoluteString + mapPath)
                : nil

            let start = day.addingTimeInterval(TimeInterval((times?.start ?? 0) * 60))
            let end = day.addingTimeInterval(TimeInterval((times?.end ?? 0) * 60))
            seats.append(
                SibangkuExamSeat(
                    title: title,
                    course: course,
                    classLabel: label,
                    seat: field("bangku|kursi|seat"),
                    room: room,
                    building: building,
                    start: start,
                    end: end,
                    isTimed: times != nil,
                    seatMapURL: mapURL
                )
            )
        }

        seats.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.title.localizedCompare(rhs.title) == .orderedAscending
        }
        return SibangkuSnapshot(seats: seats, checkedAt: checkedAt)
    }

    /// `12 Okt 2026`, `12-Oct-26`, `Senin, 12 Oktober 2026` -> start of that day.
    public static func parseDate(_ raw: String, calendar: Calendar = .current) -> Date? {
        let pattern = #"(\d{1,2})[\s\-/.]+([A-Za-z]{3,9})\.?[\s\-/.,]+(\d{4}|\d{2})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = raw as NSString
        guard let match = regex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else { return nil }
        guard let dayNum = Int(ns.substring(with: match.range(at: 1))), (1...31).contains(dayNum) else { return nil }
        let monthWord = ns.substring(with: match.range(at: 2)).lowercased()
        guard let month = monthPrefixes.first(where: { monthWord.hasPrefix($0.0) })?.1 else { return nil }
        let yearRaw = ns.substring(with: match.range(at: 3))
        let year = yearRaw.count == 2 ? 2000 + (Int(yearRaw) ?? 0) : (Int(yearRaw) ?? 0)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: dayNum)),
              calendar.component(.month, from: date) == month else {
            return nil
        }
        return calendar.startOfDay(for: date)
    }

    /// `13.00 - 15.30` -> (780, 930) minutes; a single time yields start == end.
    public static func parseTimes(_ raw: String) -> (start: Int, end: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,2})[.:](\d{2})"#) else { return nil }
        let ns = raw as NSString
        let minutes = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length)).compactMap { m -> Int? in
            guard let h = Int(ns.substring(with: m.range(at: 1))), let mm = Int(ns.substring(with: m.range(at: 2))) else { return nil }
            let total = h * 60 + mm
            return total < 1440 ? total : nil
        }
        guard let first = minutes.first else { return nil }
        if minutes.count > 1, minutes[1] > first {
            return (first, minutes[1])
        }
        return (first, first)
    }

    /// Detects the running exam period (Lumi `i$`). Returns nil once the last exam day is over.
    public static func period(seats: [SibangkuExamSeat], now: Date = Date(), termStart: Date? = nil, calendar: Calendar = .current) -> ExamPeriod? {
        guard !seats.isEmpty else { return nil }
        let sorted = seats.sorted { $0.start < $1.start }
        let first = sorted[0].start
        let last = sorted.map(\.end).max() ?? first
        let lastDayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
        if now >= lastDayEnd { return nil }

        let mid = Date(timeIntervalSince1970: (first.timeIntervalSince1970 + last.timeIntervalSince1970) / 2)
        let kind: ExamPeriodKind
        if let termStart {
            let weeks = mid.timeIntervalSince(termStart) / (7 * 86_400)
            if weeks >= 0 && weeks < 26 {
                kind = weeks < 12 ? .midterm : .final
            } else {
                kind = monthHeuristic(mid, calendar: calendar)
            }
        } else {
            kind = monthHeuristic(mid, calendar: calendar)
        }
        let comps = calendar.dateComponents([.year, .month], from: first)
        let key = String(format: "%@:%04d-%02d", kind.rawValue, comps.year ?? 0, comps.month ?? 0)
        return ExamPeriod(kind: kind, key: key, seats: sorted, first: first, last: last)
    }

    /// Groups seats per calendar day (exam page sections).
    public static func groupByDay(_ seats: [SibangkuExamSeat], calendar: Calendar = .current) -> [ExamDayGroup] {
        let grouped = Dictionary(grouping: seats) { calendar.startOfDay(for: $0.start) }
        return grouped.keys.sorted().map { day in
            ExamDayGroup(day: day, seats: grouped[day]!.sorted { $0.start < $1.start })
        }
    }

    /// Nearest exam that is not over yet (countdown highlight).
    public static func nextSeat(_ seats: [SibangkuExamSeat], now: Date = Date()) -> SibangkuExamSeat? {
        seats.filter { $0.status(now: now) != .past }.min { $0.start < $1.start }
    }

    private static func monthHeuristic(_ date: Date, calendar: Calendar) -> ExamPeriodKind {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        if month == 3 || month == 4 || month == 10 || (month == 11 && day <= 10) {
            return .midterm
        }
        return .final
    }

    private static func clean(_ value: Any?) -> String {
        let raw: String
        if let s = value as? String {
            raw = s
        } else if let n = value as? NSNumber {
            raw = n.stringValue
        } else {
            return ""
        }
        return raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func normalizeFields(_ value: Any?) -> [(String, String)] {
        if let arr = value as? [Any] {
            return arr.compactMap { item in
                guard let pair = item as? [Any], pair.count >= 2 else { return nil }
                return (clean(pair[0]).lowercased(), clean(pair[1]))
            }
        }
        if let dict = value as? [String: Any] {
            return dict.map { ($0.key.lowercased(), clean($0.value)) }.sorted { $0.0 < $1.0 }
        }
        return []
    }
}

// MARK: - Capture script & ephemeral requests

public enum SibangkuSync {
    public static let allowedHosts: Set<String> = [
        "ujian.cs.ui.ac.id", "sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id", "academic.ui.ac.id"
    ]

    /// Reads `.card` blocks on `/jadwal/` (going there at most twice after SSO lands on the
    /// home page) and posts `{ cards }` to the native handler. No cards is a valid answer.
    public static func makeCaptureScript(handlerName: String = "lumiSync") -> String {
        let hostGuard = EphemeralWebSyncEngine.makeHostGuardJS(allowedHosts: ["ujian.cs.ui.ac.id"])
        let escapedHandler = handlerName.replacingOccurrences(of: "'", with: "\\'")
        return """
        (function() {
          \(hostGuard)
          if (window.__lumiSibangku) return;
          window.__lumiSibangku = true;
          var session = function(k, v) {
            try {
              if (v === undefined) return sessionStorage.getItem(k);
              sessionStorage.setItem(k, v);
            } catch (_) {}
            return null;
          };
          var text = function(el) { return ((el && el.textContent) || '').replace(/\\s+/g, ' ').trim().slice(0, 200); };
          var post = function(body) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['\(escapedHandler)']) {
                window.webkit.messageHandlers['\(escapedHandler)'].postMessage({
                  kind: 'intercept', key: '\(SibangkuParser.payloadKey)', url: 'lumi://sibangku/cards', body: body
                });
              }
            } catch (_) {}
          };
          var read = function() {
            if (location.pathname.indexOf('/jadwal') !== 0) {
              if (/[?&]ticket=/.test(location.search)) return;
              // Only hop from the signed-in home page. Never from a login page: leaving it
              // mid-sign-in is what bounced users straight back to the login form.
              var p = (location.pathname || '/').toLowerCase();
              if (p !== '/' && p !== '') return;
              if (document.querySelector('a[href*="sso.ui.ac.id"], a[href*="/login"], form[action*="login"]')) return;
              var tries = Number(session('lumi-sibangku-went') || 0);
              if (tries < 2) {
                session('lumi-sibangku-went', String(tries + 1));
                location.assign('https://ujian.cs.ui.ac.id/jadwal/');
              }
              return;
            }
            var cards = [];
            var nodes = document.querySelectorAll('.card');
            for (var i = 0; i < nodes.length; i++) {
              var card = nodes[i];
              var head = card.querySelector('.card-header');
              if (!head || cards.length >= 40) continue;
              var fields = [];
              var rows = card.querySelectorAll('.card-body > div');
              for (var j = 0; j < rows.length; j++) {
                var value = rows[j].querySelector('strong');
                var line = text(rows[j]);
                var at = line.indexOf(':');
                if (!value || at < 1 || fields.length >= 8) continue;
                fields.push([line.slice(0, at).trim(), text(value)]);
              }
              var map = card.querySelector('a[href^="/ruangan/"]');
              cards.push({ title: text(head), fields: fields, map: map ? String(map.getAttribute('href')).slice(0, 200) : '' });
            }
            post(JSON.stringify({ cards: cards }));
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', read, { once: true });
          else read();
        })();
        """
    }

    public static func makeSequenceStep(id: String, timeout: TimeInterval = 120) -> EphemeralWebSyncStep {
        let script = makeCaptureScript()
        return EphemeralWebSyncStep(
            id: id,
            title: "Read SIBANGKU exam seats",
            startURL: SibangkuParser.scheduleURL,
            allowedHosts: allowedHosts,
            userScripts: [EphemeralUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true)],
            completionHostSuffixes: ["ujian.cs.ui.ac.id"],
            requiredPayloadKeys: [SibangkuParser.payloadKey],
            postLoadJavaScript: script,
            timeout: timeout
        )
    }

    public static func makeStandaloneRequest(timeout: TimeInterval = 240) -> EphemeralWebSyncRequest {
        EphemeralWebSyncRequest(
            title: "SIBANGKU · Sign in with SSO UI",
            startURL: SibangkuParser.scheduleURL,
            allowedHosts: allowedHosts,
            userScripts: [
                EphemeralUserScript(source: makeCaptureScript(), injectionTime: .atDocumentEnd, forMainFrameOnly: true),
                EphemeralUserScript(
                    source: UnifiedCampusSSOSyncService.ssoAutoContinueScript(portalHosts: ["ujian.cs.ui.ac.id"]),
                    injectionTime: .atDocumentEnd
                )
            ],
            completionHostSuffixes: ["ujian.cs.ui.ac.id"],
            requiredPayloadKeys: [SibangkuParser.payloadKey],
            timeout: timeout
        )
    }

    /// Extracts the cards payload from an ephemeral run (key match is case-insensitive).
    public static func payload(from interceptedPayloads: [String: String]) -> String? {
        interceptedPayloads.first(where: { $0.key.localizedCaseInsensitiveContains(SibangkuParser.payloadKey) })?.value
    }
}

// MARK: - Offline cache

public final class SibangkuOfflineCache: Sendable {
    private let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
    }

    public var fileURL: URL { directoryURL.appendingPathComponent("sibangku.json") }

    public func save(_ snapshot: SibangkuSnapshot) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            try encoder.encode(snapshot).write(to: fileURL, options: [.atomic])
        } catch {}
    }

    public func load() -> SibangkuSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(SibangkuSnapshot.self, from: data)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
