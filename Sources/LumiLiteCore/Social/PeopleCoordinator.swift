import AppKit
import CoreGraphics
import Foundation
import Observation

// MARK: - View models

public enum E2EEState: Equatable, Sendable {
    case off
    case loading
    case ready
    /// This Mac's key was replaced by a newer key from another device.
    case replaced
    /// Account has a key elsewhere and a passphrase backup to restore.
    case needsRestore
    /// Account has a key elsewhere but no backup: old messages can't be read here.
    case lost
    /// Server has no e2ee tables: Lumi falls back to plaintext.
    case unavailable
    case error(String)
}

public struct ChatMedia: Equatable, Sendable {
    public let type: String
    public let mime: String
    public let width: Int
    public let height: Int
    public let path: String?
    public let key: String?
    public let iv: String?
    public let url: URL?
    public let preview: URL?
    public let thumb: String?
    public let caption: String?

    /// Lumi `Ns`: sanitises an incoming media envelope (only https giphy URLs, small data-URL thumbs).
    public static func parse(_ obj: [String: SocialJSONValue]) -> ChatMedia? {
        guard let type = obj["type"]?.stringValue, type == "image" || type == "gif" else { return nil }
        func dim(_ v: SocialJSONValue?, _ d: Int) -> Int {
            guard let n = v?.doubleValue, n.isFinite, n > 0, n < 20_000 else { return d }
            return Int(n)
        }
        func giphy(_ v: SocialJSONValue?) -> URL? {
            guard let s = v?.stringValue, let u = URL(string: s), u.scheme == "https",
                  let host = u.host, host == "giphy.com" || host.hasSuffix(".giphy.com") else { return nil }
            return u
        }
        let mimeRaw = obj["mime"]?.stringValue ?? ""
        let mime = mimeRaw.range(of: "^image/(png|jpeg|webp|gif|avif)$", options: .regularExpression) != nil ? mimeRaw : "image/jpeg"
        let thumbRaw = obj["thumb"]?.stringValue
        return ChatMedia(
            type: type, mime: mime,
            width: dim(obj["w"], 200), height: dim(obj["h"], 200),
            path: obj["path"]?.stringValue, key: obj["key"]?.stringValue, iv: obj["iv"]?.stringValue,
            url: giphy(obj["url"]), preview: giphy(obj["preview"]),
            thumb: (thumbRaw?.hasPrefix("data:image/") == true && (thumbRaw?.count ?? 0) < 4000) ? thumbRaw : nil,
            caption: obj["caption"]?.stringValue
        )
    }
}

public struct ChatItem: Identifiable, Equatable, Sendable {
    public enum Lock: Equatable, Sendable { case plain, encrypted, locked }
    public enum Delivery: Equatable, Sendable { case sent, sending, failed(String) }

    public let id: String
    public let senderId: String
    public let recipientId: String?
    public let groupId: String?
    public let kind: String
    public var text: String
    public var media: ChatMedia?
    public let replyToId: String?
    public let createdAt: Date
    public var readAt: Date?
    public var lock: Lock
    public var delivery: Delivery = .sent

    public var numericId: Int { Int(id) ?? 0 }
    public var isSystem: Bool { kind == "join" || kind == "voice" }
}

public enum ConversationRef: Hashable, Sendable {
    case direct(String)
    case group(String)
}

/// A friend or group a note can be shared to.
public struct ChatShareTarget: Identifiable, Hashable, Sendable {
    public let ref: ConversationRef
    public let name: String
    public let isGroup: Bool
    public var id: ConversationRef { ref }

    public static let maxLength = 2000

    /// Chat body for a note: trimmed, nil when empty, cut to the 2000-char message limit with an ellipsis.
    public static func message(fromNote body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > maxLength else { return trimmed }
        return String(trimmed.prefix(maxLength - 1)) + "…"
    }
}

public struct SystemIdleProbe: Sendable {
    public init() {}
    /// Seconds since the last keyboard/mouse event (queried once a minute on the poll tick, no polling loop).
    public func secondsIdle() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .null)
    }
}

// MARK: - Coordinator

/// Everything behind the People pages that Lumi keeps in its friends/groups hooks: E2EE chat, group keys,
/// invites, blocks, profile edits, the 60 s fallback refresh and the call manager.
@MainActor
@Observable
public final class PeopleCoordinator {
    public nonisolated static let statusTemplates = [
        "🟢 Available", "📚 Studying", "💻 Working", "🎧 Listening to music", "🎮 Gaming",
        "🍽️ Eating", "🏃 Working out", "🚫 Busy, do not disturb", "😴 Sleeping", "✈️ Away"
    ]
    public nonisolated static let avatarEmojis = ["😎", "🦊", "🐼", "🎧", "🐙", "🌙", "🐱", "🐻", "🦉", "🌸", "⚡️", "🍀"]
    public nonisolated static let groupColors = LumiSettings.accentSwatches
    public nonisolated static let awayAfter: Double = 300
    public nonisolated static let maxMediaCacheEntries = 40
    public nonisolated static let maxMediaCacheBytes = 24 * 1024 * 1024

    public let social: SocialCoordinator
    public let calls: CallManager

    public private(set) var e2ee: E2EEState = .off
    public private(set) var myKid: String?
    public private(set) var hasBackup = false
    public private(set) var backedUp = false

    public private(set) var dmThreads: [String: [ChatItem]] = [:]
    public private(set) var groupThreads: [String: [ChatItem]] = [:]
    public private(set) var quotes: [String: ChatItem] = [:]
    public private(set) var unreadDM: [String: Int] = [:]
    public private(set) var unreadGroup: [String: Int] = [:]
    public private(set) var lastDMActivity: [String: Date] = [:]
    public private(set) var groupReads: [String: [String: Int]] = [:]
    public private(set) var blocked: [SocialProfile] = []
    public private(set) var groups: [PeopleGroup] = []
    public private(set) var groupInvites: [PeopleGroupInvite] = []
    public private(set) var groupKeyNotice: [String: String] = [:]
    public private(set) var studyDays: [String: [String: Int]] = [:]
    public private(set) var openConversation: ConversationRef?
    public private(set) var isLoadingThread = false
    public private(set) var notice: String?
    public private(set) var errorText: String?
    public private(set) var mediaCache: [String: Data] = [:]
    public private(set) var autoAway = false

    public var settings: () -> LumiSettings = { LumiSettings() }
    /// Message ping / ringtone hooks (the app plays them; nil = silent).
    public var playMessageSound: (() -> Void)?
    public var ringtone: ((Bool) -> Void)?
    /// Fires when an incoming 1:1 call starts (callerId) or ends (nil), for Gelombang 2 NotchViewModel wiring.
    public var onIncomingCallChanged: ((_ callerId: String?) -> Void)?
    public var hasIncomingCall: Bool { calls.hasIncomingCall }

    @ObservationIgnored private let keyStore: E2EEKeyStore
    @ObservationIgnored private let idleProbe: SystemIdleProbe
    @ObservationIgnored private var identity: E2EECrypto.Identity?
    @ObservationIgnored private var peerKeys: [String: [E2EEPublicKeyRow]] = [:]
    @ObservationIgnored private var groupKeys: [String: [Int: Data]] = [:]
    @ObservationIgnored private var poller: FriendsRefreshPoller!
    @ObservationIgnored private var activeUserId: String?
    @ObservationIgnored private var sessionGeneration: UInt64 = 0
    @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var groupsRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var realtimeIngestTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let observerBag = SystemObserverBag()
    @ObservationIgnored private let seenDefaultsKey = "lumilite.people.seen"
    @ObservationIgnored private var seen: [String: Date] = [:]
    @ObservationIgnored private var mediaCacheOrder: [String] = []
    @ObservationIgnored private var mediaCacheBytes = 0

