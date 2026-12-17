import Foundation
import Observation

// MARK: - Seams

/// Realtime signalling the call layer needs (implemented by `SeeLumiRealtimeClient`).
@MainActor
public protocol CallSignalTransport: AnyObject {
    func joinChannel(_ sub: String)
    func leaveChannel(_ sub: String)
    func waitUntilJoined(_ sub: String, timeout: TimeInterval) async -> Bool
    func sendBroadcast(_ sub: String, event: String, payload: [String: SocialJSONValue]) async throws
    func trackChannelPresence(_ sub: String, payload: [String: SocialJSONValue])
}

extension SeeLumiRealtimeClient: CallSignalTransport {}

public enum VoiceEngineEvent: Equatable, Sendable {
    case ice(peer: String, candidate: SocialJSONValue)
    /// RTCPeerConnection.connectionState: new/connecting/connected/disconnected/failed/closed.
    case connectionState(peer: String, state: String)
    /// 0…1 audio levels keyed by peer id, "me" for the local mic.
    case levels([String: Double])
}

/// WebRTC audio (Lumi: RTCPeerConnection + getUserMedia). Created per call, torn down at hangup.
@MainActor
public protocol VoiceMediaEngine: AnyObject {
    var onEvent: ((VoiceEngineEvent) -> Void)? { get set }
    var isActive: Bool { get }
    func startMicrophone(microphoneId: String?, speakerId: String?) async throws
    func createOffer(peer: String) async throws -> SocialJSONValue
    func acceptOffer(peer: String, sdp: SocialJSONValue) async throws -> SocialJSONValue
    func setAnswer(peer: String, sdp: SocialJSONValue) async throws
    func addIceCandidate(peer: String, candidate: SocialJSONValue) async
    func closePeer(_ peer: String)
    func setMuted(_ muted: Bool, deafened: Bool)
    func teardown()
}

public protocol MicrophoneAuthorizer: Sendable {
    func requestAccess() async -> Bool
}

public enum VoiceCallError {
    public static let micDenied = "Microphone access was denied. Allow it in system privacy settings."
    public static let noMic = "No microphone found"
    public static let micBusy = "Microphone is unavailable or in use"
    public static let couldntConnect = "Couldn't connect"
    public static let full = "Voice chat is full (max 6)"
    public static let unavailable = "Voice calling is unavailable on this Mac"
}

// MARK: - State

public enum DirectCallPhase: String, Equatable, Sendable {
    case idle, calling, incoming, connecting, active
}

public struct DirectCallState: Equatable, Sendable {
    public var phase: DirectCallPhase = .idle
    public var peer: String?
    public var muted = false
    public var deafened = false
    public var since: Date?
    public var error: String?
    public init() {}
}

public struct VoiceRoomState: Equatable, Sendable {
    public var groupId: String?
    public var joining = false
    public var members: [String] = []
    public var muted = false
    public var deafened = false
    public var since: Date?
    public var error: String?
    public init() {}
}

// MARK: - Manager

/// 1:1 calls over `call-<uid>` and group voice over `voice-<gid>`, message-for-message like Lumi (`mo`, `yo`).
/// Microphone, peer connections and signalling channels exist only between join/start and leave/hangup.
@MainActor
@Observable
public final class CallManager {
    public nonisolated static let ringTimeout: TimeInterval = 30
    public nonisolated static let connectTimeout: TimeInterval = 20
    public nonisolated static let errorLinger: TimeInterval = 4
    public nonisolated static let maxRoom = 6
    public nonisolated static let speakingThreshold = 0.06

    public private(set) var call = DirectCallState()
    public private(set) var room = VoiceRoomState()
    public private(set) var levels: [String: Double] = [:]
    public private(set) var myId: String?

    /// True while an incoming 1:1 call is ringing (ready for Gelombang 2 NotchViewModel auto-expand/banner).
    public var hasIncomingCall: Bool { call.phase == .incoming }
    public var incomingCallPeerId: String? { call.phase == .incoming ? call.peer : nil }

