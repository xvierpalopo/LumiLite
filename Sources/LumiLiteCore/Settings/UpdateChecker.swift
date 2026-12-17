import Foundation
import Observation

// MARK: - Semantic version

/// SemVer 2.0 value (`v1.2.3-beta.1+build`). Missing minor/patch count as 0; build metadata is ignored.
public struct SemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int = 0, patch: Int = 0, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let plus = text.firstIndex(of: "+") { text = String(text[..<plus]) }
        guard !text.isEmpty else { return nil }

        var core = text
        var pre: [String] = []
        if let dash = text.firstIndex(of: "-") {
            core = String(text[..<dash])
            let tail = String(text[text.index(after: dash)...])
            pre = tail.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !pre.isEmpty, !pre.contains(where: { $0.isEmpty }) else { return nil }
        }

        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber), let value = Int(part) else { return nil }
            numbers.append(value)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2], prerelease: pre)
    }

    public var isPrerelease: Bool { !prerelease.isEmpty }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? base : base + "-" + prerelease.joined(separator: ".")
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        // A version without prerelease ranks above one with it (1.0.0-beta < 1.0.0).
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true), (true, false): return false
        case (false, true): return true
        case (false, false): break
        }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            switch (Int(a), Int(b)) {
            case let (x?, y?): return x < y
            case (_?, nil): return true      // numeric identifiers rank below alphanumeric
            case (nil, _?): return false
            case (nil, nil): return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

// MARK: - Release model

public struct ReleaseInfo: Codable, Equatable, Sendable {
    public var tagName: String
    public var name: String
    public var notes: String
    public var pageURL: URL
    public var dmgURL: URL?
    public var isPrerelease: Bool
    public var publishedAt: Date?

    public init(tagName: String, name: String, notes: String, pageURL: URL, dmgURL: URL?, isPrerelease: Bool, publishedAt: Date?) {
        self.tagName = tagName
        self.name = name
        self.notes = notes
        self.pageURL = pageURL
        self.dmgURL = dmgURL
        self.isPrerelease = isPrerelease
        self.publishedAt = publishedAt
    }

    public var version: SemanticVersion? { SemanticVersion(tagName) }

    /// Plain-text summary of the release notes: markdown markers stripped, at most `maxLines` lines / `maxCharacters`.
    public func notesSummary(maxLines: Int = 6, maxCharacters: Int = 480) -> String {
        let lines = notes
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespaces)
                while let first = s.first, "#>".contains(first) { s.removeFirst() }
                if s.hasPrefix("* ") || s.hasPrefix("- ") || s.hasPrefix("+ ") { s = "• " + s.dropFirst(2) }
                s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
                return s.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty && !$0.allSatisfy { "-=*_|: ".contains($0) } }
        var summary = lines.prefix(maxLines).joined(separator: "\n")
        if summary.count > maxCharacters {
            summary = String(summary.prefix(maxCharacters - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        } else if lines.count > maxLines {
            summary += "\n…"
        }
        return summary
    }
}

// MARK: - GitHub Releases parsing

public enum GitHubReleaseParser {
    public static let owner = "xvierpalopo"
    public static let repo = "LumiLite"
    public static let latestURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    public static let listURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=10")!
    public static let releasesPageURL = URL(string: "https://github.com/\(owner)/\(repo)/releases")!

    private struct RawAsset: Decodable {
        let name: String
        let browser_download_url: String
    }

    private struct RawRelease: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
        let published_at: String?
        let assets: [RawAsset]?
    }

    /// Only links into this repo on github.com are trusted, so the app never opens a URL an API response invents.
    public static func trustedURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), url.scheme == "https",
              url.host?.lowercased() == "github.com",
              url.path.lowercased().hasPrefix("/\(owner)/\(repo)/".lowercased()) else { return nil }
        return url
    }

    public static func parseRelease(_ data: Data) throws -> ReleaseInfo? {
        let raw = try JSONDecoder().decode(RawRelease.self, from: data)
        return convert(raw)
    }

    public static func parseReleaseList(_ data: Data) throws -> [ReleaseInfo] {
        try JSONDecoder().decode([RawRelease].self, from: data).compactMap(convert)
    }

    /// Newest usable release from a list: drafts and unparsable tags are skipped; prereleases only if `includePrereleases`
    /// or when no stable release exists at all.
    public static func newest(in releases: [ReleaseInfo], includePrereleases: Bool) -> ReleaseInfo? {
        let versioned = releases.compactMap { r in r.version.map { (r, $0) } }
        let stable = versioned.filter { !$0.0.isPrerelease && !$0.1.isPrerelease }
        let pool = (includePrereleases || stable.isEmpty) ? versioned : stable
        return pool.max { $0.1 < $1.1 }?.0
    }

    private static func convert(_ raw: RawRelease) -> ReleaseInfo? {
        guard raw.draft != true, let page = trustedURL(raw.html_url) else { return nil }
        let dmg = raw.assets?
            .first { $0.name.lowercased().hasSuffix(".dmg") && trustedURL($0.browser_download_url) != nil }
            .flatMap { trustedURL($0.browser_download_url) }
        let date = raw.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }
        let title = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReleaseInfo(
            tagName: raw.tag_name,
            name: (title?.isEmpty == false ? title! : raw.tag_name),
            notes: raw.body ?? "",
            pageURL: page,
            dmgURL: dmg,
            isPrerelease: raw.prerelease == true,
            publishedAt: date
        )
    }
}

// MARK: - Status

