import AppKit
import Foundation
import Observation

// MARK: - Phoenix Channels Wire Protocol

public struct PhoenixFrame: Equatable, Sendable {
    public let topic: String
    public let event: String
    public let payload: [String: SocialJSONValue]
    public let ref: String?
    public let joinRef: String?

    public init(
        topic: String,
        event: String,
        payload: [String: SocialJSONValue] = [:],
        ref: String? = nil,
        joinRef: String? = nil
    ) {
        self.topic = topic
        self.event = event
        self.payload = payload
        self.ref = ref
        self.joinRef = joinRef
    }

    public static func heartbeat(ref: String) -> PhoenixFrame {
        PhoenixFrame(topic: "phoenix", event: "heartbeat", payload: [:], ref: ref, joinRef: nil)
    }

    public static func phxJoin(
        topic: String,
        ref: String,
        joinRef: String,
        payload: [String: SocialJSONValue] = [:]
    ) -> PhoenixFrame {
        PhoenixFrame(topic: topic, event: "phx_join", payload: payload, ref: ref, joinRef: joinRef)
    }

    public static func phxLeave(topic: String, ref: String, joinRef: String? = nil) -> PhoenixFrame {
        PhoenixFrame(topic: topic, event: "phx_leave", payload: [:], ref: ref, joinRef: joinRef)
    }

    public static func accessToken(topic: String, ref: String, token: String, joinRef: String? = nil) -> PhoenixFrame {
        PhoenixFrame(
            topic: topic,
            event: "access_token",
            payload: ["access_token": .string(token)],
            ref: ref,
            joinRef: joinRef
        )
    }

    public static func presenceTrack(
        topic: String,
        ref: String,
        payload: [String: SocialJSONValue],
        joinRef: String? = nil
    ) -> PhoenixFrame {
        PhoenixFrame(
            topic: topic,
            event: "presence",
            payload: [
                "type": .string("presence"),
                "event": .string("track"),
                "payload": .object(payload)
            ],
            ref: ref,
            joinRef: joinRef
        )
    }

    /// realtime-js `channel.send({type:"broadcast", event, payload})`.
    public static func broadcast(
        topic: String,
        ref: String,
        event: String,
        payload: [String: SocialJSONValue],
        joinRef: String? = nil
    ) -> PhoenixFrame {
        PhoenixFrame(
            topic: topic,
            event: "broadcast",
            payload: ["type": .string("broadcast"), "event": .string(event), "payload": .object(payload)],
            ref: ref,
            joinRef: joinRef
        )
    }

    public static func presenceUntrack(topic: String, ref: String, joinRef: String? = nil) -> PhoenixFrame {
        PhoenixFrame(
            topic: topic,
            event: "presence",
            payload: ["type": .string("presence"), "event": .string("untrack")],
            ref: ref,
            joinRef: joinRef
        )
    }

    /// Join payload exactly as realtime-js builds it for Lumi's channels:
    /// `{config:{broadcast:{ack:false,self:false},presence:{key,enabled},postgres_changes:[…],private:false},access_token}`.
    public static func joinPayload(topic: String, userId: String, accessToken: String) -> [String: SocialJSONValue] {
        let sub = topic.hasPrefix("realtime:") ? String(topic.dropFirst("realtime:".count)) : topic
        let changes: [(event: String, table: String)]
        let presenceKey: String
        let presenceEnabled: Bool
        if sub.hasPrefix("social-") {
            changes = [("*", "friendships"), ("*", "activity"), ("UPDATE", "profiles"), ("INSERT", "messages"), ("UPDATE", "messages")]
            presenceKey = ""
            presenceEnabled = false
        } else if sub.hasPrefix("groups-") {
            changes = [("*", "groups"), ("*", "group_members"), ("INSERT", "group_messages"), ("*", "group_reads")]
            presenceKey = ""
            presenceEnabled = false
        } else if sub.hasPrefix("call-") || sub.hasPrefix("ring-") {
            // 1:1 call & ring signalling: broadcast only (`{config:{broadcast:{self:false}}}`).
            changes = []
            presenceKey = ""
            presenceEnabled = false
        } else {
            // `study-<gid>` and `voice-<gid>`: presence keyed by the user id.
            changes = []
            presenceKey = userId
            presenceEnabled = true
        }
        let postgresChanges: [SocialJSONValue] = changes.map {
            .object(["event": .string($0.event), "schema": .string("public"), "table": .string($0.table)])
        }
        return [
            "config": .object([
                "broadcast": .object(["ack": .bool(false), "self": .bool(false)]),
                "presence": .object(["key": .string(presenceKey), "enabled": .bool(presenceEnabled)]),
                "postgres_changes": .array(postgresChanges),
                "private": .bool(false)
            ]),
            "access_token": .string(accessToken)
        ]
    }