    /// Called with the caller id when a call starts ringing, nil when ringing stops.
    public var onRinging: ((String?) -> Void)?
    /// Fires when incoming call state changes (caller id when ringing, nil when accepted/declined/ended).
    public var onIncomingCallChanged: ((_ callerId: String?) -> Void)?
    /// Joined / left sounds (Lumi `Ja` / `Ya`).
    public var onJoinSound: (() -> Void)?
    public var onLeaveSound: (() -> Void)?

    public var isFriend: (String) -> Bool = { _ in false }
    public var isDoNotDisturb: () -> Bool = { false }
    public var groupMembers: (String) -> [String] = { _ in [] }
    public var deviceIds: () -> (mic: String?, speaker: String?) = { (nil, nil) }

    private let transport: CallSignalTransport
    private let makeEngine: @MainActor () -> VoiceMediaEngine?
    private let microphone: MicrophoneAuthorizer
    private let ringTimeout: TimeInterval
    private let connectTimeout: TimeInterval
    private let errorLinger: TimeInterval

    private var callEngine: VoiceMediaEngine?
    private var roomEngine: VoiceMediaEngine?
    private var callChannelPeer: String?
    private var ringTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var roomJoinTask: Task<Void, Never>?
    private var leaveChannelTask: Task<Void, Never>?
    private var errorTask: Task<Void, Never>?
    private var roomErrorTask: Task<Void, Never>?
    private var generation = 0
    private var roomGeneration = 0
    private var roomTracked = false
    private var roomPeers: Set<String> = []
    private var roomAllowed: Set<String> = []
    private var roomQueued: [(String, [String: SocialJSONValue])] = []

    public init(
        transport: CallSignalTransport,
        microphone: MicrophoneAuthorizer,
        ringTimeout: TimeInterval = CallManager.ringTimeout,
        connectTimeout: TimeInterval = CallManager.connectTimeout,
        errorLinger: TimeInterval = CallManager.errorLinger,
        makeEngine: @escaping @MainActor () -> VoiceMediaEngine?
    ) {
        self.transport = transport
        self.microphone = microphone
        self.ringTimeout = ringTimeout
        self.connectTimeout = connectTimeout
        self.errorLinger = errorLinger
        self.makeEngine = makeEngine
    }

    public var hasLiveAudio: Bool { callEngine != nil || roomEngine != nil }
    public var hasPendingTimers: Bool { ringTask != nil || connectTask != nil || roomJoinTask != nil }
    public var isBusy: Bool { call.phase != .idle || room.groupId != nil }

    public func isSpeaking(_ id: String) -> Bool { (levels[id] ?? 0) > Self.speakingThreshold }

    // MARK: Lifecycle

    /// Listens on `call-<me>` while signed in (Lumi keeps this channel for incoming invites).
    public func activate(userId: String) {
        guard myId != userId else { return }
        deactivate()
        myId = userId
        transport.joinChannel("call-\(userId)")
    }

    /// Mac sleep: immediately tear down active 1:1 calls and group voice rooms so audio/capture never leaks.
    public func handleSystemWillSleep() {
        if call.phase != .idle {
            hangUp()
        }
        if room.groupId != nil || roomEngine != nil {
            leaveRoom()
        }
    }

    /// Logout / quit: ends everything and releases mic, peers, timers and channels.
    public func deactivate() {
        if call.phase != .idle { hangUp() }
        endCall(nil, notifyLinger: false)
        leaveRoom()
        leaveChannelTask?.cancel(); leaveChannelTask = nil
        roomErrorTask?.cancel(); roomErrorTask = nil
        errorTask?.cancel(); errorTask = nil
        room = VoiceRoomState()
        call = DirectCallState()
        if let me = myId { transport.leaveChannel("call-\(me)") }
        myId = nil
    }

