import AppKit
import Foundation
import Security

// MARK: - Campus ID & Parsing Utilities

public enum CampusIDResolver {
    /// Resolves `CampusProfile` for ITB without modifying `CampusModels.swift`.
    /// Automatically resolves to `.itb` once `CampusProfile.itb` is added; falls back to `.ui` meanwhile.
    public static var itbCampusProfileFallback: CampusProfile {
        CampusProfile(rawValue: "itb") ?? .ui
    }

    /// Maps Indonesian (and English) weekday names to Foundation `Calendar` weekday integers (`1 = Sunday ... 7 = Saturday`).
    public static func parseIndonesianWeekday(_ raw: String) -> Int? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "`", with: "")

        if normalized.hasPrefix("minggu") || normalized.hasPrefix("ahad") || normalized.hasPrefix("sun") {
            return 1
        }
        if normalized.hasPrefix("senin") || normalized.hasPrefix("mon") {
            return 2
        }
        if normalized.hasPrefix("selasa") || normalized.hasPrefix("tue") {
            return 3
        }
        if normalized.hasPrefix("rabu") || normalized.hasPrefix("wed") {
            return 4
        }
        if normalized.hasPrefix("kamis") || normalized.hasPrefix("thu") {
            return 5
        }
        if normalized.hasPrefix("jumat") || normalized.hasPrefix("fri") {
            return 6
        }
        if normalized.hasPrefix("sabtu") || normalized.hasPrefix("sat") {
            return 7
        }
        return nil
    }

    /// Parses time strings like `"08.00"`, `"08:00"`, `"8:30"`, or `"08:00:00"` into `(hour, minute)`.
    public static func parseTimeToken(_ raw: String) -> (hour: Int, minute: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.replacingOccurrences(of: ".", with: ":")
        let parts = normalized.split(separator: ":")
        guard parts.count >= 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return nil
        }
        return (hour, minute)
    }

    /// Decodes common HTML entities and collapses runs of whitespace.
    public static func decodeHTMLText(_ raw: String) -> String {
        var text = raw
        let replacements: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&#x27;", "'")
        ]
        for (entity, value) in replacements {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips HTML tags while preserving line breaks from `<br>` tags as spaces.
    public static func stripHTMLTags(_ raw: String) -> String {
        let withoutBreaks = raw.replacingOccurrences(
            of: #"<br\s*/?>"#,
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        let withoutTags = withoutBreaks.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: "",
            options: .regularExpression
        )
        return decodeHTMLText(withoutTags)
    }
}

// MARK: - Schedule Provider UI Introspection Protocol

@MainActor
public protocol CampusIdentifiable: AnyObject {
    var campusID: String { get }
    var cachedSessions: [ClassSession] { get }
    var lastSyncedAt: Date? { get }
    var isSyncing: Bool { get }
    var lastError: String? { get }
}

// MARK: - Generic Credential Keychain Store (Schedule & ITB Tokens)

public enum ScheduleCredentialStoreError: LocalizedError, Equatable, Sendable {
    case keychainStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .keychainStatus(let status):
            return "macOS Keychain operation failed (status \(status))."
        }
    }
}

public protocol ScheduleCredentialStore: Sendable {
    func save(_ data: Data, service: String, account: String) throws
    func load(service: String, account: String) throws -> Data?
    func delete(service: String, account: String) throws
}

public final class KeychainScheduleCredentialStore: ScheduleCredentialStore {
    public init() {}

    public func save(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw ScheduleCredentialStoreError.keychainStatus(addStatus)
            }
            return
        }

        throw ScheduleCredentialStoreError.keychainStatus(updateStatus)
    }

    public func load(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw ScheduleCredentialStoreError.keychainStatus(status)
        }
        return item as? Data
    }

    public func delete(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ScheduleCredentialStoreError.keychainStatus(status)
        }
    }
}

public final class InMemoryScheduleCredentialStore: ScheduleCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    public init() {}

    private func compositeKey(service: String, account: String) -> String {
        "\(service)::\(account)"
    }

    public func save(_ data: Data, service: String, account: String) throws {
        lock.lock()
        storage[compositeKey(service: service, account: account)] = data
        lock.unlock()
    }

    public func load(service: String, account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[compositeKey(service: service, account: account)]
    }

    public func delete(service: String, account: String) throws {
        lock.lock()
        storage.removeValue(forKey: compositeKey(service: service, account: account))
        lock.unlock()
    }
}