    /// Encodes as Phoenix Realtime v2 5-element array `[join_ref, ref, topic, event, payload]`.
    public func encode() throws -> String {
        let array: [SocialJSONValue] = [
            joinRef.map { .string($0) } ?? .null,
            ref.map { .string($0) } ?? .null,
            .string(topic),
            .string(event),
            .object(payload)
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(array)
        guard let str = String(data: data, encoding: .utf8) else {
            throw SocialError.decodingError("Unable to encode Phoenix frame to UTF-8.")
        }
        return str
    }

    /// Defensively decodes both Phoenix v1 JSON objects and v2 5-element arrays `[join_ref, ref, topic, event, payload]`.
    public static func decode(from text: String) throws -> PhoenixFrame {
        let data = Data(text.utf8)
        let decoded = try JSONDecoder().decode(SocialJSONValue.self, from: data)

        if case .object(let dict) = decoded {
            guard let topic = dict["topic"]?.stringValue,
                  let event = dict["event"]?.stringValue else {
                throw SocialError.decodingError("Phoenix frame missing topic or event.")
            }
            let payload = dict["payload"]?.objectValue ?? [:]
            let ref = dict["ref"]?.stringValue
            let joinRef = dict["join_ref"]?.stringValue
            return PhoenixFrame(topic: topic, event: event, payload: payload, ref: ref, joinRef: joinRef)
        }

        if case .array(let arr) = decoded, arr.count >= 5 {
            let joinRef = arr[0].stringValue
            let ref = arr[1].stringValue
            guard let topic = arr[2].stringValue,
                  let event = arr[3].stringValue else {
                throw SocialError.decodingError("Phoenix v2 array frame missing topic or event.")
            }
            let payload = arr[4].objectValue ?? [:]
            return PhoenixFrame(topic: topic, event: event, payload: payload, ref: ref, joinRef: joinRef)
        }

        throw SocialError.decodingError("Unrecognized Phoenix frame JSON format.")
    }
}

// MARK: - WebSocket Abstraction

public protocol RealtimeWebSocketTask: AnyObject, Sendable {
    func resume()
    func sendText(_ text: String) async throws
    func receiveText() async throws -> String
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
}

public final class URLSessionRealtimeSocket: RealtimeWebSocketTask, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(url: URL, session: URLSession = .shared) {
        self.task = session.webSocketTask(with: url)
    }

    public func resume() {
        task.resume()
    }

    public func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receiveText() async throws -> String {
        let message = try await task.receive()
        switch message {
        case .string(let text):
            return text
        case .data(let data):
            return String(data: data, encoding: .utf8) ?? ""
        @unknown default:
            return ""
        }
    }

    public func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task.cancel(with: closeCode, reason: reason)
    }
}

// MARK: - Realtime Connection State

public enum RealtimeConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    /// "Live": only after the server answered `phx_reply {status:"ok"}` to the `social-<uid>` join.
    case connected
    case reconnecting
    case pausedForSleep
    case error(String)
}

// MARK: - Battery-Saving Supabase Realtime Phoenix Channels Client

/// Native `URLSessionWebSocketTask` client for Supabase Realtime Phoenix Channels (`lumi-social-spec.md` §4).
/// - 30s Phoenix heartbeat, 60s `last_seen` presence heartbeat, 180s offline threshold.
/// - Connects ONLY when signed in and awake.
/// - Immediately disconnects & invalidates timers on `willSleepNotification`, `screensDidSleepNotification`, and screen lock.
/// - Reconnects with exponential backoff on wake/unlock.
@MainActor
@Observable
public final class SeeLumiRealtimeClient {
    public nonisolated static let heartbeatInterval: TimeInterval = 30
    public nonisolated static let lastSeenInterval: TimeInterval = 60
    public nonisolated static let offlineThreshold: TimeInterval = 180
    public nonisolated static let backoffScheduleSeconds: [TimeInterval] = [
        0.01, 1.0, 2.0, 5.0, 10.0, 30.0, 60.0, 120.0
    ]
    /// A join with no `phx_reply` within this window counts as a dropped connection.
    public nonisolated static let joinTimeout: TimeInterval = 15

