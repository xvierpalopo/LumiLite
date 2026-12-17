import Foundation

// MARK: - HTTP Transport Abstraction

public protocol SocialHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: SocialHTTPTransport {}

// MARK: - Sendable JSON Value (for Phoenix & Defensive PostgREST Payloads)

public enum SocialJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: SocialJSONValue])
    case array([SocialJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolVal = try? container.decode(Bool.self) {
            self = .bool(boolVal)
        } else if let intVal = try? container.decode(Int.self) {
            self = .int(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .double(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else if let arrayVal = try? container.decode([SocialJSONValue].self) {
            self = .array(arrayVal)
        } else if let objectVal = try? container.decode([String: SocialJSONValue].self) {
            self = .object(objectVal)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(v)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var objectValue: [String: SocialJSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    public var arrayValue: [SocialJSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
}

// MARK: - API Config

public struct SeeLumiAPIConfig: Equatable, Sendable {
    public static let defaultBaseURL = URL(string: "https://api.seelumi.dev")!
    public static let defaultPublishableKey = "sb_publishable_ZCTax-CfakEhYc6lRBjs1w_T0p6EkFM"

    public let baseURL: URL
    public let publishableKey: String

    public init(
        baseURL: URL = SeeLumiAPIConfig.defaultBaseURL,
        publishableKey: String? = nil
    ) {
        self.baseURL = baseURL
        if let publishableKey {
            self.publishableKey = publishableKey
        } else {
            let envKey = ProcessInfo.processInfo.environment["SEELUMI_PUBLISHABLE_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.publishableKey = (envKey?.isEmpty == false) ? envKey! : Self.defaultPublishableKey
        }
    }

    public var restURL: URL {
        baseURL.appendingPathComponent("rest/v1")
    }

    public var authURL: URL {
        baseURL.appendingPathComponent("auth/v1")
    }

    public var storageURL: URL {
        baseURL.appendingPathComponent("storage/v1")
    }

    public func realtimeWebSocketURL(vsn: String = "2.0.0") -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        switch components.scheme?.lowercased() {
        case "http":
            components.scheme = "ws"
        default:
            components.scheme = "wss"
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(basePath)/realtime/v1/websocket"
        var queryItems: [URLQueryItem] = []
        if !publishableKey.isEmpty {
            queryItems.append(URLQueryItem(name: "apikey", value: publishableKey))
        }
        queryItems.append(URLQueryItem(name: "vsn", value: vsn))
        components.queryItems = queryItems
        return components.url ?? URL(string: "wss://api.seelumi.dev/realtime/v1/websocket?vsn=\(vsn)")!
    }
}

// MARK: - Date Codec

public enum SocialDateCodec {
    public static let offlineEpochISO8601 = "1970-01-01T00:00:00.000Z"

    public static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func parseISO8601(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }

        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFraction.date(from: trimmed) {
            return parsed
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let parsed = standard.date(from: trimmed) {
            return parsed
        }

        // Handle PostgreSQL microseconds or space separator ("2026-12-14 06:30:00.123456+00:00")
        let normalized = trimmed.replacingOccurrences(of: " ", with: "T")
        if let parsed = withFraction.date(from: normalized) {
            return parsed
        }
        if let parsed = standard.date(from: normalized) {
            return parsed
        }

        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd"
        ] {
            fallback.dateFormat = format
            if let parsed = fallback.date(from: normalized) {
                return parsed
            }
        }
        return nil
    }

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func date(fromDayKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return calendar.date(from: comps)
    }

    public static func monthStartDayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        return String(format: "%04d-%02d-01", year, month)
    }
}

// MARK: - Privacy & Auth Models

public struct SocialPrivacySettings: Codable, Equatable, Sendable {
    public var shareStudy: Bool
    public var shareSsoName: Bool
    public var shareActivity: Bool
    public var readReceipts: Bool

    public init(
        shareStudy: Bool = false,
        shareSsoName: Bool = false,
        shareActivity: Bool = false,
        readReceipts: Bool = true
    ) {
        self.shareStudy = shareStudy
        self.shareSsoName = shareSsoName
        self.shareActivity = shareActivity
        self.readReceipts = readReceipts
    }

    private enum CodingKeys: String, CodingKey {
        case shareStudy
        case shareSsoName
        case shareActivity
        case readReceipts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.shareStudy = (try? container.decodeIfPresent(Bool.self, forKey: .shareStudy)) ?? false
        self.shareSsoName = (try? container.decodeIfPresent(Bool.self, forKey: .shareSsoName)) ?? false
        self.shareActivity = (try? container.decodeIfPresent(Bool.self, forKey: .shareActivity)) ?? false
        self.readReceipts = (try? container.decodeIfPresent(Bool.self, forKey: .readReceipts)) ?? true
    }
}

public struct SocialSession: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let tokenType: String
    public let expiresAt: Date
    public let userId: String
    public let email: String?

    public init(
        accessToken: String,
        refreshToken: String,
        tokenType: String = "bearer",
        expiresAt: Date,
        userId: String,
        email: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.userId = userId
        self.email = email
    }

    public func isExpired(now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        expiresAt.timeIntervalSince(now) <= leeway
    }

    private enum CodingKeys: String, CodingKey {
        case accessToken
        case refreshToken
        case tokenType
        case expiresAt
        case userId
        case email
        case access_token
        case refresh_token
        case token_type
        case expires_at
        case expires_in
        case user
    }

    private struct GoTrueUserDTO: Decodable {
        let id: String?
        let email: String?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let token = (try? container.decodeIfPresent(String.self, forKey: .accessToken))
            ?? (try? container.decodeIfPresent(String.self, forKey: .access_token))
            ?? ""
        guard !token.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .access_token,
                in: container,
                debugDescription: "Missing access token in SocialSession."
            )
        }
        self.accessToken = token
        self.refreshToken = (try? container.decodeIfPresent(String.self, forKey: .refreshToken))
            ?? (try? container.decodeIfPresent(String.self, forKey: .refresh_token))
            ?? ""
        self.tokenType = (try? container.decodeIfPresent(String.self, forKey: .tokenType))
            ?? (try? container.decodeIfPresent(String.self, forKey: .token_type))
            ?? "bearer"

        if let dateVal = try? container.decodeIfPresent(Date.self, forKey: .expiresAt) {
            self.expiresAt = dateVal
        } else if let epoch = try? container.decodeIfPresent(Double.self, forKey: .expires_at) {
            self.expiresAt = Date(timeIntervalSince1970: epoch)
        } else if let expiresIn = try? container.decodeIfPresent(Double.self, forKey: .expires_in) {
            self.expiresAt = Date().addingTimeInterval(expiresIn)
        } else if let isoStr = try? container.decodeIfPresent(String.self, forKey: .expiresAt),
                  let parsed = SocialDateCodec.parseISO8601(isoStr) {
            self.expiresAt = parsed
        } else {
            self.expiresAt = Date().addingTimeInterval(3600)
        }

        let userDTO = try? container.decodeIfPresent(GoTrueUserDTO.self, forKey: .user)
        self.userId = (try? container.decodeIfPresent(String.self, forKey: .userId))
            ?? userDTO?.id
            ?? ""
        self.email = (try? container.decodeIfPresent(String.self, forKey: .email))
            ?? userDTO?.email
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accessToken, forKey: .accessToken)
        try container.encode(refreshToken, forKey: .refreshToken)
        try container.encode(tokenType, forKey: .tokenType)
        try container.encode(expiresAt, forKey: .expiresAt)
        try container.encode(userId, forKey: .userId)
        try container.encodeIfPresent(email, forKey: .email)
    }
}

public enum SocialAccountMode: Equatable, Sendable {
    case signedOut
    case signedIn(userId: String, email: String?)
    case localStudyOnly(reason: String)

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    public var isLocalOnly: Bool {
        if case .localStudyOnly = self { return true }
        return false
    }
}

// MARK: - Profile & Presence Models

public enum SocialPresenceState: String, Codable, Equatable, Sendable, CaseIterable {
    case online
    case idle
    case dnd
    case invisible
    case offline

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = ((try? container.decode(String.self)) ?? "").lowercased()
        self = SocialPresenceState(rawValue: raw) ?? .offline
    }
}

public struct SocialProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var username: String
    public var displayName: String
    public var avatarEmoji: String?
    public var avatarColor: String?
    public var avatarURL: URL?
    public var status: String?
    public var presence: SocialPresenceState
    public var lastSeen: Date?
    public var ssoName: String?

    public init(
        id: String,
        username: String = "",
        displayName: String = "",
        avatarEmoji: String? = nil,
        avatarColor: String? = nil,
        avatarURL: URL? = nil,
        status: String? = nil,
        presence: SocialPresenceState = .offline,
        lastSeen: Date? = nil,
        ssoName: String? = nil
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarEmoji = avatarEmoji
        self.avatarColor = avatarColor
        self.avatarURL = avatarURL
        self.status = status
        self.presence = presence
        self.lastSeen = lastSeen
        self.ssoName = ssoName
    }

    public var effectiveDisplayName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return user.isEmpty ? "Lumi User" : user
    }

    /// Per lumi-social-spec.md §4.2: offline if presence == invisible or last_seen older than 3 minutes (180s).
    public func effectivePresence(now: Date = Date(), offlineThreshold: TimeInterval = 180) -> SocialPresenceState {
        if presence == .invisible || presence == .offline {
            return .offline
        }
        guard let lastSeen else {
            return .offline
        }
        if now.timeIntervalSince(lastSeen) > offlineThreshold {
            return .offline
        }
        return presence
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case username
        case displayName
        case display_name
        case avatarEmoji
        case avatar_emoji
        case avatarColor
        case avatar_color
        case avatarURL
        case avatar_url
        case status
        case presence
        case lastSeen
        case last_seen
        case ssoName
        case sso_name
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        self.username = (try? container.decodeIfPresent(String.self, forKey: .username)) ?? ""
        self.displayName = (try? container.decodeIfPresent(String.self, forKey: .displayName))
            ?? (try? container.decodeIfPresent(String.self, forKey: .display_name))
            ?? self.username
        self.avatarEmoji = (try? container.decodeIfPresent(String.self, forKey: .avatarEmoji))
            ?? (try? container.decodeIfPresent(String.self, forKey: .avatar_emoji))
        self.avatarColor = (try? container.decodeIfPresent(String.self, forKey: .avatarColor))
            ?? (try? container.decodeIfPresent(String.self, forKey: .avatar_color))
        let rawURL = (try? container.decodeIfPresent(String.self, forKey: .avatarURL))
            ?? (try? container.decodeIfPresent(String.self, forKey: .avatar_url))
        self.avatarURL = rawURL.flatMap { URL(string: $0) }
        self.status = try? container.decodeIfPresent(String.self, forKey: .status)
        self.presence = (try? container.decodeIfPresent(SocialPresenceState.self, forKey: .presence)) ?? .offline

        if let dateVal = try? container.decodeIfPresent(Date.self, forKey: .lastSeen) {
            self.lastSeen = dateVal
        } else if let iso = (try? container.decodeIfPresent(String.self, forKey: .last_seen))
            ?? (try? container.decodeIfPresent(String.self, forKey: .lastSeen)) {
            self.lastSeen = SocialDateCodec.parseISO8601(iso)
        } else {
            self.lastSeen = nil
        }

        self.ssoName = (try? container.decodeIfPresent(String.self, forKey: .ssoName))
            ?? (try? container.decodeIfPresent(String.self, forKey: .sso_name))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(username, forKey: .username)
        try container.encode(displayName, forKey: .display_name)
        try container.encodeIfPresent(avatarEmoji, forKey: .avatar_emoji)
        try container.encodeIfPresent(avatarColor, forKey: .avatar_color)
        try container.encodeIfPresent(avatarURL?.absoluteString, forKey: .avatar_url)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encode(presence.rawValue, forKey: .presence)
        if let lastSeen {
            try container.encode(SocialDateCodec.formatISO8601(lastSeen), forKey: .last_seen)
        }
    }
}