public enum UpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case available(ReleaseInfo)
    case noRelease
    case offline
    case failed(String)

    /// Lumi Settings › Updates wording.
    public func title(currentVersion: String) -> String {
        switch self {
        case .idle: return "Version \(currentVersion)"
        case .checking: return "Checking…"
        case .upToDate: return "You're up to date"
        case .available(let release): return "v\(release.version?.description ?? release.tagName) available"
        case .noRelease: return "No release published yet"
        case .offline: return "You're offline"
        case .failed(let message): return message
        }
    }
}

// MARK: - Checker

/// On-demand update check against GitHub Releases. No timers: it runs only when asked (button, or once when the
/// Updates page opens and the last check is older than `cacheLifetime`).
@MainActor
@Observable
public final class UpdateChecker {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public private(set) var status: UpdateStatus = .idle
    public private(set) var lastChecked: Date?
    public let currentVersionString: String

    public static let cacheLifetime: TimeInterval = 30 * 60
    private static let cacheKey = "lumilite.updates.cache.v1"

    private struct Cache: Codable {
        var checkedAt: Date
        var release: ReleaseInfo?
        var currentVersion: String
    }

    private let fetch: Fetch
    private let defaults: UserDefaults
    private let now: () -> Date
    private var inFlight: Task<Void, Never>?

    public init(
        currentVersion: String? = nil,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fetch: Fetch? = nil
    ) {
        let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        self.currentVersionString = currentVersion ?? bundleVersion ?? "0.0.0"
        self.defaults = defaults
        self.now = now
        self.fetch = fetch ?? { request in try await URLSession.shared.data(for: request) }
        restoreCache()
    }

    public var currentVersion: SemanticVersion? { SemanticVersion(currentVersionString) }

    public var availableRelease: ReleaseInfo? {
        if case .available(let release) = status { return release }
        return nil
    }

    /// Called when the Updates page appears: checks once if there is no fresh cached answer.
    public func checkIfStale() {
        if let lastChecked, now().timeIntervalSince(lastChecked) < Self.cacheLifetime, status != .idle { return }
        check()
    }

    public func check() {
        guard inFlight == nil else { return }
        status = .checking
        inFlight = Task { [weak self] in
            guard let self else { return }
            let (result, release) = await self.resolveStatus()
            self.status = result
            self.inFlight = nil
            switch result {
            case .upToDate, .available, .noRelease:
                self.lastChecked = self.now()
                self.saveCache(release: release)
            default:
                break
            }
        }
    }

    /// Waits for an in-flight check (tests).
    public func waitForCheck() async { await inFlight?.value }

    // MARK: Internals

    private func resolveStatus() async -> (UpdateStatus, ReleaseInfo?) {
        guard let current = currentVersion else { return (.failed("Unknown app version"), nil) }
        do {
            let release: ReleaseInfo?
            switch try await get(GitHubReleaseParser.latestURL) {
            case .ok(let data):
                let latest = try GitHubReleaseParser.parseRelease(data)
                // On a beta build also look at prereleases, which `/latest` never returns.
                if current.isPrerelease, case .ok(let listData) = try await get(GitHubReleaseParser.listURL) {
                    var all = try GitHubReleaseParser.parseReleaseList(listData)
                    if let latest { all.append(latest) }
                    release = GitHubReleaseParser.newest(in: all, includePrereleases: true)
                } else {
                    release = latest
                }
            case .notFound:
                // `/latest` is 404 while only prereleases exist.
                guard case .ok(let listData) = try await get(GitHubReleaseParser.listURL) else { return (.noRelease, nil) }
                release = GitHubReleaseParser.newest(in: try GitHubReleaseParser.parseReleaseList(listData), includePrereleases: true)
            }
            return (Self.compare(current: current, release: release), release)
        } catch let error as UpdateCheckError {
            return (error.status, nil)
        } catch let error as URLError {
            if error.code == .cancelled { return (status, availableRelease) }
            return (Self.isOffline(error) ? .offline : .failed("Couldn't check for updates"), nil)
        } catch {
            if error is CancellationError { return (status, availableRelease) }
            return (.failed("Couldn't read the release info"), nil)
        }
    }

    public static func compare(current: SemanticVersion, release: ReleaseInfo?) -> UpdateStatus {
        guard let release, let version = release.version else { return .noRelease }
        return version > current ? .available(release) : .upToDate
    }

    public static func isOffline(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
             .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
            return true
        default:
            return false
        }
    }

    private enum Response { case ok(Data), notFound }

    private struct UpdateCheckError: Error {
        let status: UpdateStatus
    }

    private func get(_ url: URL) async throws -> Response {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("LumiLite-UpdateChecker", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        guard let http = response as? HTTPURLResponse else { throw UpdateCheckError(status: .failed("Couldn't check for updates")) }
        switch http.statusCode {
        case 200: return .ok(data)
        case 404: return .notFound
        case 403, 429: throw UpdateCheckError(status: .failed("GitHub is busy. Try again in a few minutes"))
        default: throw UpdateCheckError(status: .failed("Couldn't check for updates (HTTP \(http.statusCode))"))
        }
    }

    private func restoreCache() {
        guard let data = defaults.data(forKey: Self.cacheKey),
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.currentVersion == currentVersionString,
              let current = currentVersion else { return }
        lastChecked = cache.checkedAt
        status = Self.compare(current: current, release: cache.release)
    }

    private func saveCache(release: ReleaseInfo?) {
        guard let lastChecked else { return }
        let cache = Cache(checkedAt: lastChecked, release: release, currentVersion: currentVersionString)
        if let data = try? JSONEncoder().encode(cache) { defaults.set(data, forKey: Self.cacheKey) }
    }
}
