import AppKit
import Foundation
import PDFKit

// MARK: - Course plan (RPS) topics

/// Weekly topics read from a course plan (RPS / syllabus / timeline): "Topics from the course plan".
public struct CourseRPSPlan: Codable, Equatable, Sendable {
    public let sourceName: String
    public let sourceURL: URL?
    public let topicsByWeek: [Int: String]
    public let addedAt: Date

    public init(sourceName: String, sourceURL: URL? = nil, topicsByWeek: [Int: String], addedAt: Date = Date()) {
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.topicsByWeek = topicsByWeek
        self.addedAt = addedAt
    }

    public var entryCount: Int { topicsByWeek.count }

    public func topic(forWeek week: Int) -> String? {
        topicsByWeek[week]
    }
}

public enum RPSTopicParser {
    private static let keywordPattern = try! NSRegularExpression(
        pattern: #"^\s*(?:minggu|week|pertemuan|sesi|session|topik|topic|kuliah)\s*(?:ke\s*[-–]?\s*)?(\d{1,2})\b\s*[:.\-–)|]*\s*(.*)$"#,
        options: [.caseInsensitive]
    )
    private static let tablePattern = try! NSRegularExpression(
        pattern: #"^\s*(\d{1,2})\s*[.)\-:|\t]\s*(\p{L}.{3,})$"#,
        options: [.caseInsensitive]
    )
    private static let examPattern = try! NSRegularExpression(
        pattern: #"\b(uts|uas|ujian tengah|ujian akhir|mid[\s-]?term|final exam|minggu tenang|libur|holiday)\b"#,
        options: [.caseInsensitive]
    )

    /// Parses free text (PDF/Word/Google Docs export) into week -> topic.
    /// Week keyword lines win; numbered table rows are only used when no keyword line exists.
    public static func parse(text: String) -> [Int: String] {
        let lines = text
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var keywordTopics: [Int: String] = [:]
        var tableTopics: [Int: String] = [:]

        for (index, line) in lines.enumerated() {
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            if let match = keywordPattern.firstMatch(in: line, range: range), match.numberOfRanges >= 3 {
                guard let week = Int(ns.substring(with: match.range(at: 1))), (1...20).contains(week) else { continue }
                var topic = clean(ns.substring(with: match.range(at: 2)))
                if topic.isEmpty, index + 1 < lines.count {
                    topic = clean(lines[index + 1])
                }
                if !topic.isEmpty, keywordTopics[week] == nil {
                    keywordTopics[week] = topic
                }
                continue
            }
            if let match = tablePattern.firstMatch(in: line, range: range), match.numberOfRanges >= 3 {
                guard let week = Int(ns.substring(with: match.range(at: 1))), (1...20).contains(week) else { continue }
                let topic = clean(ns.substring(with: match.range(at: 2)))
                if !topic.isEmpty, tableTopics[week] == nil {
                    tableTopics[week] = topic
                }
            }
        }
        return keywordTopics.isEmpty ? tableTopics : keywordTopics
    }

    public static func isExamWeek(_ topic: String) -> Bool {
        let ns = topic as NSString
        return examPattern.firstMatch(in: topic, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func clean(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ":-–|.• "))
        return String(collapsed.prefix(120))
    }
}

// MARK: - Term week math

public enum CampusTermCalendar {
    /// Default first Monday of lectures: odd term late August, even term early February.
    public static func defaultTermStart(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: now)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let anchor: DateComponents
        switch month {
        case 8...12:
            anchor = DateComponents(year: year, month: 8, day: 25)
        case 1:
            anchor = DateComponents(year: year - 1, month: 8, day: 25)
        default:
            anchor = DateComponents(year: year, month: 2, day: 3)
        }
        let date = calendar.date(from: anchor) ?? now
        return mondayOnOrAfter(date, calendar: calendar)
    }

    public static func mondayOnOrAfter(_ date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: start)
        let delta = (2 - weekday + 7) % 7
        return calendar.date(byAdding: .day, value: delta, to: start) ?? start
    }

    /// 1-based lecture week for `now`, or nil before the term started.
    public static func currentWeek(termStart: Date, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        let start = calendar.startOfDay(for: termStart)
        let today = calendar.startOfDay(for: now)
        guard let days = calendar.dateComponents([.day], from: start, to: today).day, days >= 0 else { return nil }
        return days / 7 + 1
    }
}