public enum FriendshipStatus: String, Codable, Equatable, Sendable {
    case pending
    case accepted
    case unknown

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = ((try? container.decode(String.self)) ?? "").lowercased()
        self = FriendshipStatus(rawValue: raw) ?? .unknown
    }
}

public struct FriendPresence: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var state: String
    public var label: String?
    public var startedAt: Date?
    public var todayMinutes: Int
    public var groupId: String?

    public init(
        id: String,
        state: String = "idle",
        label: String? = nil,
        startedAt: Date? = nil,
        todayMinutes: Int = 0,
        groupId: String? = nil
    ) {
        self.id = id
        self.state = state
        self.label = label
        self.startedAt = startedAt
        self.todayMinutes = max(0, todayMinutes)
        self.groupId = groupId
    }

    public var isStudying: Bool {
        let lower = state.lowercased()
        return lower == "studying" || lower == "focus" || lower == "active"
    }

    /// Computes live elapsed study duration locally from `startedAt` with zero background timers.
    public func elapsedStudySeconds(at now: Date = Date()) -> TimeInterval {
        guard isStudying, let startedAt else { return 0 }
        return max(0, now.timeIntervalSince(startedAt))
    }

    public func formattedLiveDuration(at now: Date = Date()) -> String {
        let totalSec = Int(elapsedStudySeconds(at: now))
        let hours = totalSec / 3600
        let minutes = (totalSec % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(1, minutes))m"
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case state
        case label
        case since
        case startedAt
        case started_at
        case todayMin
        case todayMinutes
        case today_min
        case groupId
        case gid
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        self.state = (try? container.decodeIfPresent(String.self, forKey: .state)) ?? "idle"
        self.label = try? container.decodeIfPresent(String.self, forKey: .label)
        self.todayMinutes = max(
            0,
            (try? container.decodeIfPresent(Int.self, forKey: .todayMin))
                ?? (try? container.decodeIfPresent(Int.self, forKey: .todayMinutes))
                ?? (try? container.decodeIfPresent(Int.self, forKey: .today_min))
                ?? 0
        )
        self.groupId = (try? container.decodeIfPresent(String.self, forKey: .groupId))
            ?? (try? container.decodeIfPresent(String.self, forKey: .gid))

        if let sinceMs = try? container.decodeIfPresent(Double.self, forKey: .since) {
            self.startedAt = sinceMs > 10_000_000_000
                ? Date(timeIntervalSince1970: sinceMs / 1000.0)
                : Date(timeIntervalSince1970: sinceMs)
        } else if let sinceStr = try? container.decodeIfPresent(String.self, forKey: .since) {
            self.startedAt = SocialDateCodec.parseISO8601(sinceStr)
        } else if let startedStr = (try? container.decodeIfPresent(String.self, forKey: .started_at))
            ?? (try? container.decodeIfPresent(String.self, forKey: .startedAt)) {
            self.startedAt = SocialDateCodec.parseISO8601(startedStr)
        } else if let dateVal = try? container.decodeIfPresent(Date.self, forKey: .startedAt) {
            self.startedAt = dateVal
        } else {
            self.startedAt = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(state, forKey: .state)
        try container.encodeIfPresent(label, forKey: .label)
        if let startedAt {
            try container.encode(SocialDateCodec.formatISO8601(startedAt), forKey: .since)
        }
        try container.encode(todayMinutes, forKey: .todayMin)
        try container.encodeIfPresent(groupId, forKey: .gid)
    }
}

