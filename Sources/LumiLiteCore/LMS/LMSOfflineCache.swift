import Foundation

/// Non-secret offline cache payload for LMS deadlines (never stores tokens or passwords).
public struct LMSCachePayload: Codable, Equatable, Sendable {
    public let campus: CampusProfile
    public let accountLabel: String
    public let fullName: String?
    public let deadlines: [AcademicDeadline]
    public let syncedAt: Date

    public init(
        campus: CampusProfile,
        accountLabel: String,
        fullName: String? = nil,
        deadlines: [AcademicDeadline],
        syncedAt: Date
    ) {
        self.campus = campus
        self.accountLabel = accountLabel
        self.fullName = fullName
        self.deadlines = deadlines
        self.syncedAt = syncedAt
    }
}

/// Persists non-secret LMS deadlines in `~/Library/Application Support/LumiLite/`
/// so deadlines appear immediately on launch and remain visible offline.
public final class LMSOfflineCache: Sendable {
    private let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.directoryURL = appSupport.appendingPathComponent("LumiLite", isDirectory: true)
        }
    }

    public func fileURL(for campus: CampusProfile) -> URL {
        directoryURL.appendingPathComponent("lms-cache-\(campus.rawValue).json")
    }

    public func save(_ payload: LMSCachePayload) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directoryURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL(for: payload.campus), options: [.atomic])
    }

    public func load(for campus: CampusProfile) -> LMSCachePayload? {
        let url = fileURL(for: campus)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LMSCachePayload.self, from: data)
    }

    public func clear(for campus: CampusProfile) {
        try? FileManager.default.removeItem(at: fileURL(for: campus))
    }
}