    private final class SystemObserverBag: @unchecked Sendable {
        private let lock = NSLock()
        private var workspace: [NSObjectProtocol] = []
        private var distributed: [NSObjectProtocol] = []

        func addWorkspace(_ token: NSObjectProtocol) {
            lock.lock(); workspace.append(token); lock.unlock()
        }

        func addDistributed(_ token: NSObjectProtocol) {
            lock.lock(); distributed.append(token); lock.unlock()
        }

        func removeAll() {
            lock.lock()
            let ws = workspace
            let dist = distributed
            workspace.removeAll()
            distributed.removeAll()
            lock.unlock()
            for o in ws { NSWorkspace.shared.notificationCenter.removeObserver(o) }
            for o in dist { DistributedNotificationCenter.default().removeObserver(o) }
        }
    }

    deinit {
        observerBag.removeAll()
    }

    public init(
        social: SocialCoordinator,
        keyStore: E2EEKeyStore = GatedE2EEKeyStore(),
        microphone: MicrophoneAuthorizer = SystemMicrophoneAuthorizer(),
        makeEngine: @escaping @MainActor () -> VoiceMediaEngine? = { WebRTCVoiceEngine() },
        observeSystem: Bool = true
    ) {
        self.social = social
        self.keyStore = keyStore
        self.idleProbe = SystemIdleProbe()
        self.calls = CallManager(transport: social.realtimeClient, microphone: microphone, makeEngine: makeEngine)
        self.poller = FriendsRefreshPoller { [weak self] in self?.pollTick() }
        if let data = UserDefaults.standard.dictionary(forKey: seenDefaultsKey) as? [String: Double] {
            seen = data.mapValues { Date(timeIntervalSince1970: $0) }
        }
        wire()
        if observeSystem { installSystemObservers() }
        accountChanged(social.accountMode)
    }

    public var myId: String? { social.currentUserId }
    public var canChat: Bool { social.isSignedIn && !social.needsProfileSetup }
    public var isPollerRunning: Bool { poller.isRunning }

    public var friendProfiles: [SocialProfile] {
        guard let me = myId else { return [] }
        return social.friends.filter { $0.status == .accepted }.compactMap { entry in
            entry.peerProfile ?? SocialProfile(id: entry.peerId(for: me))
        }
    }

    public func profile(for id: String) -> SocialProfile? {
        if id == myId { return social.currentProfile }
        if let p = friendProfiles.first(where: { $0.id == id }) { return p }
        for g in groups { if let p = g.members.first(where: { $0.id == id }) { return p } }
        return nil
    }

    public func displayName(_ id: String) -> String {
        if id == myId { return "You" }
        return profile(for: id)?.effectiveDisplayName ?? "Someone"
    }

    public var totalUnread: Int { unreadDM.values.reduce(0, +) + unreadGroup.values.reduce(0, +) }

    // MARK: Wiring & lifecycle

    private func wire() {
        social.onAccountModeChanged = { [weak self] mode in self?.accountChanged(mode) }
        social.resolveDisplayName = { [weak self] id in self?.displayName(id) }
        let realtime = social.realtimeClient
        realtime.auxiliaryEventHandler = { [weak self] frame in self?.handleFrame(frame) }
        realtime.onBroadcast = { [weak self] sub, event, payload in
            self?.calls.handleBroadcast(sub: sub, event: event, payload: payload)
        }
        realtime.onStudyBroadcast = { [weak self] _, event, payload in
            guard let self, event == "nudge", payload["to"]?.stringValue == self.myId,
                  let from = payload["from"]?.stringValue else { return }
            self.notice = "\(self.displayName(from)) nudged you to study"
            if self.settings().messageSound && !self.isFocusMuted { self.playMessageSound?() }
        }
        realtime.onChannelPresence = { [weak self] sub, state in
            self?.calls.handleVoicePresence(sub: sub, state: state)
        }
        calls.isFriend = { [weak self] id in self?.friendProfiles.contains { $0.id == id } ?? false }
        calls.isDoNotDisturb = { [weak self] in self?.isFocusMuted ?? false }
        calls.groupMembers = { [weak self] gid in self?.groups.first { $0.id == gid }?.memberIds ?? [] }
        calls.deviceIds = { [weak self] in
            let s = self?.settings() ?? LumiSettings()
            return (s.callMicId.isEmpty ? nil : s.callMicId, s.callSpeakerId.isEmpty ? nil : s.callSpeakerId)
        }
        calls.onRinging = { [weak self] caller in self?.ringtone?(caller != nil) }
        calls.onIncomingCallChanged = { [weak self] caller in self?.onIncomingCallChanged?(caller) }
    }

    private func accountChanged(_ mode: SocialAccountMode) {
        if case .signedIn(let uid, _) = mode {
            guard activeUserId != uid else { return }
            teardownSession(clearSeenMetadata: false)
            activeUserId = uid
            let gen = sessionGeneration
            calls.activate(userId: uid)
            poller.start()
            bootstrapTask = Task { [weak self] in
                guard let self, !Task.isCancelled, gen == self.sessionGeneration else { return }
                await self.bootstrap()
            }
        } else {
            teardownSession(clearSeenMetadata: true)
        }
    }

    /// Releases calls, voice, timers and every cached plaintext. Runs on any sign-out path.
    private func teardownSession(clearSeenMetadata: Bool = true) {
        sessionGeneration &+= 1
        calls.deactivate()
        poller.stop()
        bootstrapTask?.cancel()
        bootstrapTask = nil
        pollTask?.cancel()
        pollTask = nil
        groupsRefreshTask?.cancel()
        groupsRefreshTask = nil
        for task in realtimeIngestTasks.values { task.cancel() }
        realtimeIngestTasks.removeAll()
        activeUserId = nil
        identity = nil
        peerKeys = [:]
        groupKeys = [:]
        e2ee = .off
        myKid = nil
        hasBackup = false
        backedUp = false
        dmThreads = [:]
        groupThreads = [:]
        quotes = [:]
        unreadDM = [:]
        unreadGroup = [:]
        lastDMActivity = [:]
        groupReads = [:]
        blocked = []
        groups = []
        groupInvites = []
        groupKeyNotice = [:]
        studyDays = [:]
        openConversation = nil
        mediaCache = [:]
        mediaCacheOrder = []
        mediaCacheBytes = 0
        autoAway = false
        if clearSeenMetadata {
            UserDefaults.standard.removeObject(forKey: seenDefaultsKey)
            seen = [:]
        }
    }

    /// Sign out from the Profile page: hang up, then the coordinator clears tokens and realtime.
    public func signOut() async {
        calls.deactivate()
        await social.signOut()
        teardownSession(clearSeenMetadata: true)
    }

    /// "Disconnect everything": sign out and also remove this Mac's encrypted-chat keys from the Keychain.
    public func disconnectEverything() async {
        await signOut()
        try? keyStore.deleteAll()
        UserDefaults.standard.removeObject(forKey: seenDefaultsKey)
        seen = [:]
    }

    /// App quit: drop mic/peers immediately.
    public func shutdown() {
        calls.deactivate()
        poller.stop()
        bootstrapTask?.cancel()
        bootstrapTask = nil
        pollTask?.cancel()
        pollTask = nil
        groupsRefreshTask?.cancel()
        groupsRefreshTask = nil
        for task in realtimeIngestTasks.values { task.cancel() }
        realtimeIngestTasks.removeAll()
        observerBag.removeAll()
    }