public struct FriendEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let requesterId: String
    public let addresseeId: String
    public var status: FriendshipStatus
    public var peerProfile: SocialProfile?
    public var activityText: String?
    public var activityUpdatedAt: Date?
    public var liveStudyPresence: FriendPresence?

    public init(
        id: String,
        requesterId: String,
        addresseeId: String,
        status: FriendshipStatus,
        peerProfile: SocialProfile? = nil,
        activityText: String? = nil,
        activityUpdatedAt: Date? = nil,
        liveStudyPresence: FriendPresence? = nil
    ) {
        self.id = id
        self.requesterId = requesterId
        self.addresseeId = addresseeId
        self.status = status
        self.peerProfile = peerProfile
        self.activityText = activityText
        self.activityUpdatedAt = activityUpdatedAt
        self.liveStudyPresence = liveStudyPresence
    }

    public func peerId(for currentUserId: String) -> String {
        requesterId == currentUserId ? addresseeId : requesterId
    }

    public func isIncomingRequest(for currentUserId: String) -> Bool {
        status == .pending && addresseeId == currentUserId
    }

    /// Per lumi-social-spec.md §3.2: activity status is considered fresh only within 10 minutes (600s).
    public func freshActivityText(now: Date = Date()) -> String? {
        guard let text = activityText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              let updatedAt = activityUpdatedAt,
              now.timeIntervalSince(updatedAt) <= 600 else {
            return nil
        }
        return text
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case requester
        case requesterId
        case addressee
        case addresseeId
        case status
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = try? container.decodeIfPresent(String.self, forKey: .id) {
            self.id = strId
        } else if let intId = try? container.decodeIfPresent(Int.self, forKey: .id) {
            self.id = String(intId)
        } else {
            self.id = UUID().uuidString
        }
        self.requesterId = (try? container.decodeIfPresent(String.self, forKey: .requester))
            ?? (try? container.decodeIfPresent(String.self, forKey: .requesterId))
            ?? ""
        self.addresseeId = (try? container.decodeIfPresent(String.self, forKey: .addressee))
            ?? (try? container.decodeIfPresent(String.self, forKey: .addresseeId))
            ?? ""
        self.status = (try? container.decodeIfPresent(FriendshipStatus.self, forKey: .status)) ?? .unknown
        self.peerProfile = nil
        self.activityText = nil
        self.activityUpdatedAt = nil
        self.liveStudyPresence = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(requesterId, forKey: .requester)
        try container.encode(addresseeId, forKey: .addressee)
        try container.encode(status.rawValue, forKey: .status)
    }
}