    private var isInActiveRoom: Bool { room.groupId != nil && room.error == nil }

    // MARK: 1:1 outgoing

    public func startCall(to peer: String) async {
        guard myId != nil, call.phase == .idle, !isInActiveRoom else { return }
        errorTask?.cancel()
        generation += 1
        let gen = generation
        var s = DirectCallState(); s.phase = .calling; s.peer = peer
        call = s
        guard await prepareCallAudio(gen) else { return }
        scheduleRing { [weak self] in self?.hangUp(error: "No answer") }
        do {
            try await signal(peer, "invite", [:])
        } catch {
            if gen == generation { hangUp(error: "Couldn't reach them") }
        }
    }

    public func acceptCall() async {
        guard call.phase == .incoming, let peer = call.peer else { return }
        cancelRing()
        generation += 1
        let gen = generation
        call.phase = .connecting
        scheduleConnectTimeout(gen: gen)
        guard await prepareCallAudio(gen) else {
            try? await sendEphemeralSignal(to: peer, event: "decline", extra: [:])
            return
        }
        do { try await signal(peer, "accept", [:]) } catch { if gen == generation { hangUp(error: VoiceCallError.couldntConnect) } }
    }

    public func declineCall() {
        guard call.phase == .incoming, let peer = call.peer else { return }
        Task { try? await sendEphemeralSignal(to: peer, event: "decline", extra: [:]) }
        endCall(nil)
    }

    public func hangUp(error: String? = nil) {
        if let peer = call.peer, call.phase != .idle {
            Task { try? await sendEphemeralSignal(to: peer, event: "hangup", extra: [:]) }
        }
        endCall(error)
    }

    public func toggleMute() {
        let muted = !call.muted
        call.muted = muted
        call.deafened = muted ? call.deafened : false
        callEngine?.setMuted(call.muted, deafened: call.deafened)
    }

    public func toggleDeafen() {
        let d = !call.deafened
        call.deafened = d
        call.muted = d
        callEngine?.setMuted(call.muted, deafened: call.deafened)
    }

    // MARK: Inbound signalling

    public func handleBroadcast(sub: String, event: String, payload: [String: SocialJSONValue]) {
        guard let me = myId else { return }
        if sub == "call-\(me)" {
            handleCallSignal(event: event, payload: payload)
        } else if let gid = room.groupId, sub == "voice-\(gid)" {
            guard payload["to"]?.stringValue == me, let from = payload["from"]?.stringValue,
                  groupMembers(gid).contains(from), ["offer", "answer", "ice"].contains(event) else { return }
            if roomAllowed.contains(from) { handleRoomSignal(event, payload) } else { roomQueued.append((event, payload)) }
        }
    }