    public private(set) var connectionState: RealtimeConnectionState = .disconnected
    public private(set) var joinedTopics: Set<String> = []
    public private(set) var friendPresences: [String: FriendPresence] = [:]
    public private(set) var isMachineAsleep: Bool = false
    public private(set) var isDisplayAsleep: Bool = false
    public private(set) var isScreenLocked: Bool = false
    public var isSystemAsleep: Bool { isMachineAsleep || isDisplayAsleep || isScreenLocked }
    public private(set) var reconnectAttempt: Int = 0

    public var hasActiveHeartbeatTimer: Bool { heartbeatTimer != nil }
    public var hasActiveLastSeenTimer: Bool { lastSeenTimer != nil }
    public var hasUnackedHeartbeat: Bool { pendingHeartbeatRef != nil }

    public var onLastSeenTick: (@Sendable (_ userId: String, _ accessToken: String) async -> Void)?
    public var onTokenRefreshNeeded: (() async -> SocialSession?)?
    public var onRealtimeEvent: ((PhoenixFrame) -> Void)?
    public var onPresenceUpdated: (([String: FriendPresence]) -> Void)?
    /// Second listener for every inbound frame (People: new messages, group changes).
    public var auxiliaryEventHandler: ((PhoenixFrame) -> Void)?
    /// `broadcast` on a generic channel: (sub-topic e.g. "call-<uid>", "ring-<gid>", event, payload).
    public var onBroadcast: ((String, String, [String: SocialJSONValue]) -> Void)?
    /// `broadcast` on `study-<gid>` (nudges): (gid, event, payload).
    public var onStudyBroadcast: ((String, String, [String: SocialJSONValue]) -> Void)?
    /// Full presence state of a generic channel (e.g. "voice-<gid>"): key → first meta.
    public var onChannelPresence: ((String, [String: [String: SocialJSONValue]]) -> Void)?

    /// Generic channels ("call-…", "ring-…", "voice-…") rejoined after reconnects until `leaveChannel`.
    public private(set) var extraChannels: Set<String> = []
    private var channelPresence: [String: [String: [String: SocialJSONValue]]] = [:]
    private var channelTracks: [String: [String: SocialJSONValue]] = [:]
    private var joinWaiters: [String: [CheckedContinuation<Bool, Never>]] = [:]

    private let config: SeeLumiAPIConfig
    private let socketFactory: @Sendable (URL) -> any RealtimeWebSocketTask
    private let observeSystemNotifications: Bool

    private var activeSession: SocialSession?
    private var studyGroupIds: Set<String> = []
    private var socketTask: (any RealtimeWebSocketTask)?
    private var receiveLoopTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var heartbeatTimer: Timer?
    private var lastSeenTimer: Timer?
    private var refCounter: Int = 0
    private var pendingJoins: [String: String] = [:]
    private var topicJoinRefs: [String: String] = [:]
    private var confirmedTopics: Set<String> = []
    private var joinTimeoutTask: Task<Void, Never>?
    private var studyPresence: [String: SocialJSONValue]?
    private var pendingHeartbeatRef: String?
    private var needsTokenRefreshBeforeReconnect: Bool = false
    private var authRejectedOnLastJoin: Bool = false

    /// Topics whose join the server acknowledged with `status: "ok"`.
    public var liveTopics: Set<String> { confirmedTopics }
    public var currentStudyPresence: [String: SocialJSONValue]? { studyPresence }

    public func pendingJoinRef(for topic: String) -> String? { pendingJoins[topic] }

    private final class ObserverBag: @unchecked Sendable {
        private let lock = NSLock()
        private var workspace: [NSObjectProtocol] = []
        private var distributed: [NSObjectProtocol] = []

        func addWorkspace(_ token: NSObjectProtocol) {
            lock.lock()
            workspace.append(token)
            lock.unlock()
        }

        func addDistributed(_ token: NSObjectProtocol) {
            lock.lock()
            distributed.append(token)
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            let ws = workspace
            let dist = distributed
            workspace.removeAll()
            distributed.removeAll()
            lock.unlock()

            for token in ws {
                NSWorkspace.shared.notificationCenter.removeObserver(token)
            }
            for token in dist {
                DistributedNotificationCenter.default().removeObserver(token)
            }
        }
    }

    private let observerBag = ObserverBag()