// MARK: - Study Tracking, Streak & Leaderboard Models

public enum StudyTimerMode: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case pomodoro
    case stopwatch

    public var id: String { rawValue }
}

public struct StudyDayRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(userId):\(day)" }
    public let userId: String
    public let day: String
    public var minutes: Int
    public var subjects: [String: Int]

    public init(
        userId: String = "local",
        day: String,
        minutes: Int,
        subjects: [String: Int] = [:]
    ) {
        self.userId = userId
        self.day = day
        self.minutes = max(0, minutes)
        self.subjects = subjects
    }

    /// Clamps minutes to `<= 960` per lumi-social-spec.md §3.3.
    public var clampedServerMinutes: Int {
        min(max(minutes, 0), 960)
    }

    private enum CodingKeys: String, CodingKey {
        case userId
        case user_id
        case day
        case minutes
        case subjects
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userId = (try? container.decodeIfPresent(String.self, forKey: .userId))
            ?? (try? container.decodeIfPresent(String.self, forKey: .user_id))
            ?? "local"
        self.day = (try? container.decodeIfPresent(String.self, forKey: .day)) ?? ""
        self.minutes = max(0, (try? container.decodeIfPresent(Int.self, forKey: .minutes)) ?? 0)
        self.subjects = (try? container.decodeIfPresent([String: Int].self, forKey: .subjects)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userId, forKey: .user_id)
        try container.encode(day, forKey: .day)
        try container.encode(minutes, forKey: .minutes)
        if !subjects.isEmpty {
            try container.encode(subjects, forKey: .subjects)
        }
    }
}

