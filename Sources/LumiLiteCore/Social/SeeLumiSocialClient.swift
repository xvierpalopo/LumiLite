import Foundation

/// PostgREST client for SeeLumi (`https://api.seelumi.dev/rest/v1/*`) matching `lumi-social-spec.md` §3.
public struct SeeLumiSocialClient: Sendable {
    public let config: SeeLumiAPIConfig
    let transport: any SocialHTTPTransport

    public init(
        config: SeeLumiAPIConfig = SeeLumiAPIConfig(),
        transport: any SocialHTTPTransport = URLSession.shared
    ) {
        self.config = config
        self.transport = transport
    }

    public static func sanitizePostgRESTFilterToken(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"[,()*\r\n]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Profiles & Privacy Controls

    public func fetchProfile(userId: String, accessToken: String) async throws -> SocialProfile? {
        let safeId = Self.sanitizePostgRESTFilterToken(userId)
        let url = buildURL(
            path: "profiles",
            query: [
                URLQueryItem(name: "id", value: "eq.\(safeId)"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        let rows = decodeList(SocialProfile.self, from: data)
        return rows.first
    }

    public func saveProfile(_ profile: SocialProfile, accessToken: String) async throws -> SocialProfile {
        let url = buildURL(
            path: "profiles",
            query: [URLQueryItem(name: "on_conflict", value: "id")]
        )
        var payload: [String: SocialJSONValue] = [
            "id": .string(profile.id),
            "username": .string(profile.username),
            "display_name": .string(profile.displayName),
            "presence": .string(profile.presence.rawValue)
        ]
        if let emoji = profile.avatarEmoji { payload["avatar_emoji"] = .string(emoji) }
        if let color = profile.avatarColor { payload["avatar_color"] = .string(color) }
        if let avatarURL = profile.avatarURL { payload["avatar_url"] = .string(avatarURL.absoluteString) }
        if let status = profile.status { payload["status"] = .string(status) }
        if let lastSeen = profile.lastSeen { payload["last_seen"] = .string(SocialDateCodec.formatISO8601(lastSeen)) }

        let body = try JSONEncoder().encode(payload)
        let data = try await request(
            url: url,
            method: "POST",
            body: body,
            accessToken: accessToken,
            prefer: "resolution=merge-duplicates,return=representation"
        )
        return decodeList(SocialProfile.self, from: data).first ?? profile
    }

    public func updateLastSeen(userId: String, date: Date = Date(), accessToken: String) async throws {
        let url = buildURL(
            path: "profiles",
            query: [URLQueryItem(name: "id", value: "eq.\(userId)")]
        )
        let body = try JSONEncoder().encode(["last_seen": SocialDateCodec.formatISO8601(date)])
        _ = try await request(url: url, method: "PATCH", body: body, accessToken: accessToken)
    }

    /// Per lumi-social-spec.md §2.1: marks `profiles.last_seen` to epoch `1970-01-01T00:00:00.000Z` on signOut.
    public func markOfflineOnSignOut(userId: String, accessToken: String) async throws {
        let url = buildURL(
            path: "profiles",
            query: [URLQueryItem(name: "id", value: "eq.\(userId)")]
        )
        let body = try JSONEncoder().encode(["last_seen": SocialDateCodec.offlineEpochISO8601])
        _ = try await request(url: url, method: "PATCH", body: body, accessToken: accessToken)
    }

    /// Syncs privacy flags (`shareStudy`, `shareSsoName`, `shareActivity`, `readReceipts`) inside `user_settings.data`.
    public func syncPrivacySettings(
        _ privacy: SocialPrivacySettings,
        userId: String,
        accessToken: String,
        now: Date = Date()
    ) async throws {
        let url = buildURL(
            path: "user_settings",
            query: [URLQueryItem(name: "on_conflict", value: "user_id")]
        )
        let payload: [String: SocialJSONValue] = [
            "user_id": .string(userId),
            "data": .object([
                "shareStudy": .bool(privacy.shareStudy),
                "shareSsoName": .bool(privacy.shareSsoName),
                "shareActivity": .bool(privacy.shareActivity),
                "readReceipts": .bool(privacy.readReceipts)
            ]),
            "updated_at": .string(SocialDateCodec.formatISO8601(now))
        ]
        let body = try JSONEncoder().encode(payload)
        _ = try await request(
            url: url,
            method: "POST",
            body: body,
            accessToken: accessToken,
            prefer: "resolution=merge-duplicates"
        )
    }

    public func syncSsoName(
        _ ssoName: String?,
        userId: String,
        shareSsoName: Bool,
        accessToken: String,
        now: Date = Date()
    ) async throws {
        if shareSsoName, let cleaned = ssoName?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty {
            let url = buildURL(
                path: "profile_names",
                query: [URLQueryItem(name: "on_conflict", value: "user_id")]
            )
            let payload: [String: SocialJSONValue] = [
                "user_id": .string(userId),
                "sso_name": .string(String(cleaned.prefix(80))),
                "updated_at": .string(SocialDateCodec.formatISO8601(now))
            ]
            let body = try JSONEncoder().encode(payload)
            _ = try await request(
                url: url,
                method: "POST",
                body: body,
                accessToken: accessToken,
                prefer: "resolution=merge-duplicates"
            )
        } else {
            let url = buildURL(
                path: "profile_names",
                query: [URLQueryItem(name: "user_id", value: "eq.\(userId)")]
            )
            _ = try await request(url: url, method: "DELETE", accessToken: accessToken)
        }
    }

    // MARK: - Friends, Search & Activity

    public func fetchFriendships(userId: String, accessToken: String) async throws -> [FriendEntry] {
        let safeId = Self.sanitizePostgRESTFilterToken(userId)
        let url = buildURL(
            path: "friendships",
            query: [
                URLQueryItem(name: "select", value: "id,requester,addressee,status"),
                URLQueryItem(name: "or", value: "(requester.eq.\(safeId),addressee.eq.\(safeId))")
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        var entries = decodeList(FriendEntry.self, from: data)
        let peerIds = Array(Set(entries.map { $0.peerId(for: userId) }.filter { !$0.isEmpty }))
        guard !peerIds.isEmpty else { return entries }

        let profiles = (try? await fetchProfiles(ids: peerIds, accessToken: accessToken)) ?? [:]
        let activities = (try? await fetchActivities(userIds: peerIds, accessToken: accessToken)) ?? [:]

        for idx in entries.indices {
            let peerId = entries[idx].peerId(for: userId)
            entries[idx].peerProfile = profiles[peerId]
            if let act = activities[peerId] {
                entries[idx].activityText = act.text
                entries[idx].activityUpdatedAt = act.updatedAt
            }
        }
        return entries
    }

    public func fetchProfiles(ids: [String], accessToken: String) async throws -> [String: SocialProfile] {
        let unique = Array(Set(ids.filter { !$0.isEmpty }))
        guard !unique.isEmpty else { return [:] }
        let url = buildURL(
            path: "profiles",
            query: [
                URLQueryItem(name: "id", value: "in.(\(unique.joined(separator: ",")))"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        let list = decodeList(SocialProfile.self, from: data)
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    public func searchProfiles(query: String, accessToken: String) async throws -> [SocialProfile] {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else { return [] }

        let rpcURL = buildURL(path: "rpc/search_profiles")
        let rpcBody = try JSONEncoder().encode(["q": cleaned])
        if let data = try? await request(url: rpcURL, method: "POST", body: rpcBody, accessToken: accessToken) {
            let rows = decodeList(SocialProfile.self, from: data)
            if !rows.isEmpty {
                return rows
            }
        }

        let fallbackURL = buildURL(
            path: "profiles",
            query: [
                URLQueryItem(name: "username", value: "eq.\(Self.sanitizePostgRESTFilterToken(cleaned))"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        let fallbackData = try await request(url: fallbackURL, method: "GET", accessToken: accessToken)
        return decodeList(SocialProfile.self, from: fallbackData)
    }

    public func sendFriendRequest(
        from requesterId: String,
        to addresseeId: String,
        accessToken: String
    ) async throws -> FriendEntry {
        let url = buildURL(path: "friendships")
        let body = try JSONEncoder().encode([
            "requester": requesterId,
            "addressee": addresseeId
        ])
        let data = try await request(
            url: url,
            method: "POST",
            body: body,
            accessToken: accessToken,
            prefer: "return=representation"
        )
        return decodeList(FriendEntry.self, from: data).first
            ?? FriendEntry(id: UUID().uuidString, requesterId: requesterId, addresseeId: addresseeId, status: .pending)
    }

    public func acceptFriendRequest(friendshipId: String, accessToken: String) async throws {
        let url = buildURL(
            path: "friendships",
            query: [URLQueryItem(name: "id", value: "eq.\(friendshipId)")]
        )
        let body = try JSONEncoder().encode(["status": "accepted"])
        _ = try await request(url: url, method: "PATCH", body: body, accessToken: accessToken)
    }

    public func removeFriendship(userId: String, peerId: String, accessToken: String) async throws {
        let safeUser = Self.sanitizePostgRESTFilterToken(userId)
        let safePeer = Self.sanitizePostgRESTFilterToken(peerId)
        let url = buildURL(
            path: "friendships",
            query: [
                URLQueryItem(
                    name: "or",
                    value: "(and(requester.eq.\(safeUser),addressee.eq.\(safePeer)),and(requester.eq.\(safePeer),addressee.eq.\(safeUser)))"
                )
            ]
        )
        _ = try await request(url: url, method: "DELETE", accessToken: accessToken)
    }

    // MARK: - Study Days, Sessions & Leaderboard (Strict shareStudy Gating)

    /// Upserts `study_days` ONLY when `shareStudy == true` and `minutes > 0`.
    /// Clamps `minutes <= 960` and falls back to omitting `subjects` on `PGRST204` or `42703` per `lumi-social-spec.md` §3.3.
    @discardableResult
    public func upsertStudyDay(
        _ record: StudyDayRecord,
        shareStudy: Bool,
        accessToken: String
    ) async throws -> Bool {
        guard shareStudy, record.minutes > 0 else {
            return false
        }

        let url = buildURL(
            path: "study_days",
            query: [URLQueryItem(name: "on_conflict", value: "user_id,day")]
        )
        let clampedMinutes = record.clampedServerMinutes

        var fullPayload: [String: SocialJSONValue] = [
            "user_id": .string(record.userId),
            "day": .string(record.day),
            "minutes": .int(clampedMinutes)
        ]
        if !record.subjects.isEmpty {
            let subjectMap = record.subjects.mapValues { SocialJSONValue.int(max(0, $0)) }
            fullPayload["subjects"] = .object(subjectMap)
        }

        do {
            let body = try JSONEncoder().encode(fullPayload)
            _ = try await request(
                url: url,
                method: "POST",
                body: body,
                accessToken: accessToken,
                prefer: "resolution=merge-duplicates"
            )
            return true
        } catch let error as SocialError {
            if case .serverError(_, let code, let message) = error,
               !record.subjects.isEmpty,
               Self.isMissingSubjectsColumnError(code: code, message: message) {
                let fallbackPayload: [String: SocialJSONValue] = [
                    "user_id": .string(record.userId),
                    "day": .string(record.day),
                    "minutes": .int(clampedMinutes)
                ]
                let fallbackBody = try JSONEncoder().encode(fallbackPayload)
                _ = try await request(
                    url: url,
                    method: "POST",
                    body: fallbackBody,
                    accessToken: accessToken,
                    prefer: "resolution=merge-duplicates"
                )
                return true
            }
            throw error
        }
    }

    @discardableResult
    public func insertStudySession(
        _ session: StudySessionRecord,
        shareStudy: Bool,
        accessToken: String
    ) async throws -> Bool {
        guard shareStudy, session.minutes >= 1 else {
            return false
        }

        let url = buildURL(path: "study_sessions")
        var payload: [String: SocialJSONValue] = [
            "user_id": .string(session.userId),
            "label": .string(String(session.label.prefix(60))),
            "started_at": .string(SocialDateCodec.formatISO8601(session.startedAt)),
            "minutes": .int(session.clampedServerMinutes),
            "together": .bool(session.together),
            "gid": session.groupId.map(SocialJSONValue.string) ?? .null,
            "note": session.note.map { SocialJSONValue.string(String($0.prefix(140))) } ?? .null
        ]
        if payload["label"] == .string("") {
            payload["label"] = .string("Study")
        }

        let body = try JSONEncoder().encode(payload)
        _ = try await request(url: url, method: "POST", body: body, accessToken: accessToken)
        return true
    }

    public func fetchStudyDays(
        userIds: [String],
        sinceDay: String,
        accessToken: String
    ) async throws -> [StudyDayRecord] {
        let unique = Array(Set(userIds.filter { !$0.isEmpty }))
        guard !unique.isEmpty else { return [] }
        let url = buildURL(
            path: "study_days",
            query: [
                URLQueryItem(name: "select", value: "user_id,day,minutes"),
                URLQueryItem(name: "user_id", value: "in.(\(unique.joined(separator: ",")))"),
                URLQueryItem(name: "day", value: "gte.\(sinceDay)")
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        return decodeList(StudyDayRecord.self, from: data)
    }

    public func fetchLeaderboard(
        window: LeaderboardWindow,
        userIds: [String],
        profiles: [String: SocialProfile],
        currentUserId: String,
        accessToken: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async throws -> [LeaderboardEntry] {
        let startDate = calendar.date(byAdding: .day, value: -60, to: now) ?? now
        let sinceDay = SocialDateCodec.dayKey(for: startDate, calendar: calendar)
        let rows = try await fetchStudyDays(userIds: userIds, sinceDay: sinceDay, accessToken: accessToken)
        return StudyLeaderboardCalculator.compute(
            window: window,
            records: rows,
            profiles: profiles,
            currentUserId: currentUserId,
            participantIds: userIds,
            now: now,
            calendar: calendar
        )
    }

    // MARK: - Groups & Chat (No WebRTC)

    public func fetchGroups(userId: String, accessToken: String) async throws -> [StudyGroup] {
        let memberURL = buildURL(
            path: "group_members",
            query: [
                URLQueryItem(name: "select", value: "group_id,user_id"),
                URLQueryItem(name: "user_id", value: "eq.\(userId)")
            ]
        )
        let memberData = try await request(url: memberURL, method: "GET", accessToken: accessToken)
        let memberships = decodeList(GroupMemberRow.self, from: memberData)
        let groupIds = Array(Set(memberships.map(\.groupId).filter { !$0.isEmpty }))
        guard !groupIds.isEmpty else { return [] }

        let groupsURL = buildURL(
            path: "groups",
            query: [
                URLQueryItem(name: "id", value: "in.(\(groupIds.joined(separator: ",")))"),
                URLQueryItem(name: "select", value: "*")
            ]
        )
        let groupsData = try await request(url: groupsURL, method: "GET", accessToken: accessToken)
        var groups = decodeList(StudyGroup.self, from: groupsData)

        let allMembersURL = buildURL(
            path: "group_members",
            query: [
                URLQueryItem(name: "select", value: "group_id,user_id"),
                URLQueryItem(name: "group_id", value: "in.(\(groupIds.joined(separator: ",")))")
            ]
        )
        if let allData = try? await request(url: allMembersURL, method: "GET", accessToken: accessToken) {
            let allRows = decodeList(GroupMemberRow.self, from: allData)
            let grouped = Dictionary(grouping: allRows, by: \.groupId)
            for idx in groups.indices {
                groups[idx].memberIds = grouped[groups[idx].id]?.map(\.userId) ?? [userId]
            }
        }
        return groups
    }

    public func createGroup(
        name: String,
        emoji: String = "📚",
        color: String = "#4ade80",
        accessToken: String
    ) async throws -> StudyGroup? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let url = buildURL(path: "rpc/create_group")
        let body = try JSONEncoder().encode([
            "group_name": cleaned,
            "group_emoji": emoji,
            "group_color": color
        ])
        let data = try await request(url: url, method: "POST", body: body, accessToken: accessToken)
        if let single = try? JSONDecoder().decode(StudyGroup.self, from: data) {
            return single
        }
        return decodeList(StudyGroup.self, from: data).first
    }

    public func joinGroup(inviteCode: String, accessToken: String) async throws {
        let cleaned = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let url = buildURL(path: "rpc/join_group")
        let body = try JSONEncoder().encode(["code": cleaned])
        _ = try await request(url: url, method: "POST", body: body, accessToken: accessToken)
    }

    public func fetchDirectMessages(
        userId: String,
        peerId: String,
        limit: Int = 50,
        accessToken: String
    ) async throws -> [ChatMessage] {
        let url = buildURL(
            path: "messages",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(
                    name: "or",
                    value: "(and(sender.eq.\(userId),recipient.eq.\(peerId)),and(sender.eq.\(peerId),recipient.eq.\(userId)))"
                ),
                URLQueryItem(name: "order", value: "created_at.asc"),
                URLQueryItem(name: "limit", value: String(max(1, min(limit, 100))))
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        return decodeList(ChatMessage.self, from: data)
    }

    public func sendDirectMessage(
        from senderId: String,
        to recipientId: String,
        body rawBody: String,
        accessToken: String
    ) async throws -> ChatMessage {
        let cleaned = String(rawBody.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        let url = buildURL(path: "messages")
        let payload = try JSONEncoder().encode([
            "sender": senderId,
            "recipient": recipientId,
            "kind": "text",
            "body": cleaned
        ])
        let data = try await request(
            url: url,
            method: "POST",
            body: payload,
            accessToken: accessToken,
            prefer: "return=representation"
        )
        return decodeList(ChatMessage.self, from: data).first
            ?? ChatMessage(senderId: senderId, recipientId: recipientId, body: cleaned)
    }

    public func fetchGroupMessages(
        groupId: String,
        limit: Int = 50,
        accessToken: String
    ) async throws -> [ChatMessage] {
        let url = buildURL(
            path: "group_messages",
            query: [
                URLQueryItem(name: "select", value: "*"),
                URLQueryItem(name: "group_id", value: "eq.\(groupId)"),
                URLQueryItem(name: "order", value: "created_at.asc"),
                URLQueryItem(name: "limit", value: String(max(1, min(limit, 100))))
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        return decodeList(ChatMessage.self, from: data)
    }

    public func sendGroupMessage(
        groupId: String,
        senderId: String,
        body rawBody: String,
        accessToken: String
    ) async throws -> ChatMessage {
        let cleaned = String(rawBody.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        let url = buildURL(path: "group_messages")
        let payload = try JSONEncoder().encode([
            "group_id": groupId,
            "sender": senderId,
            "kind": "text",
            "body": cleaned
        ])
        let data = try await request(
            url: url,
            method: "POST",
            body: payload,
            accessToken: accessToken,
            prefer: "return=representation"
        )
        return decodeList(ChatMessage.self, from: data).first
            ?? ChatMessage(senderId: senderId, groupId: groupId, body: cleaned)
    }

    // MARK: - Private Helpers

    private struct ActivityRow: Decodable {
        let userId: String
        let text: String
        let updatedAt: Date?

        private enum CodingKeys: String, CodingKey {
            case user_id
            case text
            case updated_at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.userId = (try? c.decodeIfPresent(String.self, forKey: .user_id)) ?? ""
            self.text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
            let raw = try? c.decodeIfPresent(String.self, forKey: .updated_at)
            self.updatedAt = SocialDateCodec.parseISO8601(raw)
        }
    }

    private struct GroupMemberRow: Decodable {
        let groupId: String
        let userId: String

        private enum CodingKeys: String, CodingKey {
            case group_id
            case user_id
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.groupId = (try? c.decodeIfPresent(String.self, forKey: .group_id)) ?? ""
            self.userId = (try? c.decodeIfPresent(String.self, forKey: .user_id)) ?? ""
        }
    }

    private func fetchActivities(userIds: [String], accessToken: String) async throws -> [String: (text: String, updatedAt: Date?)] {
        let url = buildURL(
            path: "activity",
            query: [
                URLQueryItem(name: "select", value: "user_id,text,updated_at"),
                URLQueryItem(name: "user_id", value: "in.(\(userIds.joined(separator: ",")))")
            ]
        )
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        let rows = decodeList(ActivityRow.self, from: data)
        var map: [String: (text: String, updatedAt: Date?)] = [:]
        for row in rows where !row.userId.isEmpty {
            map[row.userId] = (row.text, row.updatedAt)
        }
        return map
    }

    func buildURL(path: String, query: [URLQueryItem] = []) -> URL {
        let base = config.restURL.appendingPathComponent(path)
        guard !query.isEmpty, var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        comps.queryItems = query
        return comps.url ?? base
    }

    func request(
        url: URL,
        method: String,
        body: Data? = nil,
        accessToken: String,
        prefer: String? = nil
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        if !config.publishableKey.isEmpty {
            req.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        }
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let prefer {
            req.setValue(prefer, forHTTPHeaderField: "Prefer")
        }
        req.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: req)
        } catch {
            if SocialError.isCancellation(error) {
                throw CancellationError()
            }
            if let urlErr = error as? URLError {
                throw SocialError.offline("Offline: \(urlErr.localizedDescription)")
            }
            throw SocialError.offline("Network unavailable.")
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw Self.classifyPostgRESTError(statusCode: http.statusCode, data: data)
        }
        return data
    }

    func decodeList<T: Decodable>(_ type: T.Type, from data: Data) -> [T] {
        guard !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([T].self, from: data) {
            return list
        }
        if let single = try? decoder.decode(T.self, from: data) {
            return [single]
        }
        return []
    }

    public static func classifyPostgRESTError(statusCode: Int, data: Data) -> SocialError {
        let raw = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = raw["code"] as? String
        let rawMessage = (raw["message"] as? String)
            ?? (raw["details"] as? String)
            ?? (raw["hint"] as? String)
            ?? "PostgREST error (HTTP \(statusCode))."
        let message = SeeLumiAuthClient.sanitizeErrorMessage(rawMessage)
        let lower = "\(code ?? "") \(message)".lowercased()

        if statusCode == 401 {
            return .unauthorized("Session expired. Please sign in again.")
        }
        if statusCode == 403 || code == "42501" || lower.contains("row-level security") || lower.contains("rls") {
            return .serverRejectedAccount("Server policy rejected this social request (\(message)). Local Study Tracking remains active.")
        }
        if statusCode >= 500 {
            return .offline("SeeLumi server unavailable (HTTP \(statusCode)).")
        }
        return .serverError(statusCode: statusCode, code: code, message: message)
    }

    public static func isMissingSubjectsColumnError(code: String?, message: String) -> Bool {
        if code == "PGRST204" || code == "42703" {
            return true
        }
        let lower = message.lowercased()
        return lower.contains("pgrst204") || lower.contains("42703") || lower.contains("subjects")
    }
}