    public init(
        config: SeeLumiAPIConfig = SeeLumiAPIConfig(),
        socketFactory: (@Sendable (URL) -> any RealtimeWebSocketTask)? = nil,
        observeSystemNotifications: Bool = true
    ) {
        self.config = config
        self.socketFactory = socketFactory ?? { url in URLSessionRealtimeSocket(url: url) }
        self.observeSystemNotifications = observeSystemNotifications

        if observeSystemNotifications {
            installSleepAndLockObservers()
        }
    }

    deinit {
        observerBag.removeAll()
    }

    public func stopObservers() {
        observerBag.removeAll()
    }

    // MARK: - Lifecycle

    public func connect(session: SocialSession, studyGroupIds: [String] = []) {
        guard !session.accessToken.isEmpty, !session.userId.isEmpty else {
            disconnect()
            return
        }
        let newGroups = Set(studyGroupIds.filter { !$0.isEmpty })
        // Avoid tearing down an already live/connecting socket for the same user & token.
        if let current = activeSession,
           current.userId == session.userId,
           current.accessToken == session.accessToken,
           socketTask != nil,
           !isSystemAsleep {
            for gid in newGroups where !self.studyGroupIds.contains(gid) {
                joinStudyGroup(gid)
            }
            return
        }
        self.activeSession = session
        self.studyGroupIds = newGroups

        guard !isSystemAsleep else {
            connectionState = .pausedForSleep
            return
        }

        openSocket(for: session)
    }

    public func updateAccessToken(_ newSession: SocialSession) {
        self.activeSession = newSession
        self.needsTokenRefreshBeforeReconnect = false
        self.authRejectedOnLastJoin = false
        guard let socket = socketTask else { return }
        for topic in confirmedTopics {
            let frame = PhoenixFrame.accessToken(
                topic: topic,
                ref: nextRef(),
                token: newSession.accessToken,
                joinRef: topicJoinRefs[topic]
            )
            if let encoded = try? frame.encode() {
                Task { try? await socket.sendText(encoded) }
            }
        }
    }

    public func joinStudyGroup(_ groupId: String) {
        let cleaned = groupId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let topic = "realtime:study-\(cleaned)"
        studyGroupIds.insert(cleaned)
        guard socketTask != nil, !joinedTopics.contains(topic), let session = activeSession else { return }
        sendJoin(topic: topic, session: session)
    }

    /// Publishes (or clears, with nil) this user's study presence on every joined `study-<gid>` channel.
    /// Remembered across reconnects and re-sent as soon as a study join is acknowledged.
    public func updateStudyPresence(_ payload: [String: SocialJSONValue]?) {
        guard payload != studyPresence else { return }
        studyPresence = payload
        for topic in confirmedTopics where topic.contains(":study-") {
            sendPresence(on: topic)
        }
    }

    public func disconnect() {
        activeSession = nil
        studyPresence = nil
        extraChannels.removeAll()
        channelTracks.removeAll()
        reconnectAttempt = 0
        needsTokenRefreshBeforeReconnect = false
        authRejectedOnLastJoin = false
        teardownSocketAndTimers()
        connectionState = .disconnected
    }

    // MARK: - Generic channels (calls & voice rooms)

    /// Joins `realtime:<sub>` now (or on the next connect) and keeps it across reconnects.
    public func joinChannel(_ sub: String) {
        guard !sub.isEmpty else { return }
        extraChannels.insert(sub)
        let topic = "realtime:\(sub)"
        guard socketTask != nil, !joinedTopics.contains(topic), let session = activeSession else { return }
        sendJoin(topic: topic, session: session)
    }

    public func leaveChannel(_ sub: String) {
        extraChannels.remove(sub)
        channelTracks.removeValue(forKey: sub)
        let topic = "realtime:\(sub)"
        channelPresence.removeValue(forKey: topic)
        resumeWaiters(topic, ok: false)
        guard joinedTopics.contains(topic) else { return }
        let joinRef = topicJoinRefs.removeValue(forKey: topic)
        joinedTopics.remove(topic)
        confirmedTopics.remove(topic)
        pendingJoins.removeValue(forKey: topic)
        guard let socket = socketTask, let encoded = try? PhoenixFrame.phxLeave(topic: topic, ref: nextRef(), joinRef: joinRef).encode() else { return }
        Task { try? await socket.sendText(encoded) }
    }

    public func isChannelLive(_ sub: String) -> Bool { confirmedTopics.contains("realtime:\(sub)") }