public struct StudySessionRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let userId: String
    public let mode: StudyTimerMode
    public let label: String
    public let startedAt: Date
    public let endedAt: Date?
    public let minutes: Int
    public let together: Bool
    public let groupId: String?
    public let note: String?

    public init(
        id: String = UUID().uuidString,
        userId: String = "local",
        mode: StudyTimerMode = .pomodoro,
        label: String,
        startedAt: Date,
        endedAt: Date? = nil,
        minutes: Int,
        together: Bool = false,
        groupId: String? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.mode = mode
        self.label = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.minutes = max(0, minutes)
        self.together = together
        self.groupId = groupId
        if let note {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            self.note = trimmed.isEmpty ? nil : String(trimmed.prefix(140))
        } else {
            self.note = nil
        }
    }

    /// Clamps minutes to `<= 600` per lumi-social-spec.md §3.3.
    public var clampedServerMinutes: Int {
        min(max(minutes, 0), 600)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case userId
        case user_id
        case mode
        case label
        case startedAt
        case started_at
        case endedAt
        case ended_at
        case minutes
        case together
        case groupId
        case gid
        case note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.userId = (try? container.decodeIfPresent(String.self, forKey: .userId))
            ?? (try? container.decodeIfPresent(String.self, forKey: .user_id))
            ?? "local"
        self.mode = (try? container.decodeIfPresent(StudyTimerMode.self, forKey: .mode)) ?? .pomodoro
        self.label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? "Study"
        if let dateVal = try? container.decodeIfPresent(Date.self, forKey: .startedAt) {
            self.startedAt = dateVal
        } else if let iso = (try? container.decodeIfPresent(String.self, forKey: .started_at))
            ?? (try? container.decodeIfPresent(String.self, forKey: .startedAt)),
                  let parsed = SocialDateCodec.parseISO8601(iso) {
            self.startedAt = parsed
        } else {
            self.startedAt = Date()
        }

        if let dateVal = try? container.decodeIfPresent(Date.self, forKey: .endedAt) {
            self.endedAt = dateVal
        } else if let iso = (try? container.decodeIfPresent(String.self, forKey: .ended_at))
            ?? (try? container.decodeIfPresent(String.self, forKey: .endedAt)) {
            self.endedAt = SocialDateCodec.parseISO8601(iso)
        } else {
            self.endedAt = nil
        }

        self.minutes = max(0, (try? container.decodeIfPresent(Int.self, forKey: .minutes)) ?? 0)
        self.together = (try? container.decodeIfPresent(Bool.self, forKey: .together)) ?? false
        self.groupId = (try? container.decodeIfPresent(String.self, forKey: .groupId))
            ?? (try? container.decodeIfPresent(String.self, forKey: .gid))
        self.note = try? container.decodeIfPresent(String.self, forKey: .note)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userId, forKey: .user_id)
        try container.encode(mode, forKey: .mode)
        try container.encode(label, forKey: .label)
        try container.encode(SocialDateCodec.formatISO8601(startedAt), forKey: .started_at)
        if let endedAt {
            try container.encode(SocialDateCodec.formatISO8601(endedAt), forKey: .ended_at)
        }
        try container.encode(minutes, forKey: .minutes)
        try container.encode(together, forKey: .together)
        try container.encodeIfPresent(groupId, forKey: .gid)
        try container.encodeIfPresent(note, forKey: .note)
    }
}

public struct DailyStudyPoint: Identifiable, Codable, Equatable, Sendable {
    public var id: String { day }
    public let day: String
    public let weekdayShort: String
    public let minutes: Int
    public let isToday: Bool