    private func handleCallSignal(event: String, payload: [String: SocialJSONValue]) {
        guard let from = payload["from"]?.stringValue, isFriend(from) else { return }
        if event == "invite" {
            if call.phase != .idle || isInActiveRoom || isDoNotDisturb() {
                Task { try? await sendEphemeralSignal(to: from, event: "busy", extra: [:]) }
                return
            }
            errorTask?.cancel()
            var s = DirectCallState(); s.phase = .incoming; s.peer = from
            call = s
            onRinging?(from)
            onIncomingCallChanged?(from)
            scheduleRing { [weak self] in self?.endCall("Missed call") }
            return
        }
        guard from == call.peer else { return }
        let gen = generation
        switch event {
        case "accept":
            guard call.phase == .calling else { return }
            cancelRing()
            call.phase = .connecting
            scheduleConnectTimeout(gen: gen)
            Task { @MainActor [weak self] in
                guard let self, let engine = self.callEngine else { return }
                do {
                    let offer = try await engine.createOffer(peer: from)
                    guard gen == self.generation else { return }
                    try await self.signal(from, "offer", ["sdp": offer])
                } catch { if gen == self.generation { self.hangUp(error: VoiceCallError.couldntConnect) } }
            }
        case "offer":
            guard let sdp = payload["sdp"] else { return }
            Task { @MainActor [weak self] in
                guard let self, let engine = self.callEngine else { return }
                do {
                    let answer = try await engine.acceptOffer(peer: from, sdp: sdp)
                    guard gen == self.generation else { return }
                    try await self.signal(from, "answer", ["sdp": answer])
                } catch { if gen == self.generation { self.hangUp(error: VoiceCallError.couldntConnect) } }
            }
        case "answer":
            guard let sdp = payload["sdp"] else { return }
            Task { @MainActor [weak self] in
                guard let self, let engine = self.callEngine else { return }
                do { try await engine.setAnswer(peer: from, sdp: sdp) } catch { if gen == self.generation { self.hangUp(error: VoiceCallError.couldntConnect) } }
            }
        case "ice":
            guard let c = payload["candidate"], let engine = callEngine else { return }
            Task { await engine.addIceCandidate(peer: from, candidate: c) }
        case "decline":
            endCall("Call declined")
        case "busy":
            endCall("Busy on another call")
        case "hangup":
            endCall(call.phase == .incoming ? "Missed call" : nil)
        default:
            break
        }
    }

    // MARK: Group voice (`voice-<gid>`)

    public func joinRoom(_ gid: String) async {
        guard let me = myId, !isInActiveRoom, !room.joining, call.phase == .idle else { return }
        roomErrorTask?.cancel()
        roomGeneration += 1
        let gen = roomGeneration
        var s = VoiceRoomState(); s.groupId = gid; s.joining = true
        room = s
        guard await microphone.requestAccess() else { failRoom(VoiceCallError.micDenied); return }
        guard gen == roomGeneration else { return }
        guard let engine = makeEngine() else { failRoom(VoiceCallError.unavailable); return }
        roomEngine = engine
        engine.onEvent = { [weak self] ev in self?.handleRoomEngineEvent(ev, gen: gen) }
        do {
            let d = deviceIds()
            try await engine.startMicrophone(microphoneId: d.mic, speakerId: d.speaker)
        } catch {
            if gen == roomGeneration { failRoom(Self.micMessage(error)) }
            return
        }
        guard gen == roomGeneration else { engine.teardown(); return }
        engine.setMuted(room.muted, deafened: room.deafened)
        roomTracked = false
        roomPeers = []
        roomAllowed = []
        roomQueued = []
        scheduleRoomJoinTimeout(gen: gen)
        transport.joinChannel("voice-\(gid)")
        _ = me
    }

    public func leaveRoom() {
        roomGeneration += 1
        roomJoinTask?.cancel()
        roomJoinTask = nil
        guard let gid = room.groupId else { return }
        if room.since != nil { onLeaveSound?() }
        teardownRoomAudio()
        transport.leaveChannel("voice-\(gid)")
        room = VoiceRoomState()
    }

    public func toggleRoomMute() {
        let muted = !room.muted
        room.muted = muted
        room.deafened = muted ? room.deafened : false
        roomEngine?.setMuted(room.muted, deafened: room.deafened)
    }

    public func toggleRoomDeafen() {
        let d = !room.deafened
        room.deafened = d
        room.muted = d
        roomEngine?.setMuted(room.muted, deafened: room.deafened)
    }

