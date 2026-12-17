import Foundation

// MARK: - Rows used by the People pages (shapes taken from Lumi.app's PostgREST calls)

public struct E2EEPublicKeyRow: Equatable, Sendable, Decodable {
    public let userId: String
    public let kid: String
    public let publicKey: E2EECrypto.PublicJWK
    public let createdAt: String

    public init(userId: String, kid: String, publicKey: E2EECrypto.PublicJWK, createdAt: String = "") {
        self.userId = userId
        self.kid = kid
        self.publicKey = publicKey
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case user_id, kid, public_key, created_at }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .user_id)
        kid = try c.decode(String.self, forKey: .kid)
        publicKey = try c.decode(E2EECrypto.PublicJWK.self, forKey: .public_key)
        createdAt = (try? c.decode(String.self, forKey: .created_at)) ?? ""
    }

    /// Lumi drops rows whose kid does not match the key (`Oo(public_key) === kid`).
    public var isConsistent: Bool { E2EECrypto.kid(for: publicKey) == kid }

    public var peerKey: E2EECrypto.PeerKey { .init(userId: userId, kid: kid, jwk: publicKey) }
}

public struct GroupKeyRow: Equatable, Sendable, Codable {
    public let groupId: String
    public let epoch: Int
    public let userId: String
    public let recipientKid: String
    public let wrapped: String?
    public let wrappedBy: String?
    public let wrapperKid: String?
    public let wrapperPub: E2EECrypto.PublicJWK?

    public init(groupId: String, epoch: Int, userId: String, recipientKid: String, wrapped: String?, wrappedBy: String?, wrapperKid: String?, wrapperPub: E2EECrypto.PublicJWK?) {
        self.groupId = groupId
        self.epoch = epoch
        self.userId = userId
        self.recipientKid = recipientKid
        self.wrapped = wrapped
        self.wrappedBy = wrappedBy
        self.wrapperKid = wrapperKid
        self.wrapperPub = wrapperPub
    }

    private enum CodingKeys: String, CodingKey {
        case groupId = "group_id", epoch, userId = "user_id", recipientKid = "recipient_kid"
        case wrapped, wrappedBy = "wrapped_by", wrapperKid = "wrapper_kid", wrapperPub = "wrapper_pub"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groupId = (try? c.decode(String.self, forKey: .groupId)) ?? ""
        epoch = (try? c.decode(Int.self, forKey: .epoch)) ?? 0
        userId = (try? c.decode(String.self, forKey: .userId)) ?? ""
        recipientKid = (try? c.decode(String.self, forKey: .recipientKid)) ?? ""
        wrapped = try? c.decodeIfPresent(String.self, forKey: .wrapped)
        wrappedBy = try? c.decodeIfPresent(String.self, forKey: .wrappedBy)
        wrapperKid = try? c.decodeIfPresent(String.self, forKey: .wrapperKid)
        wrapperPub = try? c.decodeIfPresent(E2EECrypto.PublicJWK.self, forKey: .wrapperPub)
    }
}

public struct GroupMemberRecord: Equatable, Sendable, Decodable {
    public let groupId: String
    public let userId: String
    public let status: String
    public let invitedBy: String?

    private enum CodingKeys: String, CodingKey { case group_id, user_id, status, invited_by }

    public init(groupId: String, userId: String, status: String, invitedBy: String?) {
        self.groupId = groupId
        self.userId = userId
        self.status = status
        self.invitedBy = invitedBy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groupId = (try? c.decode(String.self, forKey: .group_id)) ?? ""
        userId = (try? c.decode(String.self, forKey: .user_id)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "member"
        invitedBy = try? c.decodeIfPresent(String.self, forKey: .invited_by)
    }
}

/// A group as the Groups page shows it (Lumi `ic` → `O()`).
public struct PeopleGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var emoji: String
    public var color: String
    public var owner: String?
    public var inviteCode: String?
    public var avatarURL: URL?
    public var goalMinutes: Int?
    public var goalDays: Int?
    public var members: [SocialProfile]
    public var invitedIds: [String]

    public init(id: String, name: String, emoji: String = "", color: String = "#4ade80", owner: String? = nil, inviteCode: String? = nil, avatarURL: URL? = nil, goalMinutes: Int? = nil, goalDays: Int? = nil, members: [SocialProfile] = [], invitedIds: [String] = []) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.color = color
        self.owner = owner
        self.inviteCode = inviteCode
        self.avatarURL = avatarURL
        self.goalMinutes = goalMinutes
        self.goalDays = goalDays
        self.members = members
        self.invitedIds = invitedIds
    }

    public var memberIds: [String] { members.map(\.id) }

    /// `dynamicisland://join/<code>` (Lumi `nc`).
    public var inviteLink: String? { inviteCode.map { "dynamicisland://join/\($0)" } }
}