    public init(day: String, weekdayShort: String, minutes: Int, isToday: Bool) {
        self.day = day
        self.weekdayShort = weekdayShort
        self.minutes = max(0, minutes)
        self.isToday = isToday
    }
}

public struct StudyStreakStats: Equatable, Sendable {
    public let currentStreakDays: Int
    public let longestStreakDays: Int
    public let todayMinutes: Int
    public let weekMinutes: Int
    public let monthMinutes: Int
    public let last7Days: [DailyStudyPoint]

    public init(
        currentStreakDays: Int,
        longestStreakDays: Int,
        todayMinutes: Int,
        weekMinutes: Int,
        monthMinutes: Int,
        last7Days: [DailyStudyPoint]
    ) {
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.todayMinutes = todayMinutes
        self.weekMinutes = weekMinutes
        self.monthMinutes = monthMinutes
        self.last7Days = last7Days
    }

    public static func formatMinutes(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let rem = clamped % 60
        if hours > 0 && rem > 0 {
            return "\(hours)h \(rem)m"
        } else if hours > 0 {
            return "\(hours)h"
        }
        return "\(rem)m"
    }
}

public enum LeaderboardWindow: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case day
    case week
    case month

    public var id: String { rawValue }

    public var rollingDays: Int {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        }
    }
}

public struct LeaderboardEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String { userId }
    public let userId: String
    public let displayName: String
    public let username: String
    public let avatarEmoji: String?
    public let minutes: Int
    public let streakDays: Int
    public let rank: Int
    public let isCurrentUser: Bool

    public init(
        userId: String,
        displayName: String,
        username: String,
        avatarEmoji: String? = nil,
        minutes: Int,
        streakDays: Int,
        rank: Int,
        isCurrentUser: Bool = false
    ) {
        self.userId = userId
        self.displayName = displayName
        self.username = username
        self.avatarEmoji = avatarEmoji
        self.minutes = max(0, minutes)
        self.streakDays = max(0, streakDays)
        self.rank = max(1, rank)
        self.isCurrentUser = isCurrentUser
    }
}