// MARK: - Schedule Diagnostics & Weekly Display State

public struct ScheduleParseDiagnostics: Codable, Equatable, Sendable {
    public let tableCount: Int
    public let rowCount: Int
    public let parsedSessionCount: Int
    public let semesterLabel: String?
    public let usedContentEndpoint: Bool

    public init(
        tableCount: Int,
        rowCount: Int,
        parsedSessionCount: Int,
        semesterLabel: String? = nil,
        usedContentEndpoint: Bool = true
    ) {
        self.tableCount = max(0, tableCount)
        self.rowCount = max(0, rowCount)
        self.parsedSessionCount = max(0, parsedSessionCount)
        self.semesterLabel = Self.sanitizeSemesterLabel(semesterLabel)
        self.usedContentEndpoint = usedContentEndpoint
    }

    public static func sanitizeSemesterLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        let lower = collapsed.lowercased()
        if lower.contains("pilih") || lower == "-" || lower == "--" {
            return nil
        }
        // Strip long digit sequences (e.g. NIM/student ID) and emails
        let noLongDigits = collapsed.replacingOccurrences(
            of: #"\b\d{6,}\b"#,
            with: "",
            options: .regularExpression
        )
        let noEmail = noLongDigits.replacingOccurrences(
            of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            with: "",
            options: .regularExpression
        )
        let cleaned = noEmail
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(48))
    }
}

public enum ScheduleViewScope: String, CaseIterable, Equatable, Sendable {
    case today
    case week
}

public struct WeeklyScheduleDisplayState: Equatable, Sendable {
    public var scope: ScheduleViewScope
    public var selectedWeekday: Int?
    public let todayWeekday: Int
    public let sessions: [ClassSession]
    public let isSynced: Bool
    public let lastSyncedAt: Date?
    public let campusName: String
    public let providerName: String
    public let semesterLabel: String?
    public let diagnostics: ScheduleParseDiagnostics?

    public init(
        scope: ScheduleViewScope = .today,
        selectedWeekday: Int? = nil,
        todayWeekday: Int = Calendar.current.component(.weekday, from: Date()),
        sessions: [ClassSession],
        isSynced: Bool,
        lastSyncedAt: Date? = nil,
        campusName: String,
        providerName: String,
        semesterLabel: String? = nil,
        diagnostics: ScheduleParseDiagnostics? = nil
    ) {
        self.scope = scope
        self.selectedWeekday = selectedWeekday ?? (scope == .today ? todayWeekday : nil)
        self.todayWeekday = todayWeekday
        self.sessions = sessions
        self.isSynced = isSynced
        self.lastSyncedAt = lastSyncedAt
        self.campusName = campusName
        self.providerName = providerName
        self.semesterLabel = ScheduleParseDiagnostics.sanitizeSemesterLabel(semesterLabel ?? diagnostics?.semesterLabel)
        self.diagnostics = diagnostics
    }

    public var showsWeeklySwitcher: Bool { true }
    public var showsSyncNowAction: Bool { true }
    public var availableWeekdays: [Int] { [2, 3, 4, 5, 6, 7] }

    public var filteredSessions: [ClassSession] {
        if scope == .week && selectedWeekday == nil {
            return sessions
        }
        let target = selectedWeekday ?? todayWeekday
        return sessions.filter { $0.weekday == target }
    }

    public mutating func selectScope(_ newScope: ScheduleViewScope) {
        scope = newScope
        switch newScope {
        case .today:
            selectedWeekday = todayWeekday
        case .week:
            selectedWeekday = nil
        }
    }

    public mutating func selectWeekday(_ weekday: Int?) {
        selectedWeekday = weekday
        scope = (weekday == nil) ? .week : .today
    }

    public func statusSummaryText(isID: Bool) -> String {
        var parts = [campusName, providerName]
        if let semesterLabel, !semesterLabel.isEmpty {
            parts.append(semesterLabel)
        } else if !isSynced {
            parts.append(isID ? "Belum sinkron" : "Not synced")
        }
        return parts.joined(separator: " · ")
    }

    public func diagnosticsSummaryText(isID: Bool) -> String? {
        guard let diagnostics else { return nil }
        if isID {
            return "\(diagnostics.tableCount) tabel · \(diagnostics.rowCount) baris"
        }
        return "\(diagnostics.tableCount) \(diagnostics.tableCount == 1 ? "table" : "tables") · \(diagnostics.rowCount) \(diagnostics.rowCount == 1 ? "row" : "rows")"
    }
}