    /// Presence sync on `voice-<gid>`: members ordered by `joinedAt`, then id; the lower id sends the offer.
    public func handleVoicePresence(sub: String, state: [String: [String: SocialJSONValue]]) {
        guard let me = myId, let gid = room.groupId, sub == "voice-\(gid)", roomEngine != nil else { return }
        let ordered = Self.orderVoiceMembers(state)
        if !roomTracked {
            if ordered.count >= Self.maxRoom { failRoom(VoiceCallError.full); return }
            roomTracked = true
            transport.trackChannelPresence(sub, payload: ["joinedAt": .int(Int(Date().timeIntervalSince1970 * 1000))])
            return
        }
        guard let idx = ordered.firstIndex(of: me) else { return }
        if idx >= Self.maxRoom { failRoom(VoiceCallError.full); return }
        let members = Array(ordered.prefix(Self.maxRoom))
        let allowedMembers = Set(groupMembers(gid))
        let others = members.filter { $0 != me && allowedMembers.contains($0) }
        roomAllowed = Set(others)
        for p in roomPeers where !roomAllowed.contains(p) {
            roomEngine?.closePeer(p)
            roomPeers.remove(p)
        }
        let queued = roomQueued
        roomQueued = queued.filter { !roomAllowed.contains($0.1["from"]?.stringValue ?? "") }
        for (ev, payload) in queued where roomAllowed.contains(payload["from"]?.stringValue ?? "") {
            handleRoomSignal(ev, payload)
        }
        let gen = roomGeneration
        for peer in others where !roomPeers.contains(peer) && me < peer {
            roomPeers.insert(peer)
            Task { @MainActor [weak self] in
                guard let self, let engine = self.roomEngine else { return }
                do {
                    let offer = try await engine.createOffer(peer: peer)
                    guard gen == self.roomGeneration else { return }
                    try await self.transport.sendBroadcast(sub, event: "offer", payload: ["from": .string(me), "to": .string(peer), "sdp": offer])
                } catch {
                    if gen == self.roomGeneration {
                        self.dropRoomPeer(peer)
                    }
                }
            }
        }
        let wasEmpty = room.since == nil
        if wasEmpty || members.count > room.members.count { onJoinSound?() } else if members.count < room.members.count { onLeaveSound?() }
        roomJoinTask?.cancel()
        roomJoinTask = nil
        room.joining = false
        room.members = members
        room.since = room.since ?? Date()
    }

    /// Lumi: sort by `joinedAt`, ties by id.
    public nonisolated static func orderVoiceMembers(_ state: [String: [String: SocialJSONValue]]) -> [String] {
        var entries: [(id: String, at: Double)] = []
        for (key, meta) in state {
            entries.append((key, meta["joinedAt"]?.doubleValue ?? 0))
        }
        entries.sort { lhs, rhs in
            if lhs.at != rhs.at { return lhs.at < rhs.at }
            return lhs.id < rhs.id
        }
        return entries.map { $0.id }
    }