/// Pure client-side leaderboard & streak calculator matching `lumi-social-spec.md` §3.3 (`nl`).
public enum StudyLeaderboardCalculator {
    public static func currentStreak(
        minutesByDay: [String: Int],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = SocialDateCodec.dayKey(for: todayStart, calendar: calendar)
        var cursor: Date
        if (minutesByDay[todayKey] ?? 0) > 0 {
            cursor = todayStart
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
                  (minutesByDay[SocialDateCodec.dayKey(for: yesterday, calendar: calendar)] ?? 0) > 0 {
            cursor = yesterday
        } else {
            return 0
        }

        var streak = 0
        while true {
            let key = SocialDateCodec.dayKey(for: cursor, calendar: calendar)
            guard (minutesByDay[key] ?? 0) > 0 else { break }
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    public static func longestStreak(
        minutesByDay: [String: Int],
        calendar: Calendar = .current
    ) -> Int {
        let activeDates = minutesByDay
            .filter { $0.value > 0 }
            .compactMap { SocialDateCodec.date(fromDayKey: $0.key, calendar: calendar) }
            .sorted()

        guard !activeDates.isEmpty else { return 0 }
        var longest = 1
        var current = 1
        for idx in 1..<activeDates.count {
            let prev = activeDates[idx - 1]
            let curr = activeDates[idx]
            let diff = calendar.dateComponents([.day], from: prev, to: curr).day ?? 0
            if diff == 1 {
                current += 1
                longest = max(longest, current)
            } else if diff > 1 {
                current = 1
            }
        }
        return longest
    }

    public static func compute(
        window: LeaderboardWindow,
        records: [StudyDayRecord],
        profiles: [String: SocialProfile],
        currentUserId: String,
        participantIds: [String]? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [LeaderboardEntry] {
        let todayStart = calendar.startOfDay(for: now)
        let cutoffDate = calendar.date(byAdding: .day, value: -(window.rollingDays - 1), to: todayStart) ?? todayStart
        let cutoffKey = SocialDateCodec.dayKey(for: cutoffDate, calendar: calendar)
        let todayKey = SocialDateCodec.dayKey(for: todayStart, calendar: calendar)

        var byUser: [String: [String: Int]] = [:]
        for record in records {
            byUser[record.userId, default: [:]][record.day, default: 0] += max(0, record.minutes)
        }

        let userSet: Set<String>
        if let participantIds {
            userSet = Set(participantIds)
        } else {
            userSet = Set(byUser.keys).union(profiles.keys)
        }

        let rawRows: [(userId: String, displayName: String, username: String, emoji: String?, minutes: Int, streak: Int)] = userSet.map { uid in
            let dayMap = byUser[uid] ?? [:]
            let totalMinutes = dayMap.reduce(0) { acc, pair in
                (pair.key >= cutoffKey && pair.key <= todayKey) ? acc + pair.value : acc
            }
            let streak = currentStreak(minutesByDay: dayMap, now: now, calendar: calendar)
            let profile = profiles[uid]
            let displayName = profile?.effectiveDisplayName ?? (uid == currentUserId ? "You" : uid)
            let username = profile?.username ?? ""
            return (uid, displayName, username, profile?.avatarEmoji, totalMinutes, streak)
        }

        let sorted = rawRows.sorted { lhs, rhs in
            if lhs.minutes != rhs.minutes { return lhs.minutes > rhs.minutes }
            if lhs.streak != rhs.streak { return lhs.streak > rhs.streak }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        return sorted.enumerated().map { idx, row in
            LeaderboardEntry(
                userId: row.userId,
                displayName: row.displayName,
                username: row.username,
                avatarEmoji: row.emoji,
                minutes: row.minutes,
                streakDays: row.streak,
                rank: idx + 1,
                isCurrentUser: row.userId == currentUserId
            )
        }
    }
}

// MARK: - Groups & Chat Models

public struct StudyGroup: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var emoji: String?
    public var color: String?
    public var avatarURL: URL?
    public var goalMinutes: Int?
    public var goalDays: Int?
    public var inviteCode: String?
    public var memberIds: [String]
    public var pendingInvite: Bool

    public init(
        id: String,
        name: String,
        emoji: String? = nil,
        color: String? = nil,
        avatarURL: URL? = nil,
        goalMinutes: Int? = nil,
        goalDays: Int? = nil,
        inviteCode: String? = nil,
        memberIds: [String] = [],
        pendingInvite: Bool = false
    ) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.color = color
        self.avatarURL = avatarURL
        self.goalMinutes = goalMinutes
        self.goalDays = goalDays
        self.inviteCode = inviteCode
        self.memberIds = memberIds
        self.pendingInvite = pendingInvite
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case emoji
        case color
        case avatarURL
        case avatar_url
        case goalMinutes
        case goal_min
        case goalDays
        case goal_days
        case inviteCode
        case invite_code
        case memberIds
        case pendingInvite
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = try? container.decodeIfPresent(String.self, forKey: .id) {
            self.id = strId
        } else if let intId = try? container.decodeIfPresent(Int.self, forKey: .id) {
            self.id = String(intId)
        } else {
            self.id = UUID().uuidString
        }
        self.name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? "Study Group"
        self.emoji = try? container.decodeIfPresent(String.self, forKey: .emoji)
        self.color = try? container.decodeIfPresent(String.self, forKey: .color)
        let rawURL = (try? container.decodeIfPresent(String.self, forKey: .avatarURL))
            ?? (try? container.decodeIfPresent(String.self, forKey: .avatar_url))
        self.avatarURL = rawURL.flatMap { URL(string: $0) }
        self.goalMinutes = (try? container.decodeIfPresent(Int.self, forKey: .goalMinutes))
            ?? (try? container.decodeIfPresent(Int.self, forKey: .goal_min))
        self.goalDays = (try? container.decodeIfPresent(Int.self, forKey: .goalDays))
            ?? (try? container.decodeIfPresent(Int.self, forKey: .goal_days))
        self.inviteCode = (try? container.decodeIfPresent(String.self, forKey: .inviteCode))
            ?? (try? container.decodeIfPresent(String.self, forKey: .invite_code))
        self.memberIds = (try? container.decodeIfPresent([String].self, forKey: .memberIds)) ?? []
        self.pendingInvite = (try? container.decodeIfPresent(Bool.self, forKey: .pendingInvite)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(emoji, forKey: .emoji)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(avatarURL?.absoluteString, forKey: .avatar_url)
        try container.encodeIfPresent(goalMinutes, forKey: .goal_min)
        try container.encodeIfPresent(goalDays, forKey: .goal_days)
        try container.encodeIfPresent(inviteCode, forKey: .invite_code)
        try container.encode(memberIds, forKey: .memberIds)
        try container.encode(pendingInvite, forKey: .pendingInvite)
    }
}

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let senderId: String
    public let recipientId: String?
    public let groupId: String?
    public let kind: String
    public let body: String
    public let replyToId: String?
    public let readAt: Date?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        senderId: String,
        recipientId: String? = nil,
        groupId: String? = nil,
        kind: String = "text",
        body: String,
        replyToId: String? = nil,
        readAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.senderId = senderId
        self.recipientId = recipientId
        self.groupId = groupId
        self.kind = kind
        self.body = String(body.prefix(2000))
        self.replyToId = replyToId
        self.readAt = readAt
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case sender
        case senderId
        case recipient
        case recipientId
        case group_id
        case groupId
        case kind
        case body
        case reply_to
        case replyToId
        case read_at
        case readAt
        case created_at
        case createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = try? container.decodeIfPresent(String.self, forKey: .id) {
            self.id = strId
        } else if let int64Id = try? container.decodeIfPresent(Int64.self, forKey: .id) {
            self.id = String(int64Id)
        } else {
            self.id = UUID().uuidString
        }
        self.senderId = (try? container.decodeIfPresent(String.self, forKey: .sender))
            ?? (try? container.decodeIfPresent(String.self, forKey: .senderId))
            ?? ""
        self.recipientId = (try? container.decodeIfPresent(String.self, forKey: .recipient))
            ?? (try? container.decodeIfPresent(String.self, forKey: .recipientId))
        self.groupId = (try? container.decodeIfPresent(String.self, forKey: .group_id))
            ?? (try? container.decodeIfPresent(String.self, forKey: .groupId))
        self.kind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? "text"
        self.body = (try? container.decodeIfPresent(String.self, forKey: .body)) ?? ""
        if let strReply = (try? container.decodeIfPresent(String.self, forKey: .reply_to))
            ?? (try? container.decodeIfPresent(String.self, forKey: .replyToId)) {
            self.replyToId = strReply
        } else if let intReply = (try? container.decodeIfPresent(Int64.self, forKey: .reply_to))
            ?? (try? container.decodeIfPresent(Int64.self, forKey: .replyToId)) {
            self.replyToId = String(intReply)
        } else {
            self.replyToId = nil
        }

        if let readDate = try? container.decodeIfPresent(Date.self, forKey: .readAt) {
            self.readAt = readDate
        } else if let iso = (try? container.decodeIfPresent(String.self, forKey: .read_at))
            ?? (try? container.decodeIfPresent(String.self, forKey: .readAt)) {
            self.readAt = SocialDateCodec.parseISO8601(iso)
        } else {
            self.readAt = nil
        }

        if let createdDate = try? container.decodeIfPresent(Date.self, forKey: .createdAt) {
            self.createdAt = createdDate
        } else if let iso = (try? container.decodeIfPresent(String.self, forKey: .created_at))
            ?? (try? container.decodeIfPresent(String.self, forKey: .createdAt)),
                  let parsed = SocialDateCodec.parseISO8601(iso) {
            self.createdAt = parsed
        } else {
            self.createdAt = Date()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(senderId, forKey: .sender)
        try container.encodeIfPresent(recipientId, forKey: .recipient)
        try container.encodeIfPresent(groupId, forKey: .group_id)
        try container.encode(kind, forKey: .kind)
        try container.encode(body, forKey: .body)
        try container.encodeIfPresent(replyToId, forKey: .reply_to)
        if let readAt {
            try container.encode(SocialDateCodec.formatISO8601(readAt), forKey: .read_at)
        }
        try container.encode(SocialDateCodec.formatISO8601(createdAt), forKey: .created_at)
    }
}

// MARK: - Social Errors

public enum SocialError: LocalizedError, Equatable, Sendable {
    case invalidCredentials(String)
    case emailConfirmationRequired(String)
    case serverRejectedAccount(String)
    case offline(String)
    case unauthorized(String)
    case oauthCancelled
    case oauthTimedOut
    case oauthPortInUse(UInt16)
    case oauthFailed(String)
    case serverError(statusCode: Int, code: String?, message: String)
    case decodingError(String)
    case keychainError(OSStatus)

    public var shouldFallbackToLocalOnly: Bool {
        switch self {
        case .serverRejectedAccount, .offline:
            return true
        default:
            return false
        }
    }

    /// True when an error represents task/URLSession cancellation rather than a real network or auth failure.
    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials(let msg): return msg
        case .emailConfirmationRequired(let msg): return msg
        case .serverRejectedAccount(let msg): return msg
        case .offline(let msg): return msg
        case .unauthorized(let msg): return msg
        case .oauthCancelled: return "Google sign-in was cancelled."
        case .oauthTimedOut: return "Google sign-in timed out after 5 minutes. Press Retry to try again."
        case .oauthPortInUse(let port):
            return "Port \(port) is busy (another app, often the original Lumi, is mid sign-in). Quit Lumi or finish its sign-in, then press Retry."
        case .oauthFailed(let msg): return msg
        case .serverError(_, _, let msg): return msg
        case .decodingError(let msg): return msg
        case .keychainError(let status): return "macOS Keychain operation failed (status \(status))."
        }
    }
}