public struct PeopleGroupInvite: Identifiable, Equatable, Sendable {
    public var id: String { groupId }
    public let groupId: String
    public let name: String
    public let emoji: String
    public let color: String
    public let from: SocialProfile?
}

private struct GroupRow: Decodable {
    let id: String
    let name: String
    let emoji: String?
    let color: String?
    let owner: String?
    let inviteCode: String?
    let avatarURL: String?
    let goalMin: Int?
    let goalDays: Int?

    private enum CodingKeys: String, CodingKey {
        case id, name, emoji, color, owner, invite_code, avatar_url, goal_min, goal_days
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s } else { id = String((try? c.decode(Int.self, forKey: .id)) ?? 0) }
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        emoji = try? c.decodeIfPresent(String.self, forKey: .emoji)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        owner = try? c.decodeIfPresent(String.self, forKey: .owner)
        inviteCode = try? c.decodeIfPresent(String.self, forKey: .invite_code)
        avatarURL = try? c.decodeIfPresent(String.self, forKey: .avatar_url)
        goalMin = try? c.decodeIfPresent(Int.self, forKey: .goal_min)
        goalDays = try? c.decodeIfPresent(Int.self, forKey: .goal_days)
    }
}

/// Invite input → code (Lumi `rc`): trims, drops trailing `/?#` and spaces, keeps the last `/` or `=` segment, uppercases.
public enum InviteCodeParser {
    public static func code(from input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, "/?#".contains(last) || last.isWhitespace { s.removeLast() }
        let last = s.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "=" }.last.map(String.init) ?? ""
        return last.uppercased()
    }

    /// Nil when usable, else the message Lumi shows.
    public static func problem(for input: String) -> String? {
        let c = code(from: input)
        if c.isEmpty { return "Enter an invite code or link" }
        if c.range(of: "^[A-Z0-9_-]{4,64}$", options: .regularExpression) == nil {
            return "That doesn't look like an invite code"
        }
        return nil
    }
}

// MARK: - API

extension SeeLumiSocialClient {
    private func encodeJSON(_ value: SocialJSONValue) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private func tok(_ s: String) -> String { Self.sanitizePostgRESTFilterToken(s) }

    private func inList(_ ids: [String]) -> String {
        "in.(\(Array(Set(ids.map(tok).filter { !$0.isEmpty })).sorted().joined(separator: ",")))"
    }

    // MARK: E2EE keys