// MARK: - Document loading (PDF / Word / RTF / text / Google Docs)

public enum RPSDocumentError: LocalizedError, Equatable, Sendable {
    case unreadable
    case noTopics
    case unsupportedLink
    case fileTooLarge(maxBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable: return "Couldn't read that file · try a PDF or Word file"
        case .noTopics: return "No dates or week numbers found in that file"
        case .unsupportedLink: return "Only public Google Docs links can be read"
        case .fileTooLarge(let maxBytes):
            let mb = max(1, maxBytes / 1_048_576)
            return "That file is too large (max \(mb) MB)"
        }
    }
}

public enum RPSDocumentLoader {
    /// Maximum allowed RPS file/download size (20 MB) to prevent memory spikes.
    public static let maxFileSizeBytes: Int = 20 * 1_048_576

    public static func extractText(fileURL: URL, maxBytes: Int = maxFileSizeBytes) throws -> String {
        if let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           fileSize > maxBytes {
            throw RPSDocumentError.fileTooLarge(maxBytes: maxBytes)
        }
        let ext = fileURL.pathExtension.lowercased()
        if ext == "pdf" {
            guard let doc = PDFDocument(url: fileURL), let text = doc.string, !text.isEmpty else {
                throw RPSDocumentError.unreadable
            }
            return text
        }
        if ["txt", "md", "csv"].contains(ext) {
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { throw RPSDocumentError.unreadable }
            return text
        }
        if let attributed = try? NSAttributedString(url: fileURL, options: [:], documentAttributes: nil) {
            let text = attributed.string
            if !text.isEmpty { return text }
        }
        throw RPSDocumentError.unreadable
    }

    public static func plan(fromFile fileURL: URL, maxBytes: Int = maxFileSizeBytes, now: Date = Date()) throws -> CourseRPSPlan {
        let topics = RPSTopicParser.parse(text: try extractText(fileURL: fileURL, maxBytes: maxBytes))
        guard !topics.isEmpty else { throw RPSDocumentError.noTopics }
        return CourseRPSPlan(sourceName: fileURL.lastPathComponent, sourceURL: nil, topicsByWeek: topics, addedAt: now)
    }

    /// Reads and parses a local RPS file off the main thread with a safe file-size cap.
    public static func loadPlanAsync(fromFile fileURL: URL, maxBytes: Int = maxFileSizeBytes, now: Date = Date()) async throws -> CourseRPSPlan {
        try await Task.detached(priority: .userInitiated) {
            try plan(fromFile: fileURL, maxBytes: maxBytes, now: now)
        }.value
    }

    /// `https://docs.google.com/document/d/<id>/...` -> plain-text export URL.
    public static func googleDocsExportURL(_ link: URL) -> URL? {
        guard link.scheme == "https", link.host == "docs.google.com" else { return nil }
        let parts = link.pathComponents
        guard let dIndex = parts.firstIndex(of: "d"), dIndex + 1 < parts.count, parts.contains("document") else { return nil }
        let id = parts[dIndex + 1]
        guard id.range(of: #"^[A-Za-z0-9_-]{10,}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://docs.google.com/document/d/\(id)/export?format=txt")
    }

    public static func plan(fromGoogleDocsLink link: URL, transport: any URLDataTransport = URLSession.shared, maxBytes: Int = maxFileSizeBytes, now: Date = Date()) async throws -> CourseRPSPlan {
        guard let exportURL = googleDocsExportURL(link) else { throw RPSDocumentError.unsupportedLink }
        var request = URLRequest(url: exportURL)
        request.timeoutInterval = 15
        let (data, response) = try await transport.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw RPSDocumentError.unreadable
        }
        guard data.count <= maxBytes else {
            throw RPSDocumentError.fileTooLarge(maxBytes: maxBytes)
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { throw RPSDocumentError.unreadable }
        let topics = RPSTopicParser.parse(text: text)
        guard !topics.isEmpty else { throw RPSDocumentError.noTopics }
        return CourseRPSPlan(sourceName: "Google Docs", sourceURL: link, topicsByWeek: topics, addedAt: now)
    }
}