    /// Waits for the join ack (max `timeout`), like realtime-js waiting for `SUBSCRIBED` before `send`.
    public func waitUntilJoined(_ sub: String, timeout: TimeInterval = 8) async -> Bool {
        let topic = "realtime:\(sub)"
        if confirmedTopics.contains(topic) { return true }
        guard extraChannels.contains(sub) || joinedTopics.contains(topic) else { return false }
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.resumeWaiters(topic, ok: false)
        }
        defer { timeoutTask.cancel() }
        return await withCheckedContinuation { cont in
            joinWaiters[topic, default: []].append(cont)
        }
    }

    public func sendBroadcast(_ sub: String, event: String, payload: [String: SocialJSONValue]) async throws {
        let topic = "realtime:\(sub)"
        guard confirmedTopics.contains(topic), let socket = socketTask else {
            throw SocialError.offline("Signalling unavailable")
        }
        let encoded = try PhoenixFrame.broadcast(
            topic: topic,
            ref: nextRef(),
            event: event,
            payload: payload,
            joinRef: topicJoinRefs[topic]
        ).encode()
        try await socket.sendText(encoded)
    }

    /// Broadcast on a joined `study-<gid>` channel (Lumi nudge `{from,to}`).
    public func sendStudyBroadcast(groupId: String, event: String, payload: [String: SocialJSONValue]) async throws {
        let topic = "realtime:study-\(groupId)"
        guard confirmedTopics.contains(topic), let socket = socketTask else { throw SocialError.offline("Not connected") }
        let encoded = try PhoenixFrame.broadcast(
            topic: topic,
            ref: nextRef(),
            event: event,
            payload: payload,
            joinRef: topicJoinRefs[topic]
        ).encode()
        try await socket.sendText(encoded)
    }

    /// Tracks presence on a generic channel; re-sent after rejoin.
    public func trackChannelPresence(_ sub: String, payload: [String: SocialJSONValue]) {
        channelTracks[sub] = payload
        let topic = "realtime:\(sub)"
        guard confirmedTopics.contains(topic), let socket = socketTask,
              let encoded = try? PhoenixFrame.presenceTrack(
                topic: topic,
                ref: nextRef(),
                payload: payload,
                joinRef: topicJoinRefs[topic]
              ).encode() else { return }
        Task { try? await socket.sendText(encoded) }
    }

    private func resumeWaiters(_ topic: String, ok: Bool) {
        let waiters = joinWaiters.removeValue(forKey: topic) ?? []
        for w in waiters { w.resume(returning: ok) }
    }

    private func genericSub(_ topic: String) -> String? {
        let sub = topic.hasPrefix("realtime:") ? String(topic.dropFirst("realtime:".count)) : topic
        return extraChannels.contains(sub) ? sub : nil
    }

    private func applyChannelPresence(topic: String, sub: String, state: [String: SocialJSONValue]?, diff: [String: SocialJSONValue]?) {
        var current = channelPresence[topic] ?? [:]
        func firstMeta(_ v: SocialJSONValue) -> [String: SocialJSONValue]? {
            v.objectValue?["metas"]?.arrayValue?.first?.objectValue ?? v.objectValue
        }
        if let state {
            current = [:]
            for (k, v) in state { if let m = firstMeta(v) { current[k] = m } }
        }
        if let diff {
            for k in (diff["leaves"]?.objectValue ?? [:]).keys { current.removeValue(forKey: k) }
            for (k, v) in diff["joins"]?.objectValue ?? [:] { if let m = firstMeta(v) { current[k] = m } }
        }
        channelPresence[topic] = current
        onChannelPresence?(sub, current)
    }

    // MARK: - Sleep / Screen Lock Auto-Disconnect (Battery Guard)

    public func handleSystemWillSleep() {
        isMachineAsleep = true
        pauseForSystemState()
    }

    public func handleSystemDidWake() {
        isMachineAsleep = false
        resumeIfAwakeAndUnlocked()
    }

    public func handleDisplayDidSleep() {
        isDisplayAsleep = true
        pauseForSystemState()
    }

    public func handleDisplayDidWake() {
        isDisplayAsleep = false
        resumeIfAwakeAndUnlocked()
    }

    public func handleScreenLocked() {
        isScreenLocked = true
        pauseForSystemState()
    }

    public func handleScreenUnlocked() {
        isScreenLocked = false
        resumeIfAwakeAndUnlocked()
    }

    private func pauseForSystemState() {
        reconnectAttempt = 0
        teardownSocketAndTimers()
        connectionState = activeSession != nil ? .pausedForSleep : .disconnected
    }

    private func resumeIfAwakeAndUnlocked() {
        guard !isSystemAsleep else { return }
        guard let session = activeSession else {
            connectionState = .disconnected
            return
        }
        guard socketTask == nil else { return }
        connectionState = .reconnecting
        scheduleReconnect(for: session)
    }

    public static func backoffDelay(forAttempt attempt: Int) -> TimeInterval {
        let idx = min(max(attempt, 0), backoffScheduleSeconds.count - 1)
        return backoffScheduleSeconds[idx]
    }

    // MARK: - Inbound Frame Processing (Testable)

    public func handleInboundFrame(_ frame: PhoenixFrame) {
        if frame.event == "phx_reply" {
            handleReply(frame)
        } else if frame.event == "phx_error" || frame.event == "phx_close" {
            if frame.topic.contains(":social-") {
                handleSocketDrop()
            } else {
                confirmedTopics.remove(frame.topic)
                joinedTopics.remove(frame.topic)
            }
        } else if frame.event == "presence_state" {
            if let sub = genericSub(frame.topic) {
                applyChannelPresence(topic: frame.topic, sub: sub, state: frame.payload, diff: nil)
            } else {
                parsePresenceState(frame.payload, topic: frame.topic)
            }
        } else if frame.event == "presence_diff" {
            if let sub = genericSub(frame.topic) {
                applyChannelPresence(topic: frame.topic, sub: sub, state: nil, diff: frame.payload)
            } else {
                parsePresenceDiff(frame.payload, topic: frame.topic)
            }
        } else if frame.event == "broadcast", let gid = extractGroupId(from: frame.topic), !frame.topic.contains("voice-") {
            if let event = frame.payload["event"]?.stringValue {
                onStudyBroadcast?(gid, event, frame.payload["payload"]?.objectValue ?? [:])
            }
        } else if frame.event == "broadcast", let sub = genericSub(frame.topic) {
            let inner = frame.payload
            if let event = inner["event"]?.stringValue {
                onBroadcast?(sub, event, inner["payload"]?.objectValue ?? [:])
            }
        }
        onRealtimeEvent?(frame)
        auxiliaryEventHandler?(frame)
    }

    // MARK: - Private Socket & Timer Management

    private func openSocket(for session: SocialSession) {
        teardownSocketAndTimers()
        connectionState = reconnectAttempt > 0 ? .reconnecting : .connecting

        let wsURL = config.realtimeWebSocketURL(vsn: "2.0.0")
        let socket = socketFactory(wsURL)
        self.socketTask = socket
        socket.resume()

        sendJoin(topic: socialTopic(for: session), session: session)
        sendJoin(topic: "realtime:groups-\(session.userId)", session: session)
        for gid in studyGroupIds {
            sendJoin(topic: "realtime:study-\(gid)", session: session)
        }
        for sub in extraChannels {
            sendJoin(topic: "realtime:\(sub)", session: session)
        }

        startHeartbeatTimer()
        startLastSeenTimer()

        // No ack from the server in time = treat as a drop (backoff applies); never report "Live" optimistically.
        joinTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.joinTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self, self.connectionState != .connected, self.socketTask === socket else { return }
            self.handleSocketDrop()
        }

        receiveLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let text = try await socket.receiveText()
                    if Task.isCancelled { break }
                    if let frame = try? PhoenixFrame.decode(from: text) {
                        self?.handleInboundFrame(frame)
                    }
                } catch {
                    if !Task.isCancelled {
                        self?.handleSocketDrop()
                    }
                    break
                }
            }
        }
    }

    private func handleSocketDrop() {
        guard !isSystemAsleep, let session = activeSession else {
            teardownSocketAndTimers()
            connectionState = isSystemAsleep ? .pausedForSleep : .disconnected
            return
        }
        teardownSocketAndTimers()
        connectionState = .reconnecting
        scheduleReconnect(for: session)
    }

    private func socialTopic(for session: SocialSession) -> String {
        "realtime:social-\(session.userId)"
    }

    private func handleReply(_ frame: PhoenixFrame) {
        if frame.topic == "phoenix" {
            if frame.ref == nil || frame.ref == pendingHeartbeatRef {
                pendingHeartbeatRef = nil
            }
            return
        }
        guard let expectedRef = pendingJoins[frame.topic] else { return }
        if let ref = frame.ref, ref != expectedRef { return }
        pendingJoins.removeValue(forKey: frame.topic)

        let status = frame.payload["status"]?.stringValue ?? ""
        let isSocial = activeSession.map { frame.topic == socialTopic(for: $0) } ?? false
        if status == "ok" {
            confirmedTopics.insert(frame.topic)
            if isSocial {
                connectionState = .connected
                reconnectAttempt = 0
                needsTokenRefreshBeforeReconnect = false
                authRejectedOnLastJoin = false
                joinTimeoutTask?.cancel()
                joinTimeoutTask = nil
            }
            if frame.topic.contains(":study-"), studyPresence != nil {
                sendPresence(on: frame.topic)
            }
            if let sub = genericSub(frame.topic), let track = channelTracks[sub] {
                trackChannelPresence(sub, payload: track)
            }
            resumeWaiters(frame.topic, ok: true)
        } else {
            joinedTopics.remove(frame.topic)
            topicJoinRefs.removeValue(forKey: frame.topic)
            resumeWaiters(frame.topic, ok: false)
            guard isSocial, let session = activeSession else { return }
            let reason = frame.payload["response"]?.objectValue?["reason"]?.stringValue ?? "Realtime join rejected."
            let lowerReason = reason.lowercased()
            let isAuthRejection = lowerReason.contains("jwt")
                || lowerReason.contains("token")
                || lowerReason.contains("unauthorized")
                || lowerReason.contains("expired")
                || lowerReason.contains("401")
            if isAuthRejection {
                needsTokenRefreshBeforeReconnect = true
                authRejectedOnLastJoin = true
            }
            teardownSocketAndTimers()
            connectionState = .error(SeeLumiAuthClient.sanitizeErrorMessage(reason))
            scheduleReconnect(for: session)
        }
    }

    private func sendPresence(on topic: String) {
        guard let socket = socketTask else { return }
        let joinRef = topicJoinRefs[topic]
        let frame = studyPresence.map { PhoenixFrame.presenceTrack(topic: topic, ref: nextRef(), payload: $0, joinRef: joinRef) }
            ?? PhoenixFrame.presenceUntrack(topic: topic, ref: nextRef(), joinRef: joinRef)
        if let encoded = try? frame.encode() {
            Task { try? await socket.sendText(encoded) }
        }
    }

    private func scheduleReconnect(for session: SocialSession) {
        reconnectTask?.cancel()
        let delay = Self.backoffDelay(forAttempt: reconnectAttempt)
        reconnectAttempt += 1

        reconnectTask = Task { [weak self] in
            let nanos = UInt64(max(0.01, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self, !self.isSystemAsleep, var current = self.activeSession else {
                return
            }
            guard current.userId == session.userId else { return }
            if self.needsTokenRefreshBeforeReconnect || current.isExpired(leeway: 60) {
                if let refresher = self.onTokenRefreshNeeded {
                    if let refreshed = await refresher() {
                        guard !Task.isCancelled, !self.isSystemAsleep, self.activeSession?.userId == session.userId else {
                            return
                        }
                        self.activeSession = refreshed
                        self.needsTokenRefreshBeforeReconnect = false
                        self.authRejectedOnLastJoin = false
                        current = refreshed
                    } else if self.authRejectedOnLastJoin {
                        // Refresh failed after an auth/JWT rejection; stop looping reconnects.
                        self.needsTokenRefreshBeforeReconnect = false
                        return
                    }
                }
            }
            self.openSocket(for: current)
        }
    }

    private func sendJoin(topic: String, session: SocialSession) {
        guard let socket = socketTask else { return }
        let ref = nextRef()
        let frame = PhoenixFrame.phxJoin(
            topic: topic,
            ref: ref,
            joinRef: ref,
            payload: PhoenixFrame.joinPayload(topic: topic, userId: session.userId, accessToken: session.accessToken)
        )
        joinedTopics.insert(topic)
        pendingJoins[topic] = ref
        topicJoinRefs[topic] = ref
        if let encoded = try? frame.encode() {
            Task { try? await socket.sendText(encoded) }
        }
    }

    private func startHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sendHeartbeat()
            }
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func startLastSeenTimer() {
        lastSeenTimer?.invalidate()
        let timer = Timer(timeInterval: Self.lastSeenInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let session = self.activeSession, !self.isSystemAsleep else { return }
                await self.onLastSeenTick?(session.userId, session.accessToken)
            }
        }
        timer.tolerance = 5.0
        RunLoop.main.add(timer, forMode: .common)
        lastSeenTimer = timer
    }

    public func triggerHeartbeatForTesting() {
        sendHeartbeat()
    }

    private func sendHeartbeat() {
        guard !isSystemAsleep, let socket = socketTask else { return }
        // Zombie socket detection: previous heartbeat was never acknowledged within the interval.
        if pendingHeartbeatRef != nil {
            handleSocketDrop()
            return
        }
        let ref = nextRef()
        pendingHeartbeatRef = ref
        let frame = PhoenixFrame.heartbeat(ref: ref)
        if let encoded = try? frame.encode() {
            Task { try? await socket.sendText(encoded) }
        }
    }

    private func teardownSocketAndTimers() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        lastSeenTimer?.invalidate()
        lastSeenTimer = nil

        reconnectTask?.cancel()
        reconnectTask = nil

        receiveLoopTask?.cancel()
        receiveLoopTask = nil

        joinTimeoutTask?.cancel()
        joinTimeoutTask = nil
        pendingHeartbeatRef = nil
        pendingJoins.removeAll()
        topicJoinRefs.removeAll()
        confirmedTopics.removeAll()
        channelPresence.removeAll()
        for topic in Array(joinWaiters.keys) { resumeWaiters(topic, ok: false) }

        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil

        joinedTopics.removeAll()
    }

    private func nextRef() -> String {
        refCounter += 1
        return String(refCounter)
    }

    private func parsePresenceState(_ payload: [String: SocialJSONValue], topic: String) {
        let groupId = extractGroupId(from: topic)
        var updated = friendPresences
        for (key, value) in payload {
            if let presence = extractPresence(userId: key, entry: value, groupId: groupId) {
                updated[presence.id] = presence
            }
        }
        friendPresences = updated
        onPresenceUpdated?(updated)
    }

    private func parsePresenceDiff(_ payload: [String: SocialJSONValue], topic: String) {
        let groupId = extractGroupId(from: topic)
        var updated = friendPresences

        if let leaves = payload["leaves"]?.objectValue {
            for key in leaves.keys {
                updated.removeValue(forKey: key)
            }
        }
        if let joins = payload["joins"]?.objectValue {
            for (key, value) in joins {
                if let presence = extractPresence(userId: key, entry: value, groupId: groupId) {
                    updated[presence.id] = presence
                }
            }
        }

        friendPresences = updated
        onPresenceUpdated?(updated)
    }

    private func extractGroupId(from topic: String) -> String? {
        if let range = topic.range(of: "study-") {
            return String(topic[range.upperBound...])
        }
        return nil
    }

    private func extractPresence(userId: String, entry: SocialJSONValue, groupId: String?) -> FriendPresence? {
        let meta: [String: SocialJSONValue]
        if let metas = entry.objectValue?["metas"]?.arrayValue,
           let first = metas.first?.objectValue {
            meta = first
        } else if let direct = entry.objectValue {
            meta = direct
        } else {
            return nil
        }

        let resolvedId = meta["id"]?.stringValue ?? userId
        let state = meta["state"]?.stringValue ?? "studying"
        let label = meta["label"]?.stringValue
        let todayMin = meta["todayMin"]?.intValue ?? meta["today_min"]?.intValue ?? 0

        var startedAt: Date? = nil
        if let sinceDouble = meta["since"]?.doubleValue {
            startedAt = sinceDouble > 10_000_000_000
                ? Date(timeIntervalSince1970: sinceDouble / 1000.0)
                : Date(timeIntervalSince1970: sinceDouble)
        } else if let sinceStr = meta["since"]?.stringValue ?? meta["started_at"]?.stringValue {
            startedAt = SocialDateCodec.parseISO8601(sinceStr)
        }

        return FriendPresence(
            id: resolvedId,
            state: state,
            label: label,
            startedAt: startedAt,
            todayMinutes: todayMin,
            groupId: groupId
        )
    }

    private func installSleepAndLockObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        observerBag.addWorkspace(wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWillSleep()
            }
        })
        observerBag.addWorkspace(wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        })
        observerBag.addWorkspace(wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDisplayDidSleep()
            }
        })
        observerBag.addWorkspace(wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDisplayDidWake()
            }
        })

        let distCenter = DistributedNotificationCenter.default()
        observerBag.addDistributed(distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenLocked()
            }
        })

        observerBag.addDistributed(distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenUnlocked()
            }
        })
    }
}