    private func handleRoomSignal(_ event: String, _ payload: [String: SocialJSONValue]) {
        guard let me = myId, let gid = room.groupId, let from = payload["from"]?.stringValue, let engine = roomEngine else { return }
        let sub = "voice-\(gid)"
        let gen = roomGeneration
        switch event {
        case "offer":
            guard let sdp = payload["sdp"] else { return }
            roomPeers.insert(from)
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let answer = try await engine.acceptOffer(peer: from, sdp: sdp)
                    guard gen == self.roomGeneration else { return }
                    try await self.transport.sendBroadcast(sub, event: "answer", payload: ["from": .string(me), "to": .string(from), "sdp": answer])
                } catch {
                    if gen == self.roomGeneration {
                        self.dropRoomPeer(from)
                    }
                }
            }
        case "answer":
            guard let sdp = payload["sdp"] else { return }
            Task { @MainActor [weak self] in
                do { try await engine.setAnswer(peer: from, sdp: sdp) } catch {
                    if gen == self?.roomGeneration {
                        self?.dropRoomPeer(from)
                    }
                }
            }
        case "ice":
            guard let c = payload["candidate"] else { return }
            Task { await engine.addIceCandidate(peer: from, candidate: c) }
        default:
            break
        }
    }

    private func dropRoomPeer(_ peer: String) {
        roomEngine?.closePeer(peer)
        roomPeers.remove(peer)
    }

    private func handleRoomEngineEvent(_ ev: VoiceEngineEvent, gen: Int) {
        guard gen == roomGeneration, let me = myId, let gid = room.groupId else { return }
        switch ev {
        case .ice(let peer, let candidate):
            Task { try? await transport.sendBroadcast("voice-\(gid)", event: "ice", payload: ["from": .string(me), "to": .string(peer), "candidate": candidate]) }
        case .connectionState(let peer, let state):
            if state == "failed" {
                if peer == "*" {
                    // Whole media engine crashed (e.g. WebContent terminated).
                    failRoom(VoiceCallError.couldntConnect)
                } else {
                    // Do not leave the entire group room when a single peer connection fails.
                    dropRoomPeer(peer)
                }
            }
        case .levels(let l):
            levels = l
        }
    }

    private func failRoom(_ message: String) {
        roomGeneration += 1
        roomJoinTask?.cancel()
        roomJoinTask = nil
        let gid = room.groupId
        teardownRoomAudio()
        if let gid { transport.leaveChannel("voice-\(gid)") }
        var s = VoiceRoomState(); s.groupId = gid; s.error = message
        room = s
        roomErrorTask?.cancel()
        let linger = errorLinger
        roomErrorTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(linger * 1_000_000_000))
            guard !Task.isCancelled, let self, self.room.error == message else { return }
            self.room = VoiceRoomState()
        }
    }

    private func teardownRoomAudio() {
        roomEngine?.onEvent = nil
        roomEngine?.teardown()
        roomEngine = nil
        roomPeers = []
        roomAllowed = []
        roomQueued = []
        roomTracked = false
        if callEngine == nil { levels = [:] }
    }

    // MARK: Helpers

    private func prepareCallAudio(_ gen: Int) async -> Bool {
        guard await microphone.requestAccess() else {
            if gen == generation { endCall(VoiceCallError.micDenied) }
            return false
        }
        guard gen == generation else { return false }
        guard let engine = makeEngine() else { endCall(VoiceCallError.unavailable); return false }
        callEngine = engine
        engine.onEvent = { [weak self] ev in self?.handleCallEngineEvent(ev, gen: gen) }
        do {
            let d = deviceIds()
            try await engine.startMicrophone(microphoneId: d.mic, speakerId: d.speaker)
        } catch {
            if gen == generation { endCall(Self.micMessage(error)) }
            return false
        }
        guard gen == generation else { return false }
        engine.setMuted(call.muted, deafened: call.deafened)
        return true
    }

    private func handleCallEngineEvent(_ ev: VoiceEngineEvent, gen: Int) {
        guard gen == generation, let peer = call.peer else { return }
        switch ev {
        case .ice(_, let candidate):
            Task { try? await signal(peer, "ice", ["candidate": candidate]) }
        case .connectionState(_, let state):
            if state == "connected", call.phase != .active {
                connectTask?.cancel()
                connectTask = nil
                onJoinSound?()
                call.phase = .active
                call.since = Date()
            } else if state == "failed" {
                hangUp(error: VoiceCallError.couldntConnect)
            }
        case .levels(let l):
            levels = l
        }
    }

    /// Sends `{from: me, ...}` on the peer's `call-<peer>` channel, joining it first (realtime-js needs SUBSCRIBED).
    private func signal(_ peer: String, _ event: String, _ extra: [String: SocialJSONValue]) async throws {
        guard let me = myId else { return }
        let sub = "call-\(peer)"
        if callChannelPeer != peer {
            leaveChannelTask?.cancel()
            leaveChannelTask = nil
            if let old = callChannelPeer { transport.leaveChannel("call-\(old)") }
            callChannelPeer = peer
            transport.joinChannel(sub)
        }
        guard await transport.waitUntilJoined(sub, timeout: 8) else { throw SocialError.offline("Signalling unavailable") }
        var payload = extra
        payload["from"] = .string(me)
        try await transport.sendBroadcast(sub, event: event, payload: payload)
    }

    /// Sends a one-shot signal (e.g. `busy`) to another peer without touching `callChannelPeer` or the active call.
    private func sendEphemeralSignal(to peer: String, event: String, extra: [String: SocialJSONValue]) async throws {
        guard let me = myId else { return }
        let sub = "call-\(peer)"
        let alreadyActiveChannel = (callChannelPeer == peer)
        if !alreadyActiveChannel {
            transport.joinChannel(sub)
        }
        defer {
            if !alreadyActiveChannel && callChannelPeer != peer {
                transport.leaveChannel(sub)
            }
        }
        guard await transport.waitUntilJoined(sub, timeout: 8) else { throw SocialError.offline("Signalling unavailable") }
        var payload = extra
        payload["from"] = .string(me)
        try await transport.sendBroadcast(sub, event: event, payload: payload)
    }

    private func endCall(_ error: String?, notifyLinger: Bool = true) {
        let wasIncoming = call.phase == .incoming
        cancelRing()
        connectTask?.cancel()
        connectTask = nil
        generation += 1
        if call.phase == .active { onLeaveSound?() }
        callEngine?.onEvent = nil
        callEngine?.teardown()
        callEngine = nil
        if roomEngine == nil { levels = [:] }
        let peer = call.peer
        // Leave the peer channel once the last message (hangup/decline) had time to go out,
        // unless the user already redialed that same peer within the grace window.
        if let old = callChannelPeer {
            callChannelPeer = nil
            leaveChannelTask?.cancel()
            let transport = self.transport
            leaveChannelTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, self.callChannelPeer != old else { return }
                transport.leaveChannel("call-\(old)")
            }
        }
        var s = DirectCallState()
        if let error { s.peer = peer; s.error = error }
        call = s
        if wasIncoming { onIncomingCallChanged?(nil) }
        errorTask?.cancel()
        errorTask = nil
        if let error, notifyLinger {
            let linger = errorLinger
            errorTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(linger * 1_000_000_000))
                guard !Task.isCancelled, let self, self.call.phase == .idle, self.call.error == error else { return }
                self.call = DirectCallState()
            }
        }
    }

    private func scheduleConnectTimeout(gen: Int) {
        connectTask?.cancel()
        let timeout = connectTimeout
        connectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.01, timeout) * 1_000_000_000))
            guard !Task.isCancelled, let self, gen == self.generation, self.call.phase == .connecting else { return }
            self.connectTask = nil
            self.hangUp(error: VoiceCallError.couldntConnect)
        }
    }

    private func scheduleRoomJoinTimeout(gen: Int) {
        roomJoinTask?.cancel()
        let timeout = connectTimeout
        roomJoinTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.01, timeout) * 1_000_000_000))
            guard !Task.isCancelled, let self, gen == self.roomGeneration, self.room.joining else { return }
            self.roomJoinTask = nil
            self.failRoom(VoiceCallError.couldntConnect)
        }
    }

    private func scheduleRing(_ onTimeout: @escaping @MainActor () -> Void) {
        ringTask?.cancel()
        let t = ringTimeout
        let gen = generation
        ringTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000))
            guard !Task.isCancelled, let self, gen == self.generation else { return }
            self.ringTask = nil
            onTimeout()
        }
    }

    private func cancelRing() {
        ringTask?.cancel()
        ringTask = nil
        if call.phase == .incoming {
            onRinging?(nil)
            onIncomingCallChanged?(nil)
        }
    }

    static func micMessage(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        let lower = text.lowercased()
        if lower.contains("notallowed") || lower.contains("permission") { return VoiceCallError.micDenied }
        if lower.contains("notfound") { return VoiceCallError.noMic }
        if lower.contains("notreadable") { return VoiceCallError.micBusy }
        return text.isEmpty ? "Microphone unavailable" : text
    }
}