    public func fetchE2EEKeys(userIds: [String], accessToken: String) async throws -> [String: [E2EEPublicKeyRow]] {
        guard !userIds.isEmpty else { return [:] }
        let url = buildURL(path: "e2ee_keys", query: [
            URLQueryItem(name: "select", value: "user_id,kid,public_key,created_at"),
            URLQueryItem(name: "user_id", value: inList(userIds)),
            URLQueryItem(name: "order", value: "created_at.desc")
        ])
        let rows = decodeList(E2EEPublicKeyRow.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
        var out: [String: [E2EEPublicKeyRow]] = [:]
        for id in userIds { out[id] = [] }
        for row in rows where row.isConsistent { out[row.userId, default: []].append(row) }
        return out
    }

    public func publishE2EEKey(userId: String, identity: E2EECrypto.Identity, accessToken: String) async throws {
        let body = try encodeJSON(.object([
            "user_id": .string(userId),
            "kid": .string(identity.kid),
            "public_key": identity.publicJwk.asJSONValue,
            "created_at": .string(SocialDateCodec.formatISO8601(Date()))
        ]))
        _ = try await request(url: buildURL(path: "e2ee_keys"), method: "POST", body: body, accessToken: accessToken, prefer: "resolution=merge-duplicates,return=minimal")
    }

    public func fetchE2EEBackup(userId: String, accessToken: String) async throws -> E2EECrypto.Backup? {
        let url = buildURL(path: "e2ee_backups", query: [
            URLQueryItem(name: "select", value: "kid,salt,iterations,iv,blob"),
            URLQueryItem(name: "user_id", value: "eq.\(tok(userId))")
        ])
        return decodeList(E2EECrypto.Backup.self, from: try await request(url: url, method: "GET", accessToken: accessToken)).first
    }

    public func saveE2EEBackup(userId: String, backup: E2EECrypto.Backup, accessToken: String) async throws {
        let body = try encodeJSON(.object([
            "user_id": .string(userId), "kid": .string(backup.kid), "salt": .string(backup.salt),
            "iterations": .int(backup.iterations), "iv": .string(backup.iv), "blob": .string(backup.blob),
            "updated_at": .string(SocialDateCodec.formatISO8601(Date()))
        ]))
        _ = try await request(url: buildURL(path: "e2ee_backups"), method: "POST", body: body, accessToken: accessToken, prefer: "resolution=merge-duplicates,return=minimal")
    }

    // MARK: Direct messages

    public func fetchDMThread(userId: String, peerId: String, limit: Int = 60, accessToken: String) async throws -> [ChatMessage] {
        let me = tok(userId), peer = tok(peerId)
        let url = buildURL(path: "messages", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "or", value: "(and(sender.eq.\(me),recipient.eq.\(peer)),and(sender.eq.\(peer),recipient.eq.\(me)))"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: String(limit))
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken)).reversed()
    }

    public func fetchMessages(ids: [String], table: String, accessToken: String) async throws -> [ChatMessage] {
        guard !ids.isEmpty else { return [] }
        let url = buildURL(path: table, query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "id", value: inList(ids))
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
    }

    public func insertDM(senderId: String, recipientId: String, kind: String, body: String, replyTo: String?, accessToken: String) async throws -> ChatMessage {
        var obj: [String: SocialJSONValue] = [
            "sender": .string(senderId), "recipient": .string(recipientId), "kind": .string(kind), "body": .string(body)
        ]
        if let replyTo { obj["reply_to"] = Int(replyTo).map { .int($0) } ?? .string(replyTo) }
        let data = try await request(url: buildURL(path: "messages"), method: "POST", body: try encodeJSON(.object(obj)), accessToken: accessToken, prefer: "return=representation")
        guard let row = decodeList(ChatMessage.self, from: data).first else { throw SocialError.decodingError("Message was not returned.") }
        return row
    }

    /// Unread DM counts per sender (`recipient=me AND read_at IS NULL`, newest 100).
    public func fetchUnreadDMs(userId: String, accessToken: String) async throws -> [ChatMessage] {
        let url = buildURL(path: "messages", query: [
            URLQueryItem(name: "select", value: "id,sender,recipient,created_at"),
            URLQueryItem(name: "recipient", value: "eq.\(tok(userId))"),
            URLQueryItem(name: "read_at", value: "is.null"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "100")
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
    }

    public func fetchRecentDMActivity(userId: String, accessToken: String) async throws -> [ChatMessage] {
        let me = tok(userId)
        let url = buildURL(path: "messages", query: [
            URLQueryItem(name: "select", value: "id,sender,recipient,created_at"),
            URLQueryItem(name: "or", value: "(sender.eq.\(me),recipient.eq.\(me))"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "300")
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
    }

    public func markDMsRead(friendId: String, accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "rpc/mark_read"), method: "POST", body: try encodeJSON(.object(["friend": .string(friendId)])), accessToken: accessToken)
    }

    // MARK: Blocks & friendships

    public func fetchBlockedIds(userId: String, accessToken: String) async throws -> [String] {
        let url = buildURL(path: "blocks", query: [
            URLQueryItem(name: "select", value: "blocked,created_at"),
            URLQueryItem(name: "blocker", value: "eq.\(tok(userId))"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ])
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        let rows = (try? JSONDecoder().decode([[String: SocialJSONValue]].self, from: data)) ?? []
        return rows.compactMap { $0["blocked"]?.stringValue }
    }

    public func blockUser(_ target: String, accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "rpc/block_user"), method: "POST", body: try encodeJSON(.object(["target": .string(target)])), accessToken: accessToken)
    }

    public func unblockUser(_ target: String, userId: String, accessToken: String) async throws {
        let url = buildURL(path: "blocks", query: [
            URLQueryItem(name: "blocker", value: "eq.\(tok(userId))"),
            URLQueryItem(name: "blocked", value: "eq.\(tok(target))")
        ])
        _ = try await request(url: url, method: "DELETE", accessToken: accessToken)
    }

    public func deleteFriendship(id: String, accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "friendships", query: [URLQueryItem(name: "id", value: "eq.\(tok(id))")]), method: "DELETE", accessToken: accessToken)
    }

    // MARK: Profile

    public func updateProfileFields(userId: String, fields: [String: SocialJSONValue], accessToken: String) async throws -> SocialProfile? {
        let url = buildURL(path: "profiles", query: [URLQueryItem(name: "id", value: "eq.\(tok(userId))")])
        let data = try await request(url: url, method: "PATCH", body: try encodeJSON(.object(fields)), accessToken: accessToken, prefer: "return=representation")
        return decodeList(SocialProfile.self, from: data).first
    }

    /// True when another account already owns `username` (case-insensitive, as Lumi stores lowercase handles).
    public func isUsernameTaken(_ username: String, excludingUserId: String?, accessToken: String) async throws -> Bool {
        let raw = tok(username)
        let lower = raw.lowercased()
        let url = buildURL(path: "profiles", query: [
            URLQueryItem(name: "select", value: "id"),
            URLQueryItem(name: "or", value: raw == lower ? "(username.eq.\(raw))" : "(username.eq.\(raw),username.eq.\(lower))"),
            URLQueryItem(name: "limit", value: "2")
        ])
        let data = try await request(url: url, method: "GET", accessToken: accessToken)
        let rows = (try? JSONDecoder().decode([[String: SocialJSONValue]].self, from: data)) ?? []
        return rows.contains { $0["id"]?.stringValue != excludingUserId }
    }

    /// "Share what I'm doing": upsert or delete the `activity` row.
    public func setActivity(userId: String, text: String?, accessToken: String) async throws {
        if let text, !text.isEmpty {
            let body = try encodeJSON(.object([
                "user_id": .string(userId), "text": .string(String(text.prefix(120))),
                "updated_at": .string(SocialDateCodec.formatISO8601(Date()))
            ]))
            _ = try await request(url: buildURL(path: "activity"), method: "POST", body: body, accessToken: accessToken, prefer: "resolution=merge-duplicates,return=minimal")
        } else {
            _ = try await request(url: buildURL(path: "activity", query: [URLQueryItem(name: "user_id", value: "eq.\(tok(userId))")]), method: "DELETE", accessToken: accessToken)
        }
    }

    // MARK: Groups

    public func fetchPeopleGroups(userId: String, accessToken: String) async throws -> (groups: [PeopleGroup], invites: [PeopleGroupInvite]) {
        let groupsURL = buildURL(path: "groups", query: [URLQueryItem(name: "select", value: "*")])
        let membersURL = buildURL(path: "group_members", query: [URLQueryItem(name: "select", value: "group_id,user_id,status,invited_by")])
        async let gData = request(url: groupsURL, method: "GET", accessToken: accessToken)
        async let mData = request(url: membersURL, method: "GET", accessToken: accessToken)
        let groupRows = decodeList(GroupRow.self, from: try await gData)
        let members = decodeList(GroupMemberRecord.self, from: try await mData)

        let peopleIds = Array(Set(members.flatMap { [$0.userId] + ($0.invitedBy.map { [$0] } ?? []) }))
        let profiles = (try? await fetchProfiles(ids: peopleIds, accessToken: accessToken)) ?? [:]
        let mine = Dictionary(members.filter { $0.userId == userId }.map { ($0.groupId, $0) }, uniquingKeysWith: { a, _ in a })

        var groups: [PeopleGroup] = []
        var invites: [PeopleGroupInvite] = []
        for row in groupRows {
            guard let me = mine[row.id] else { continue }
            if me.status == "member" {
                groups.append(PeopleGroup(
                    id: row.id, name: row.name, emoji: row.emoji ?? "", color: row.color ?? "#4ade80",
                    owner: row.owner, inviteCode: row.inviteCode, avatarURL: row.avatarURL.flatMap(URL.init(string:)),
                    goalMinutes: row.goalMin, goalDays: row.goalDays,
                    members: members.filter { $0.groupId == row.id && $0.status == "member" }.compactMap { profiles[$0.userId] },
                    invitedIds: members.filter { $0.groupId == row.id && $0.status == "invited" }.map(\.userId)
                ))
            } else {
                invites.append(PeopleGroupInvite(groupId: row.id, name: row.name, emoji: row.emoji ?? "", color: row.color ?? "#4ade80", from: me.invitedBy.flatMap { profiles[$0] }))
            }
        }
        return (groups, invites)
    }

    /// `create_group {group_name ≤40, group_emoji:"", group_color}` → new id.
    public func createPeopleGroup(name: String, color: String, accessToken: String) async throws -> String? {
        let body = try encodeJSON(.object([
            "group_name": .string(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))),
            "group_emoji": .string(""),
            "group_color": .string(color)
        ]))
        let data = try await request(url: buildURL(path: "rpc/create_group"), method: "POST", body: body, accessToken: accessToken)
        let value = try? JSONDecoder().decode(SocialJSONValue.self, from: data)
        if let id = value?.objectValue?["id"]?.stringValue { return id }
        if let id = value?.arrayValue?.first?.objectValue?["id"]?.stringValue { return id }
        return value?.stringValue
    }

    private func rpc(_ name: String, _ body: [String: SocialJSONValue], accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "rpc/\(name)"), method: "POST", body: try encodeJSON(.object(body)), accessToken: accessToken)
    }

    public func inviteToGroup(groupId: String, username: String, accessToken: String) async throws {
        try await rpc("invite_to_group", ["gid": .string(groupId), "uname": .string(username)], accessToken: accessToken)
    }

    public func respondGroupInvite(groupId: String, accept: Bool, accessToken: String) async throws {
        try await rpc("respond_group_invite", ["gid": .string(groupId), "accept": .bool(accept)], accessToken: accessToken)
    }

    public func joinGroup(code: String, accessToken: String) async throws {
        try await rpc("join_group", ["code": .string(code)], accessToken: accessToken)
    }

    public func resetInviteCode(groupId: String, accessToken: String) async throws {
        try await rpc("reset_invite_code", ["gid": .string(groupId)], accessToken: accessToken)
    }

    public func updateGroup(groupId: String, fields: [String: SocialJSONValue], accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "groups", query: [URLQueryItem(name: "id", value: "eq.\(tok(groupId))")]), method: "PATCH", body: try encodeJSON(.object(fields)), accessToken: accessToken)
    }

    public func deleteGroup(groupId: String, accessToken: String) async throws {
        _ = try await request(url: buildURL(path: "groups", query: [URLQueryItem(name: "id", value: "eq.\(tok(groupId))")]), method: "DELETE", accessToken: accessToken)
    }

    public func removeGroupMember(groupId: String, userId: String, accessToken: String) async throws {
        let url = buildURL(path: "group_members", query: [
            URLQueryItem(name: "group_id", value: "eq.\(tok(groupId))"),
            URLQueryItem(name: "user_id", value: "eq.\(tok(userId))")
        ])
        _ = try await request(url: url, method: "DELETE", accessToken: accessToken)
    }

    // MARK: Group chat

    public func fetchGroupThread(groupId: String, limit: Int = 60, accessToken: String) async throws -> [ChatMessage] {
        let url = buildURL(path: "group_messages", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "group_id", value: "eq.\(tok(groupId))"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: String(limit))
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken)).reversed()
    }

    public func insertGroupMessage(groupId: String, senderId: String, kind: String, body: String, replyTo: String?, accessToken: String) async throws -> ChatMessage {
        var obj: [String: SocialJSONValue] = [
            "group_id": .string(groupId), "sender": .string(senderId), "kind": .string(kind), "body": .string(body)
        ]
        if let replyTo { obj["reply_to"] = Int(replyTo).map { .int($0) } ?? .string(replyTo) }
        let data = try await request(url: buildURL(path: "group_messages"), method: "POST", body: try encodeJSON(.object(obj)), accessToken: accessToken, prefer: "return=representation")
        guard let row = decodeList(ChatMessage.self, from: data).first else { throw SocialError.decodingError("Message was not returned.") }
        return row
    }

    public func fetchGroupUnreadCandidates(groupIds: [String], excluding userId: String, accessToken: String) async throws -> [ChatMessage] {
        guard !groupIds.isEmpty else { return [] }
        let url = buildURL(path: "group_messages", query: [
            URLQueryItem(name: "select", value: "id,group_id,sender,created_at,kind"),
            URLQueryItem(name: "group_id", value: inList(groupIds)),
            URLQueryItem(name: "sender", value: "neq.\(tok(userId))"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "200")
        ])
        return decodeList(ChatMessage.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
    }

    public func fetchGroupReads(userId: String, accessToken: String) async throws -> [String: Int] {
        let url = buildURL(path: "group_reads", query: [
            URLQueryItem(name: "select", value: "group_id,last_read_id"),
            URLQueryItem(name: "user_id", value: "eq.\(tok(userId))")
        ])
        let rows = (try? JSONDecoder().decode([[String: SocialJSONValue]].self, from: try await request(url: url, method: "GET", accessToken: accessToken))) ?? []
        var out: [String: Int] = [:]
        for row in rows { if let g = row["group_id"]?.stringValue, let id = row["last_read_id"]?.intValue { out[g] = id } }
        return out
    }

    public func markGroupRead(groupId: String, userId: String, lastReadId: Int, accessToken: String) async throws {
        let body = try encodeJSON(.object([
            "group_id": .string(groupId), "user_id": .string(userId), "last_read_id": .int(lastReadId),
            "updated_at": .string(SocialDateCodec.formatISO8601(Date()))
        ]))
        _ = try await request(url: buildURL(path: "group_reads"), method: "POST", body: body, accessToken: accessToken, prefer: "resolution=merge-duplicates,return=minimal")
    }

    // MARK: Group keys

    public func fetchGroupKeyIndex(groupId: String, accessToken: String) async throws -> [GroupKeyRow] {
        let url = buildURL(path: "group_keys", query: [
            URLQueryItem(name: "select", value: "group_id,epoch,user_id,recipient_kid"),
            URLQueryItem(name: "group_id", value: "eq.\(tok(groupId))"),
            URLQueryItem(name: "order", value: "epoch.desc"),
            URLQueryItem(name: "limit", value: "400")
        ])
        return decodeList(GroupKeyRow.self, from: try await request(url: url, method: "GET", accessToken: accessToken))
    }

    public func fetchWrappedGroupKey(groupId: String, epoch: Int, userId: String, recipientKid: String, accessToken: String) async throws -> GroupKeyRow? {
        let url = buildURL(path: "group_keys", query: [
            URLQueryItem(name: "select", value: "group_id,epoch,user_id,recipient_kid,wrapped,wrapped_by,wrapper_kid,wrapper_pub"),
            URLQueryItem(name: "group_id", value: "eq.\(tok(groupId))"),
            URLQueryItem(name: "epoch", value: "eq.\(epoch)"),
            URLQueryItem(name: "user_id", value: "eq.\(tok(userId))"),
            URLQueryItem(name: "recipient_kid", value: "eq.\(tok(recipientKid))"),
            URLQueryItem(name: "limit", value: "1")
        ])
        return decodeList(GroupKeyRow.self, from: try await request(url: url, method: "GET", accessToken: accessToken)).first
    }

    /// `insert` (new epoch) or `upsert … ignoreDuplicates` (re-share an epoch to new members).
    public func storeGroupKeys(_ rows: [GroupKeyRow], ignoreDuplicates: Bool, accessToken: String) async throws {
        guard !rows.isEmpty else { return }
        let body = try JSONEncoder().encode(rows)
        let url = ignoreDuplicates
            ? buildURL(path: "group_keys", query: [URLQueryItem(name: "on_conflict", value: "group_id,epoch,user_id,recipient_kid")])
            : buildURL(path: "group_keys")
        _ = try await request(url: url, method: "POST", body: body, accessToken: accessToken, prefer: ignoreDuplicates ? "resolution=ignore-duplicates,return=minimal" : "return=minimal")
    }

    // MARK: Storage (`chat-media`, encrypted photos)

    public func uploadChatMedia(path: String, ciphertext: Data, accessToken: String) async throws {
        var req = URLRequest(url: config.storageURL.appendingPathComponent("object/chat-media/\(path)"))
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("false", forHTTPHeaderField: "x-upsert")
        req.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = ciphertext
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: req)
        } catch {
            if SocialError.isCancellation(error) { throw CancellationError() }
            if let urlErr = error as? URLError { throw SocialError.offline("Offline: \(urlErr.localizedDescription)") }
            throw SocialError.offline("Network unavailable.")
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw Self.classifyPostgRESTError(statusCode: http.statusCode, data: data)
        }
    }

    public func downloadChatMedia(path: String, accessToken: String) async throws -> Data {
        var req = URLRequest(url: config.storageURL.appendingPathComponent("object/chat-media/\(path)"))
        req.timeoutInterval = 30
        req.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: req)
        } catch {
            if SocialError.isCancellation(error) { throw CancellationError() }
            if let urlErr = error as? URLError { throw SocialError.offline("Offline: \(urlErr.localizedDescription)") }
            throw SocialError.offline("Network unavailable.")
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw Self.classifyPostgRESTError(statusCode: http.statusCode, data: data)
        }
        return data
    }
}

extension ChatMessage {
    /// bigint primary key as Int (group_reads.last_read_id compares against it).
    public var numericId: Int { Int(id) ?? 0 }
}