    private func installSystemObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        observerBag.addWorkspace(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.poller.systemWillSleep()
                self?.calls.handleSystemWillSleep()
            }
        })
        observerBag.addWorkspace(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.poller.systemWillSleep() }
        })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observerBag.addWorkspace(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.poller.systemDidWake() }
            })
        }
        let dc = DistributedNotificationCenter.default()
        observerBag.addDistributed(dc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.poller.systemWillSleep() }
        })
        observerBag.addDistributed(dc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.poller.systemDidWake() }
        })
    }

    private func bootstrap() async {
        let gen = sessionGeneration
        await bootstrapE2EE()
        guard !Task.isCancelled, gen == sessionGeneration else { return }
        await refreshInbox()
        guard !Task.isCancelled, gen == sessionGeneration else { return }
        await refreshGroups()
        guard !Task.isCancelled, gen == sessionGeneration else { return }
        await refreshBlocks()
    }

    private func pollTick() {
        pollTask?.cancel()
        let gen = sessionGeneration
        pollTask = Task { [weak self] in
            guard let self, !Task.isCancelled, gen == self.sessionGeneration, self.social.isSignedIn else { return }
            await self.social.refreshAll()
            guard !Task.isCancelled, gen == self.sessionGeneration else { return }
            await self.refreshInbox()
            guard !Task.isCancelled, gen == self.sessionGeneration else { return }
            await self.refreshGroups()
            guard !Task.isCancelled, gen == self.sessionGeneration else { return }
            await self.updateAutoAway()
        }
    }

    private func session() async throws -> SocialSession {
        try await social.authClient.validSession()
    }

    private var client: SeeLumiSocialClient { social.socialClient }

    private func report(_ error: Error) {
        if SocialError.isCancellation(error) || Task.isCancelled { return }
        errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    public func clearNotices() {
        notice = nil
        errorText = nil
    }

    // MARK: E2EE identity (Lumi `vs`)

    static func isSchemaMissing(_ message: String) -> Bool {
        message.range(of: #"e2ee_|relation .* does not exist|schema cache"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public func bootstrapE2EE() async {
        guard let uid = myId else { e2ee = .off; return }
        let gen = sessionGeneration
        e2ee = .loading
        do {
            let s = try await session()
            guard !Task.isCancelled, gen == sessionGeneration else { return }
            // Off the main thread: a Keychain ACL prompt must never freeze the notch.
            let store = keyStore
            let local = try await Task.detached(priority: .userInitiated) { try store.load(userId: uid) }.value
            guard !Task.isCancelled, gen == sessionGeneration else { return }
            async let remoteTask = client.fetchE2EEKeys(userIds: [uid], accessToken: s.accessToken)
            async let backupTask = client.fetchE2EEBackup(userId: uid, accessToken: s.accessToken)
            let remote = try await remoteTask[uid] ?? []
            let backup = try? await backupTask
            guard !Task.isCancelled, gen == sessionGeneration else { return }
            peerKeys[uid] = remote
            hasBackup = backup != nil
            let latest = remote.first
            if let local, latest == nil || latest?.kid == local.kid {
                if latest == nil { try await client.publishE2EEKey(userId: uid, identity: local, accessToken: s.accessToken) }
                guard !Task.isCancelled, gen == sessionGeneration else { return }
                identity = local
                myKid = local.kid
                backedUp = backup?.kid == local.kid
                e2ee = .ready
            } else if let local {
                identity = local
                myKid = local.kid
                backedUp = false
                e2ee = .replaced
            } else if latest != nil {
                e2ee = backup != nil ? .needsRestore : .lost
            } else {
                let fresh = E2EECrypto.generateIdentity()
                try keyStore.save(fresh, userId: uid)
                try await client.publishE2EEKey(userId: uid, identity: fresh, accessToken: s.accessToken)
                guard !Task.isCancelled, gen == sessionGeneration else { return }
                identity = fresh
                myKid = fresh.kid
                e2ee = .ready
            }
            peerKeys.removeValue(forKey: uid)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled || gen != sessionGeneration { return }
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            e2ee = Self.isSchemaMissing(message) ? .unavailable : .error(message)
        }
    }

    /// `ys`: saves a passphrase backup of this Mac's key (PBKDF2 600k, stored in `e2ee_backups`).
    public func backUpKey(passphrase: String) async -> String? {
        guard let uid = myId, let identity else { return "No key on this device yet" }
        guard passphrase.count >= 8 else { return "Use at least 8 characters" }
        do {
            let backup = try await Task.detached { try E2EECrypto.makeBackup(identity: identity, passphrase: passphrase) }.value
            let s = try await session()
            try await client.saveE2EEBackup(userId: uid, backup: backup, accessToken: s.accessToken)
            backedUp = true
            hasBackup = true
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// `bs`: restores the key from the passphrase backup and republishes it if needed.
    public func restoreKey(passphrase: String) async -> String? {
        guard let uid = myId else { return "Not signed in" }
        do {
            let s = try await session()
            guard let backup = try await client.fetchE2EEBackup(userId: uid, accessToken: s.accessToken) else { return "There is no backup on this account" }
            let restored: E2EECrypto.Identity
            do {
                restored = try await Task.detached { try E2EECrypto.restoreBackup(backup, passphrase: passphrase) }.value
            } catch { return "That passphrase doesn't unlock the backup" }
            try keyStore.save(restored, userId: uid)
            let latest = try await client.fetchE2EEKeys(userIds: [uid], accessToken: s.accessToken)[uid]?.first
            if latest?.kid != restored.kid { try await client.publishE2EEKey(userId: uid, identity: restored, accessToken: s.accessToken) }
            identity = restored
            myKid = restored.kid
            backedUp = true
            hasBackup = true
            e2ee = .ready
            await reloadOpenConversation()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// `xs`: makes this Mac's key the account key again (after `replaced`).
    public func useThisMacKey() async -> String? {
        guard let uid = myId, let identity else { return "No key on this device" }
        do {
            let s = try await session()
            try await client.publishE2EEKey(userId: uid, identity: identity, accessToken: s.accessToken)
            backedUp = false
            e2ee = .ready
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// `Ss`: new key pair (old encrypted messages stay unreadable here).
    public func startFreshKey() async -> String? {
        guard let uid = myId else { return "Not signed in" }
        do {
            let s = try await session()
            let fresh = E2EECrypto.generateIdentity()
            try keyStore.save(fresh, userId: uid)
            try await client.publishE2EEKey(userId: uid, identity: fresh, accessToken: s.accessToken)
            identity = fresh
            myKid = fresh.kid
            backedUp = false
            e2ee = .ready
            groupKeys = [:]
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    private func fetchKeysStrict(for userId: String) async throws -> [E2EEPublicKeyRow] {
        let s = try await session()
        let map = try await client.fetchE2EEKeys(userIds: [userId], accessToken: s.accessToken)
        let rows = map[userId] ?? []
        peerKeys[userId] = rows
        return rows
    }

    private func keys(for userId: String, force: Bool = false) async -> [E2EEPublicKeyRow] {
        if !force, let cached = peerKeys[userId] { return cached }
        guard let s = try? await session(),
              let rows = try? await client.fetchE2EEKeys(userIds: [userId], accessToken: s.accessToken)[userId] else {
            return peerKeys[userId] ?? []
        }
        peerKeys[userId] = rows
        return rows
    }

    private func prefetchKeys(_ ids: [String]) async {
        let missing = ids.filter { peerKeys[$0] == nil }
        guard !missing.isEmpty, let s = try? await session(),
              let rows = try? await client.fetchE2EEKeys(userIds: missing, accessToken: s.accessToken) else { return }
        for (k, v) in rows { peerKeys[k] = v }
    }

    private func key(for userId: String, kid: String) async -> E2EEPublicKeyRow? {
        if let hit = await keys(for: userId).first(where: { $0.kid == kid }) { return hit }
        return await keys(for: userId, force: true).first { $0.kid == kid }
    }

    /// Lumi `Fs`: what the DM composer can promise.
    public func dmEncryptionMode(peerId: String) -> String {
        switch e2ee {
        case .unavailable, .off: return "unavailable"
        case .loading: return "loading"
        case .ready: return (peerKeys[peerId]?.isEmpty == false) ? "e2ee" : "peer-missing"
        default: return "locked"
        }
    }

    public func safetyNumber(peerId: String) async -> [String]? {
        guard let me = myId, let identity, let theirs = await keys(for: peerId).first else { return nil }
        return E2EECrypto.safetyNumber(userA: me, jwkA: identity.publicJwk, userB: peerId, jwkB: theirs.publicKey)
    }

    // MARK: Decrypt helpers

    private func decode(_ m: ChatMessage, plaintext: String, lock: ChatItem.Lock) -> ChatItem {
        var text = plaintext
        var media: ChatMedia?
        if m.kind == "media", let data = plaintext.data(using: .utf8),
           let obj = try? JSONDecoder().decode([String: SocialJSONValue].self, from: data), let parsed = ChatMedia.parse(obj) {
            media = parsed
            text = parsed.caption ?? ""
        }
        return ChatItem(id: m.id, senderId: m.senderId, recipientId: m.recipientId, groupId: m.groupId, kind: m.kind,
                        text: text, media: media, replyToId: m.replyToId, createdAt: m.createdAt, readAt: m.readAt, lock: lock)
    }

    private func locked(_ m: ChatMessage) -> ChatItem {
        ChatItem(id: m.id, senderId: m.senderId, recipientId: m.recipientId, groupId: m.groupId, kind: m.kind,
                 text: "", media: nil, replyToId: m.replyToId, createdAt: m.createdAt, readAt: m.readAt, lock: .locked)
    }

    /// Lumi `Ls`.
    func decryptDM(_ m: ChatMessage) async -> ChatItem {
        guard m.body.hasPrefix(E2EECrypto.dmPrefix) else { return decode(m, plaintext: m.body, lock: .plain) }
        guard let me = myId, let identity, let env = E2EECrypto.parseDM(m.body) else { return locked(m) }
        let mine = m.senderId == me
        let peerId = mine ? (m.recipientId ?? "") : m.senderId
        guard identity.kid == (mine ? env.senderKid : env.recipientKid),
              let peer = await key(for: peerId, kid: mine ? env.recipientKid : env.senderKid) else { return locked(m) }
        do {
            let text = try E2EECrypto.decryptDM(body: m.body, senderId: m.senderId, recipientId: m.recipientId ?? "",
                                                kind: m.kind, myId: me, identity: identity, peer: peer.peerKey)
            return decode(m, plaintext: text, lock: .encrypted)
        } catch { return locked(m) }
    }

    /// Lumi `Xs`.
    func decryptGroupMessage(_ m: ChatMessage) async -> ChatItem {
        guard m.body.hasPrefix(E2EECrypto.groupPrefix) else { return decode(m, plaintext: m.body, lock: .plain) }
        guard let gid = m.groupId, let epoch = E2EECrypto.parseGroupEpoch(m.body),
              let raw = await groupKey(gid: gid, epoch: epoch) else { return locked(m) }
        do {
            let text = try E2EECrypto.decryptGroup(body: m.body, groupKey: raw, groupId: gid, senderId: m.senderId, kind: m.kind)
            return decode(m, plaintext: text, lock: .encrypted)
        } catch { return locked(m) }
    }

    // MARK: Group keys (Lumi `Hs` / `Us` / `Js`)

    private func groupKey(gid: String, epoch: Int) async -> Data? {
        if let hit = groupKeys[gid]?[epoch] { return hit }
        guard let me = myId, let identity, let s = try? await session(),
              let row = try? await client.fetchWrappedGroupKey(groupId: gid, epoch: epoch, userId: me, recipientKid: identity.kid, accessToken: s.accessToken),
              let wrapped = row.wrapped, let wrapperKid = row.wrapperKid, let wrapperPub = row.wrapperPub else { return nil }
        // Require verified group membership and published public key match for the wrapper (never bypass when wrapped_by is nil).
        guard let by = row.wrappedBy, !by.isEmpty else { return nil }
        guard let group = groups.first(where: { $0.id == gid }), group.memberIds.contains(by) else { return nil }
        guard let published = await key(for: by, kid: wrapperKid),
              published.publicKey.x == wrapperPub.x,
              published.publicKey.y == wrapperPub.y else { return nil }
        guard let raw = try? E2EECrypto.unwrapGroupKey(wrapped: wrapped, myId: me, identity: identity, wrapperKid: wrapperKid, wrapperJwk: wrapperPub, groupId: gid, epoch: epoch) else { return nil }
        groupKeys[gid, default: [:]][epoch] = raw
        return raw
    }

    private func wrapRows(gid: String, epoch: Int, raw: Data, recipients: [String]) async -> [GroupKeyRow] {
        guard let me = myId, let identity else { return [] }
        var rows: [GroupKeyRow] = []
        for uid in recipients {
            let peer: E2EECrypto.PeerKey?
            if uid == me {
                peer = .init(userId: me, kid: identity.kid, jwk: identity.publicJwk)
            } else {
                peer = await keys(for: uid).first?.peerKey
            }
            guard let peer, let wrapped = try? E2EECrypto.wrapGroupKey(raw: raw, wrapper: identity, recipient: peer, groupId: gid, epoch: epoch) else { continue }
            rows.append(GroupKeyRow(groupId: gid, epoch: epoch, userId: uid, recipientKid: peer.kid, wrapped: wrapped,
                                    wrappedBy: me, wrapperKid: identity.kid, wrapperPub: identity.publicJwk))
        }
        return rows
    }

    enum GroupKeyOutcome { case key(epoch: Int, raw: Data), unavailable, waiting, loading, locked }

    func currentGroupKey(gid: String, attempt: Int = 0) async -> GroupKeyOutcome {
        switch e2ee {
        case .unavailable, .off: return .unavailable
        case .loading: return .loading
        case .ready: break
        default: return .locked
        }
        guard let me = myId, let group = groups.first(where: { $0.id == gid }) else { return .waiting }
        let members = group.memberIds
        let index: [GroupKeyRow]
        do {
            let s = try await session()
            index = try await client.fetchGroupKeyIndex(groupId: gid, accessToken: s.accessToken)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return message.range(of: #"group_keys|does not exist|schema cache"#, options: [.regularExpression, .caseInsensitive]) != nil ? .unavailable : .waiting
        }
        await prefetchKeys(members)
        var withKeys: [String] = []
        for m in members where m == me || !(peerKeys[m] ?? []).isEmpty { withKeys.append(m) }
        let latest = index.first?.epoch ?? 0
        let latestRows = index.filter { $0.epoch == latest }
        let stale = latestRows.contains { !members.contains($0.userId) }
        if latest > 0 && !stale {
            guard let raw = await groupKey(gid: gid, epoch: latest) else { return .waiting }
            var missing: [String] = []
            for m in withKeys {
                let kid = m == me ? identity?.kid : peerKeys[m]?.first?.kid
                if let kid, !latestRows.contains(where: { $0.userId == m && $0.recipientKid == kid }) { missing.append(m) }
            }
            if !missing.isEmpty, let s = try? await session() {
                let rows = await wrapRows(gid: gid, epoch: latest, raw: raw, recipients: missing)
                try? await client.storeGroupKeys(rows, ignoreDuplicates: true, accessToken: s.accessToken)
            }
            return .key(epoch: latest, raw: raw)
        }
        let epoch = latest + 1
        guard let raw = try? E2EECrypto.secureRandomBytes(32) else { return .waiting }
        let recipients = withKeys.contains(me) ? withKeys : [me] + withKeys
        let rows = await wrapRows(gid: gid, epoch: epoch, raw: raw, recipients: recipients)
        do {
            let s = try await session()
            try await client.storeGroupKeys(rows, ignoreDuplicates: false, accessToken: s.accessToken)
            groupKeys[gid, default: [:]][epoch] = raw
            return .key(epoch: epoch, raw: raw)
        } catch {
            return attempt < 2 ? await currentGroupKey(gid: gid, attempt: attempt + 1) : .waiting
        }
    }

    /// Members that never opened encrypted chat (Lumi `Gs`): their copy of the key can't be made yet.
    public func membersWithoutKeys(gid: String) -> [String] {
        guard let g = groups.first(where: { $0.id == gid }) else { return [] }
        return g.memberIds.filter { $0 != myId && peerKeys[$0]?.isEmpty == true }
    }

    // MARK: Share to chat (Notes → Chat)

    /// Friends and groups a note can be sent to, in the order the People pages show them.
    public var shareTargets: [ChatShareTarget] {
        guard canChat else { return [] }
        let blockedIds = Set(blocked.map(\.id))
        let friends = friendProfiles.filter { !blockedIds.contains($0.id) }.map {
            ChatShareTarget(ref: .direct($0.id), name: $0.effectiveDisplayName, isGroup: false)
        }
        let groupTargets = groups.map { ChatShareTarget(ref: .group($0.id), name: $0.name, isGroup: true) }
        return friends + groupTargets
    }

    /// "Send note to chat": same encrypted path as the composer (`send`). Returns an error message or nil.
    @discardableResult
    public func sendNote(_ noteBody: String, to ref: ConversationRef) async -> String? {
        guard canChat else { return "Sign in to SeeLumi to chat" }
        guard let text = ChatShareTarget.message(fromNote: noteBody) else { return "This note is empty" }
        return await send(text, to: ref)
    }

    // MARK: Conversations

    public func open(_ ref: ConversationRef?) async {
        openConversation = ref
        guard let ref else { return }
        await reload(ref)
    }

    private func reloadOpenConversation() async {
        if let ref = openConversation { await reload(ref) }
    }

    private func reload(_ ref: ConversationRef) async {
        guard let me = myId else { return }
        let gen = sessionGeneration
        isLoadingThread = true
        defer { isLoadingThread = false }
        do {
            let s = try await session()
            guard !Task.isCancelled, gen == sessionGeneration else { return }
            switch ref {
            case .direct(let peer):
                markSeen("dm:\(peer)")
                unreadDM[peer] = 0
                if settings().readReceipts { try? await client.markDMsRead(friendId: peer, accessToken: s.accessToken) }
                _ = await keys(for: peer, force: true)
                let rows = try await client.fetchDMThread(userId: me, peerId: peer, accessToken: s.accessToken)
                var items: [ChatItem] = []
                for r in rows { items.append(await decryptDM(r)) }
                guard !Task.isCancelled, gen == sessionGeneration, openConversation == ref else { return }
                dmThreads[peer] = items
                errorText = nil
                await loadQuotes(items, table: "messages")
            case .group(let gid):
                markSeen("group:\(gid)")
                unreadGroup[gid] = 0
                if case .waiting = await currentGroupKey(gid: gid) {
                    groupKeyNotice[gid] = "This group's key hasn't reached you yet. It arrives when another member opens the chat."
                } else {
                    groupKeyNotice[gid] = nil
                }
                let rows = try await client.fetchGroupThread(groupId: gid, accessToken: s.accessToken)
                var items: [ChatItem] = []
                for r in rows { items.append(await decryptGroupMessage(r)) }
                guard !Task.isCancelled, gen == sessionGeneration, openConversation == ref else { return }
                groupThreads[gid] = items
                errorText = nil
                await loadQuotes(items, table: "group_messages")
                if let last = items.last?.numericId, last > 0 {
                    try? await client.markGroupRead(groupId: gid, userId: me, lastReadId: last, accessToken: s.accessToken)
                }
            }
        } catch {
            guard gen == sessionGeneration else { return }
            report(error)
        }
    }

    private func loadQuotes(_ items: [ChatItem], table: String) async {
        let have = Set(items.map(\.id))
        let missing = Array(Set(items.compactMap(\.replyToId).filter { !have.contains($0) && quotes[$0] == nil }))
        guard !missing.isEmpty, let s = try? await session(),
              let rows = try? await client.fetchMessages(ids: missing, table: table, accessToken: s.accessToken) else { return }
        for r in rows { quotes[r.id] = table == "messages" ? await decryptDM(r) : await decryptGroupMessage(r) }
    }

    public func quote(for item: ChatItem) -> ChatItem? {
        guard let rid = item.replyToId else { return nil }
        let thread: [ChatItem] = item.groupId.flatMap { groupThreads[$0] } ?? dmThreads[item.recipientId == myId ? item.senderId : (item.recipientId ?? "")] ?? []
        return thread.first { $0.id == rid } ?? quotes[rid]
    }

    /// Send text (≤2000) or a prepared photo. Returns an error message or nil.
    @discardableResult
    public func send(_ text: String, to ref: ConversationRef, replyTo: String? = nil, mediaJSON: [String: SocialJSONValue]? = nil) async -> String? {
        guard let me = myId else { return "Not signed in" }
        let body = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        if body.isEmpty && mediaJSON == nil { return nil }
        var payload = body
        let kind = mediaJSON == nil ? "text" : "media"
        if var media = mediaJSON {
            if !body.isEmpty { media["caption"] = .string(body) }
            payload = (try? String(data: JSONEncoder().encode(SocialJSONValue.object(media)), encoding: .utf8)) ?? ""
        }
        do {
            let s = try await session()
            switch ref {
            case .direct(let peer):
                if blocked.contains(where: { $0.id == peer }) { return "Unblock them to send messages" }
                let wire: String
                switch e2ee {
                case .unavailable, .off:
                    wire = payload
                case .ready:
                    guard let identity else { return "Unlock encrypted chat on this device first" }
                    let peerKeyRows: [E2EEPublicKeyRow]
                    do {
                        peerKeyRows = try await fetchKeysStrict(for: peer)
                    } catch {
                        return "Could not verify recipient's encryption key. Message not sent."
                    }
                    if let theirs = peerKeyRows.first {
                        wire = try E2EECrypto.encryptDM(plaintext: payload, senderId: me, identity: identity, recipient: theirs.peerKey, kind: kind)
                    } else {
                        if kind == "media" { return "Photos are only sent end-to-end encrypted" }
                        wire = payload // Lumi: peer explicitly has no key on server -> plaintext
                    }
                default:
                    return "Unlock encrypted chat on this device first"
                }
                let row = try await client.insertDM(senderId: me, recipientId: peer, kind: kind, body: wire, replyTo: replyTo, accessToken: s.accessToken)
                let item = await decryptDM(row)
                if !(dmThreads[peer]?.contains { $0.id == item.id } ?? false) { dmThreads[peer, default: []].append(item) }
                lastDMActivity[peer] = item.createdAt
            case .group(let gid):
                let wire: String
                switch await currentGroupKey(gid: gid) {
                case .unavailable:
                    if kind == "media" { return "Photos are only sent end-to-end encrypted, which needs e2ee.sql on the server" }
                    wire = payload
                case .waiting: return "This group's key hasn't reached you yet. It arrives when another member opens the chat."
                case .loading: return "Encryption is still starting, try again in a moment"
                case .locked: return "Unlock encrypted chat on this device first"
                case .key(let epoch, let raw):
                    wire = try E2EECrypto.encryptGroup(plaintext: payload, groupKey: raw, groupId: gid, senderId: me, kind: kind, epoch: epoch)
                }
                let row = try await client.insertGroupMessage(groupId: gid, senderId: me, kind: kind, body: wire, replyTo: replyTo, accessToken: s.accessToken)
                let item = await decryptGroupMessage(row)
                if !(groupThreads[gid]?.contains { $0.id == item.id } ?? false) { groupThreads[gid, default: []].append(item) }
            }
            return nil
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return nil }
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            if message.contains("reply_to") { return "Replies need the latest schema.sql run on the server" }
            if message.lowercased().contains("check constraint") { return "Encrypted messages and photos need e2ee.sql run on the server" }
            return message
        }
    }

    /// Photo → encrypted blob in `chat-media` → media envelope (Lumi `N0`), then `send`.
    public func sendPhoto(fileURL: URL, caption: String, to ref: ConversationRef) async -> String? {
        guard let me = myId else { return "Not signed in" }
        guard e2ee == .ready else {
            return e2ee == .unavailable ? "Photos are only sent end-to-end encrypted, which needs e2ee.sql on the server" : "Unlock encrypted chat on this device first"
        }
        guard let prepared = ChatImageEncoder.prepare(fileURL: fileURL) else { return "Could not prepare the image" }
        do {
            let enc = try E2EECrypto.encryptMedia(prepared.bytes)
            let path = "\(me)/\(E2EECrypto.base64URL(try E2EECrypto.secureRandomBytes(16)))"
            let s = try await session()
            do {
                try await client.uploadChatMedia(path: path, ciphertext: enc.ciphertext, accessToken: s.accessToken)
            } catch {
                let m = ((error as? LocalizedError)?.errorDescription ?? "").lowercased()
                if m.contains("bucket") { return "Photos need e2ee.sql run on the server" }
                if m.contains("row-level security") || m.contains("policy") { return "Photo storage is full right now. Try again in a day or two." }
                throw error
            }
            var media: [String: SocialJSONValue] = [
                "v": .int(1), "type": .string("image"), "mime": .string(prepared.mime),
                "w": .int(prepared.width), "h": .int(prepared.height), "size": .int(prepared.bytes.count),
                "path": .string(path), "key": .string(enc.key), "iv": .string(enc.iv)
            ]
            if let thumb = prepared.thumbDataURL { media["thumb"] = .string(thumb) }
            return await send(caption, to: ref, mediaJSON: media)
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// Downloads + decrypts a photo (Lumi `L0`). Expired uploads (404) return nil.
    public func loadMedia(_ media: ChatMedia) async -> Data? {
        guard let path = media.path, let key = media.key, let iv = media.iv else { return nil }
        if let hit = mediaCache[path] {
            touchMediaCache(path)
            return hit
        }
        let gen = sessionGeneration
        guard let s = try? await session(), let blob = try? await client.downloadChatMedia(path: path, accessToken: s.accessToken),
              let plain = try? E2EECrypto.decryptMedia(blob, key: key, iv: iv) else { return nil }
        guard gen == sessionGeneration else { return nil }
        storeMediaCache(plain, for: path)
        return plain
    }

    private func touchMediaCache(_ path: String) {
        if let idx = mediaCacheOrder.firstIndex(of: path) {
            mediaCacheOrder.remove(at: idx)
            mediaCacheOrder.append(path)
        }
    }

    private func storeMediaCache(_ data: Data, for path: String) {
        if let existing = mediaCache[path] {
            mediaCacheBytes = max(0, mediaCacheBytes - existing.count)
            mediaCacheOrder.removeAll { $0 == path }
        }
        mediaCache[path] = data
        mediaCacheOrder.append(path)
        mediaCacheBytes += data.count
        while mediaCacheOrder.count > Self.maxMediaCacheEntries
            || (mediaCacheBytes > Self.maxMediaCacheBytes && mediaCacheOrder.count > 1)
        {
            let evicted = mediaCacheOrder.removeFirst()
            if let removed = mediaCache.removeValue(forKey: evicted) {
                mediaCacheBytes = max(0, mediaCacheBytes - removed.count)
            }
        }
    }

    // MARK: Inbox / unread (Lumi friends hook `N` + groups hook `O`)

    private func markSeen(_ key: String) {
        seen[key] = Date()
        UserDefaults.standard.set(seen.mapValues { $0.timeIntervalSince1970 }, forKey: seenDefaultsKey)
    }

    public func refreshInbox() async {
        guard let me = myId, let s = try? await session() else { return }
        if let unread = try? await client.fetchUnreadDMs(userId: me, accessToken: s.accessToken) {
            var counts: [String: Int] = [:]
            for m in unread where m.createdAt > (seen["dm:\(m.senderId)"] ?? .distantPast) {
                if case .direct(m.senderId) = openConversation { continue }
                counts[m.senderId, default: 0] += 1
            }
            unreadDM = counts
        }
        if let recent = try? await client.fetchRecentDMActivity(userId: me, accessToken: s.accessToken) {
            var last: [String: Date] = [:]
            for m in recent {
                let peer = m.senderId == me ? (m.recipientId ?? "") : m.senderId
                if last[peer] == nil { last[peer] = m.createdAt }
            }
            lastDMActivity = last
        }
    }

    public func refreshGroups() async {
        guard let me = myId else { return }
        let gen = sessionGeneration
        guard let s = try? await session(), !Task.isCancelled, gen == sessionGeneration else { return }
        do {
            let result = try await client.fetchPeopleGroups(userId: me, accessToken: s.accessToken)
            guard !Task.isCancelled, gen == sessionGeneration else { return }
            groups = result.groups
            groupInvites = result.invites
            errorText = nil
            for g in groups { social.realtimeClient.joinStudyGroup(g.id) }
            let ids = groups.map(\.id)
            let reads = (try? await client.fetchGroupReads(userId: me, accessToken: s.accessToken)) ?? [:]
            if let candidates = try? await client.fetchGroupUnreadCandidates(groupIds: ids, excluding: me, accessToken: s.accessToken) {
                guard !Task.isCancelled, gen == sessionGeneration else { return }
                var counts: [String: Int] = [:]
                for m in candidates {
                    guard let gid = m.groupId, m.kind != "join" else { continue }
                    if case .group(gid) = openConversation { continue }
                    if m.numericId > (reads[gid] ?? 0), m.createdAt > (seen["group:\(gid)"] ?? .distantPast) { counts[gid, default: 0] += 1 }
                }
                unreadGroup = counts
            }
            await refreshStudyDays()
        } catch {
            guard gen == sessionGeneration else { return }
            report(error)
        }
    }

    /// 7-day `study_days` for everyone in a group, for "Goal: x/7" and today's progress.
    public func refreshStudyDays() async {
        let ids = Array(Set(groups.flatMap(\.memberIds) + friendProfiles.map(\.id) + [myId ?? ""])).filter { !$0.isEmpty }
        guard !ids.isEmpty, let s = try? await session() else { return }
        let since = SocialDateCodec.dayKey(for: Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date())
        guard let rows = try? await client.fetchStudyDays(userIds: ids, sinceDay: since, accessToken: s.accessToken) else { return }
        var map: [String: [String: Int]] = [:]
        for r in rows { map[r.userId, default: [:]][r.day] = r.minutes }
        studyDays = map
    }

    /// Days in the last 7 a member met the group's daily goal (Lumi "Goal: {time} a day, {n} days a week").
    public func goalDaysMet(userId: String, goalMinutes: Int) -> Int {
        (studyDays[userId] ?? [:]).values.filter { $0 >= max(1, goalMinutes) }.count
    }

    public func todayMinutes(userId: String) -> Int {
        studyDays[userId]?[SocialDateCodec.dayKey(for: Date())] ?? 0
    }

    public func refreshBlocks() async {
        guard let me = myId, let s = try? await session() else { return }
        guard let ids = try? await client.fetchBlockedIds(userId: me, accessToken: s.accessToken) else { return }
        let profiles = (try? await client.fetchProfiles(ids: ids, accessToken: s.accessToken)) ?? [:]
        blocked = ids.compactMap { profiles[$0] ?? SocialProfile(id: $0) }
    }

    // MARK: Realtime

    private func handleFrame(_ frame: PhoenixFrame) {
        guard frame.event == "postgres_changes" else { return }
        poller.noteRealtimeActivity()
        let data = frame.payload["data"]?.objectValue ?? frame.payload
        guard let table = data["table"]?.stringValue else { return }
        let type = data["type"]?.stringValue ?? data["eventType"]?.stringValue ?? ""
        let record = data["record"]?.objectValue ?? data["new"]?.objectValue ?? [:]
        switch table {
        case "messages" where type == "INSERT":
            guard let row = Self.message(from: record) else { return }
            launchIngest { await $0.ingestDM(row) }
        case "messages" where type == "UPDATE":
            guard let row = Self.message(from: record) else { return }
            applyDMReadUpdate(row)
        case "group_messages" where type == "INSERT":
            guard let row = Self.message(from: record) else { return }
            launchIngest { await $0.ingestGroupMessage(row) }
        case "group_reads":
            applyGroupReadUpdate(record)
        case "groups", "group_members":
            scheduleGroupsRefresh()
        default:
            break
        }
    }

    private func launchIngest(_ op: @escaping @MainActor (PeopleCoordinator) async -> Void) {
        let id = UUID()
        let gen = sessionGeneration
        realtimeIngestTasks[id] = Task { [weak self] in
            defer { self?.realtimeIngestTasks.removeValue(forKey: id) }
            guard let self, !Task.isCancelled, gen == self.sessionGeneration else { return }
            await op(self)
        }
    }

    private func applyDMReadUpdate(_ row: ChatMessage) {
        guard let me = myId, let readAt = row.readAt else { return }
        let peer = row.senderId == me ? (row.recipientId ?? "") : row.senderId
        guard !peer.isEmpty, var items = dmThreads[peer],
              let idx = items.firstIndex(where: { $0.id == row.id }) else { return }
        items[idx].readAt = readAt
        dmThreads[peer] = items
    }

    private func applyGroupReadUpdate(_ record: [String: SocialJSONValue]) {
        guard let gid = record["group_id"]?.stringValue,
              let uid = record["user_id"]?.stringValue,
              let lastRead = record["last_read_id"]?.intValue else { return }
        groupReads[gid, default: [:]][uid] = max(groupReads[gid]?[uid] ?? 0, lastRead)
    }

    static func message(from record: [String: SocialJSONValue]) -> ChatMessage? {
        guard let data = try? JSONEncoder().encode(SocialJSONValue.object(record)) else { return nil }
        return try? JSONDecoder().decode(ChatMessage.self, from: data)
    }

    private func scheduleGroupsRefresh() {
        groupsRefreshTask?.cancel()
        groupsRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshGroups()
        }
    }

    private var isFocusMuted: Bool { social.currentProfile?.presence == .dnd }

    func ingestDM(_ row: ChatMessage) async {
        guard let me = myId else { return }
        let peer = row.senderId == me ? (row.recipientId ?? "") : row.senderId
        guard row.senderId == me || row.recipientId == me else { return }
        let item = await decryptDM(row)
        lastDMActivity[peer] = item.createdAt
        if dmThreads[peer] != nil, !(dmThreads[peer]?.contains { $0.id == item.id } ?? true) {
            dmThreads[peer]?.append(item)
        }
        guard row.senderId != me else { return }
        if blocked.contains(where: { $0.id == peer }) { return }
        if openConversation == .direct(peer) {
            markSeen("dm:\(peer)")
            if settings().readReceipts, let s = try? await session() { try? await client.markDMsRead(friendId: peer, accessToken: s.accessToken) }
        } else {
            unreadDM[peer, default: 0] += 1
        }
        if settings().messageSound && !isFocusMuted { playMessageSound?() }
    }

    func ingestGroupMessage(_ row: ChatMessage) async {
        guard let me = myId, let gid = row.groupId, groups.contains(where: { $0.id == gid }) else { return }
        let item = await decryptGroupMessage(row)
        if groupThreads[gid] != nil, !(groupThreads[gid]?.contains { $0.id == item.id } ?? true) {
            groupThreads[gid]?.append(item)
        }
        if item.kind == "join" { scheduleGroupsRefresh(); return }
        guard row.senderId != me else { return }
        if openConversation == .group(gid) {
            markSeen("group:\(gid)")
            if let s = try? await session(), item.numericId > 0 {
                try? await client.markGroupRead(groupId: gid, userId: me, lastReadId: item.numericId, accessToken: s.accessToken)
            }
        } else {
            unreadGroup[gid, default: 0] += 1
        }
        if settings().messageSound && !isFocusMuted { playMessageSound?() }
    }

    // MARK: Friends actions

    public func cancelOrDecline(friendshipId: String) async {
        do {
            let s = try await session()
            try await client.deleteFriendship(id: friendshipId, accessToken: s.accessToken)
            await social.refreshAll()
        } catch { report(error) }
    }

    public func block(_ userId: String) async {
        do {
            let s = try await session()
            try await client.blockUser(userId, accessToken: s.accessToken)
            if case .direct(userId) = openConversation { openConversation = nil }
            if calls.call.peer == userId { calls.hangUp() }
            await social.refreshAll()
            await refreshBlocks()
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            let m = (error as? LocalizedError)?.errorDescription ?? ""
            errorText = m.lowercased().contains("block_user") || m.lowercased().contains("function") ? "Blocking needs blocks.sql run on the server" : m
        }
    }

    public func unblock(_ userId: String) async {
        guard let me = myId else { return }
        do {
            let s = try await session()
            try await client.unblockUser(userId, userId: me, accessToken: s.accessToken)
            await refreshBlocks()
        } catch { report(error) }
    }

    // MARK: Groups actions

    public func createGroup(name: String, color: String, invite usernames: [String], avatarDataURL: String? = nil) async -> (id: String?, error: String?) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return (nil, "Give the group a name") }
        do {
            let s = try await session()
            let id = try await client.createPeopleGroup(name: clean, color: color, accessToken: s.accessToken)
            var problems: [String] = []
            if let id {
                if let avatarDataURL {
                    do { try await client.updateGroup(groupId: id, fields: ["avatar_url": .string(avatarDataURL)], accessToken: s.accessToken) }
                    catch { problems.append("the picture needs the latest groups.sql on the server") }
                }
                var failed: [String] = []
                for u in usernames {
                    let handle = u.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "").lowercased()
                    guard !handle.isEmpty else { continue }
                    do { try await client.inviteToGroup(groupId: id, username: handle, accessToken: s.accessToken) } catch { failed.append(handle) }
                }
                if !failed.isEmpty { problems.append("@\(failed.joined(separator: ", @")) couldn't be invited") }
            }
            await refreshGroups()
            return (id, problems.isEmpty ? nil : "Group created, but \(problems.joined(separator: ", and "))")
        } catch { return (nil, (error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    public func joinGroup(input: String) async -> String? {
        if let problem = InviteCodeParser.problem(for: input) { return problem }
        do {
            let s = try await session()
            try await client.joinGroup(code: InviteCodeParser.code(from: input), accessToken: s.accessToken)
            await refreshGroups()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func invite(username: String, to gid: String) async -> String? {
        let handle = username.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "").lowercased()
        guard !handle.isEmpty else { return "Enter a username" }
        do {
            let s = try await session()
            try await client.inviteToGroup(groupId: gid, username: handle, accessToken: s.accessToken)
            await refreshGroups()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func respondInvite(_ gid: String, accept: Bool) async {
        do {
            let s = try await session()
            try await client.respondGroupInvite(groupId: gid, accept: accept, accessToken: s.accessToken)
            await refreshGroups()
        } catch { report(error) }
    }

    public func resetInviteCode(_ gid: String) async -> String? {
        do {
            let s = try await session()
            try await client.resetInviteCode(groupId: gid, accessToken: s.accessToken)
            await refreshGroups()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func renameGroup(_ gid: String, to name: String) async -> String? {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !clean.isEmpty else { return "Give the group a name" }
        return await updateGroup(gid, ["name": .string(clean)])
    }

    public func setGroupColor(_ gid: String, color: String) async -> String? {
        await updateGroup(gid, ["color": .string(color)])
    }

    public func setGroupGoal(_ gid: String, minutes: Int?, days: Int?) async -> String? {
        let r = await updateGroup(gid, ["goal_min": minutes.map { .int($0) } ?? .null, "goal_days": days.map { .int($0) } ?? .null])
        if let r, r.contains("goal_") { return "Study goals need groupstudy.sql on the server" }
        return r
    }

    private func updateGroup(_ gid: String, _ fields: [String: SocialJSONValue]) async -> String? {
        do {
            let s = try await session()
            try await client.updateGroup(groupId: gid, fields: fields, accessToken: s.accessToken)
            await refreshGroups()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func removeMember(_ userId: String, from gid: String) async {
        do {
            let s = try await session()
            try await client.removeGroupMember(groupId: gid, userId: userId, accessToken: s.accessToken)
            if userId == myId, openConversation == .group(gid) { openConversation = nil }
            if userId == myId, calls.room.groupId == gid { calls.leaveRoom() }
            await refreshGroups()
        } catch { report(error) }
    }

    public func leaveGroup(_ gid: String) async {
        guard let me = myId else { return }
        await removeMember(me, from: gid)
    }

    public func deleteGroup(_ gid: String) async {
        do {
            let s = try await session()
            try await client.deleteGroup(groupId: gid, accessToken: s.accessToken)
            if openConversation == .group(gid) { openConversation = nil }
            if calls.room.groupId == gid { calls.leaveRoom() }
            await refreshGroups()
        } catch { report(error) }
    }

    /// Lumi "nudge" on `study-<gid>` (`broadcast {from,to}`).
    public func nudge(_ userId: String, in gid: String) async -> String? {
        guard let me = myId else { return "Not signed in" }
        let sub = "study-\(gid)"
        guard social.realtimeClient.liveTopics.contains("realtime:\(sub)") else { return "Not connected" }
        do {
            try await social.realtimeClient.sendStudyBroadcast(groupId: gid, event: "nudge", payload: ["from": .string(me), "to": .string(userId)])
            notice = "Nudged \(displayName(userId))"
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    // MARK: Profile

    /// Edits the profile row (Lumi `saveProfile`: update when the row exists). Username changes are validated again here.
    public func updateProfile(username: String? = nil, displayName: String? = nil, status: String? = nil,
                              presence: SocialPresenceState? = nil, avatarEmoji: String? = nil, avatarColor: String? = nil,
                              avatarDataURL: String?? = nil) async -> String? {
        guard let me = myId else { return "Not signed in" }
        var fields: [String: SocialJSONValue] = [:]
        if let username {
            let clean = username.trimmingCharacters(in: .whitespacesAndNewlines)
            if let p = SocialCoordinatorUsernameRule.problem(clean) { return p }
            fields["username"] = .string(clean.lowercased())
        }
        if let displayName { fields["display_name"] = .string(String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))) }
        if let status { fields["status"] = .string(String(status.prefix(80))) }
        if let presence { fields["presence"] = .string(presence.rawValue) }
        if let avatarEmoji { fields["avatar_emoji"] = .string(avatarEmoji) }
        if let avatarColor { fields["avatar_color"] = .string(avatarColor) }
        if let avatarDataURL { fields["avatar_url"] = avatarDataURL.map { .string($0) } ?? .null }
        guard !fields.isEmpty else { return nil }
        do {
            let s = try await session()
            _ = try await client.updateProfileFields(userId: me, fields: fields, accessToken: s.accessToken)
            if presence != nil { autoAway = false }
            await social.refreshAll()
            return nil
        } catch let err as SocialError {
            if case .serverError(let status, let code, let message) = err {
                if status == 409 || code == "23505" { return "That username is taken" }
                if message.contains("presence") { return "Run the presence update in supabase/schema.sql first" }
            }
            return err.localizedDescription
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return nil }
            return error.localizedDescription
        }
    }

    public func usernameChecker() -> UsernameAvailabilityChecker {
        let auth = social.authClient
        let client = self.client
        let me = myId
        return UsernameAvailabilityChecker { name in
            let s = try await auth.validSession()
            return try await client.isUsernameTaken(name, excludingUserId: me, accessToken: s.accessToken)
        }
    }

    /// "Share what I'm doing": publishes (or clears) the `activity` row.
    public func publishActivity(_ text: String?) async {
        guard let me = myId, let s = try? await session() else { return }
        let value = settings().shareActivity ? text : nil
        try? await client.setActivity(userId: me, text: value, accessToken: s.accessToken)
    }

    /// Lumi: Away "switches on by itself after 5 minutes". Checked on the 60 s tick only.
    private func updateAutoAway() async {
        guard let profile = social.currentProfile else { return }
        let idle = idleProbe.secondsIdle()
        if profile.presence == .online, idle >= Self.awayAfter {
            if await updateProfile(presence: .idle) == nil { autoAway = true }
        } else if autoAway, profile.presence == .idle, idle < 60 {
            _ = await updateProfile(presence: .online)
        }
    }
}

// MARK: - Image helpers (Lumi: photos ≤1280 px, quality 0.78; avatars 128 px data URL)

public enum ChatImageEncoder {
    public struct Prepared {
        public let bytes: Data
        public let mime: String
        public let width: Int
        public let height: Int
        public let thumbDataURL: String?
    }

    static func bitmap(_ image: NSImage, maxSide: CGFloat, square: Bool = false) -> NSBitmapImageRep? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var src = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        if square {
            let side = min(src.width, src.height)
            src = CGRect(x: (src.width - side) / 2, y: (src.height - side) / 2, width: side, height: side)
        }
        let scale = min(1, maxSide / max(src.width, src.height))
        let w = max(1, Int(src.width * scale)), h = max(1, Int(src.height * scale))
        guard let cropped = cg.cropping(to: src),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out)
    }

    public static func prepare(fileURL: URL) -> Prepared? {
        guard let image = NSImage(contentsOf: fileURL), let rep = bitmap(image, maxSide: 1280),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else { return nil }
        var thumb: String?
        if let small = bitmap(image, maxSide: 24), let t = small.representation(using: .jpeg, properties: [.compressionFactor: 0.5]) {
            let url = "data:image/jpeg;base64,\(t.base64EncodedString())"
            thumb = url.count < 4000 ? url : nil
        }
        return Prepared(bytes: jpeg, mime: "image/jpeg", width: rep.pixelsWide, height: rep.pixelsHigh, thumbDataURL: thumb)
    }

    /// Profile/group picture: square-cropped 128 px JPEG data URL (Lumi `WL`, quality 0.5).
    public static func avatarDataURL(fileURL: URL) -> String? {
        guard let image = NSImage(contentsOf: fileURL), let rep = bitmap(image, maxSide: 128, square: true),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.5]) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }
}