// MARK: - Schedule Offline JSON Cache

public struct ScheduleCachePayload: Codable, Equatable, Sendable {
    public let campusID: String
    public let providerName: String
    public let accountLabel: String
    public let sessions: [ClassSession]
    public let syncedAt: Date
    public let diagnostics: ScheduleParseDiagnostics?

    enum CodingKeys: String, CodingKey {
        case campusID
        case providerName
        case accountLabel
        case sessions
        case syncedAt
        case diagnostics
    }

    public init(
        campusID: String,
        providerName: String,
        accountLabel: String,
        sessions: [ClassSession],
        syncedAt: Date,
        diagnostics: ScheduleParseDiagnostics? = nil
    ) {
        self.campusID = campusID
        self.providerName = providerName
        self.accountLabel = accountLabel
        self.sessions = sessions
        self.syncedAt = syncedAt
        self.diagnostics = diagnostics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.campusID = try c.decode(String.self, forKey: .campusID)
        self.providerName = try c.decode(String.self, forKey: .providerName)
        self.accountLabel = try c.decode(String.self, forKey: .accountLabel)
        self.sessions = try c.decode([ClassSession].self, forKey: .sessions)
        self.syncedAt = try c.decode(Date.self, forKey: .syncedAt)
        self.diagnostics = try c.decodeIfPresent(ScheduleParseDiagnostics.self, forKey: .diagnostics)
    }
}

/// Persists non-secret class schedules in `~/Library/Application Support/LumiLite/`.
public final class ScheduleOfflineCache: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
    }

    public func fileURL(for campusID: String) -> URL {
        let slug = campusID.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return directoryURL.appendingPathComponent("schedule-cache-\(slug).json")
    }

    public func save(_ payload: ScheduleCachePayload) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        let target = fileURL(for: payload.campusID)
        try? data.write(to: target, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    public func load(for campusID: String) -> ScheduleCachePayload? {
        let url = fileURL(for: campusID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ScheduleCachePayload.self, from: data)
    }

    public func clear(for campusID: String) {
        try? FileManager.default.removeItem(at: fileURL(for: campusID))
    }
}

// MARK: - Official Campus Logo Asset Resolver

@MainActor
public final class CampusLogoAssetResolver {
    public static let shared = CampusLogoAssetResolver()

    private var cache: [String: NSImage] = [:]

    public init() {}

    public static func fileStem(for campusID: String) -> String? {
        switch campusID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ui":
            return "ui-logo"
        case "ugm":
            return "ugm-logo"
        case "itb":
            return "itb-logo"
        default:
            return nil
        }
    }

    public func resolveURL(
        for campusID: String,
        bundle: Bundle = .main,
        searchDirectories: [URL] = []
    ) -> URL? {
        guard let stem = Self.fileStem(for: campusID) else { return nil }
        let fileName = "\(stem).png"

        if let bundled = bundle.url(forResource: stem, withExtension: "png", subdirectory: "CampusLogos") {
            return bundled
        }
        if let resURL = bundle.resourceURL?.appendingPathComponent("CampusLogos").appendingPathComponent(fileName),
           FileManager.default.fileExists(atPath: resURL.path) {
            return resURL
        }

        for dir in searchDirectories {
            let direct = dir.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let nested = dir.appendingPathComponent("CampusLogos").appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: nested.path) {
                return nested
            }
        }

        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/CampusLogos/\(fileName)")
        if FileManager.default.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }

        // Fallback to repository root relative to this source file during swift run / swift test.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Schedule
            .deletingLastPathComponent() // LumiLiteCore
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Repo root
        let repoCandidate = sourceRoot.appendingPathComponent("Resources/CampusLogos/\(fileName)")
        if FileManager.default.fileExists(atPath: repoCandidate.path) {
            return repoCandidate
        }

        return nil
    }

    public func image(
        for campusID: String,
        bundle: Bundle = .main,
        searchDirectories: [URL] = []
    ) -> NSImage? {
        let key = campusID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if searchDirectories.isEmpty, bundle == .main, let cached = cache[key] {
            return cached
        }
        guard let url = resolveURL(for: key, bundle: bundle, searchDirectories: searchDirectories),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        if searchDirectories.isEmpty, bundle == .main {
            cache[key] = image
        }
        return image
    }

    public func clearCache() {
        cache.removeAll()
    }
}
