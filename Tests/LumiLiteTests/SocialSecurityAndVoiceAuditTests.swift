import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Test Doubles

private final class LockedState<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) { self.value = value }

    func get() -> T { lock.withLock { value } }
    func set(_ newValue: T) { lock.withLock { value = newValue } }
    func mutate(_ body: (inout T) -> Void) { lock.withLock { body(&value) } }
}

private final class CountingSessionStore: SocialSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SocialSession?
    private var _loadCount = 0

    init(initial: SocialSession? = nil) {
        self.stored = initial
    }

    var loadCount: Int { lock.withLock { _loadCount } }

    func save(_ session: SocialSession) throws {
        lock.withLock { stored = session }
    }

    func load() throws -> SocialSession? {
        lock.withLock {
            _loadCount += 1
            return stored
        }
    }

    func delete() throws {
        lock.withLock { stored = nil }
    }
}

private final class AsyncStubTransport: SocialHTTPTransport, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) async throws -> (Data, Int)

    init(_ handler: @escaping @Sendable (URLRequest) async throws -> (Data, Int)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, status) = try await handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

private struct FixedOAuthProvider: OAuthCallbackProvider {
    let payload: OAuthCallbackPayload

    func awaitCallback(
        timeout: TimeInterval,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload {
        onListening(LoopbackOAuthCallbackServer.redirectURL)
        return payload
    }
}

private final class MockSocket: RealtimeWebSocketTask, @unchecked Sendable {
    let sent = LockedState<[String]>([])
    let cancelled = LockedState<Bool>(false)
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    func resume() {}

    func sendText(_ text: String) async throws {
        sent.mutate { $0.append(text) }
    }

    func receiveText() async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            lock.withLock { continuation = cont }
        }
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        cancelled.set(true)
        let cont = lock.withLock { () -> CheckedContinuation<String, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(throwing: CancellationError())
    }
}

@MainActor
private final class MockCallTransport: CallSignalTransport {
    var joined: [String] = []
    var left: [String] = []
    var broadcasts: [(sub: String, event: String, payload: [String: SocialJSONValue])] = []
    var activeChannels: Set<String> = []

    func joinChannel(_ sub: String) {
        joined.append(sub)
        activeChannels.insert(sub)
    }

    func leaveChannel(_ sub: String) {
        left.append(sub)
        activeChannels.remove(sub)
    }

    func waitUntilJoined(_ sub: String, timeout: TimeInterval) async -> Bool {
        activeChannels.contains(sub)
    }

    func sendBroadcast(_ sub: String, event: String, payload: [String: SocialJSONValue]) async throws {
        broadcasts.append((sub, event, payload))
    }

    func trackChannelPresence(_ sub: String, payload: [String: SocialJSONValue]) {}
}

@MainActor
private final class MockVoiceEngine: VoiceMediaEngine {
    var onEvent: ((VoiceEngineEvent) -> Void)?
    var isActive: Bool = false
    var closedPeers: [String] = []
    var tornDown = false

    func startMicrophone(microphoneId: String?, speakerId: String?) async throws {
        isActive = true
    }

    func createOffer(peer: String) async throws -> SocialJSONValue {
        .object(["type": .string("offer"), "sdp": .string("v=0")])
    }

    func acceptOffer(peer: String, sdp: SocialJSONValue) async throws -> SocialJSONValue {
        .object(["type": .string("answer"), "sdp": .string("v=0")])
    }

    func setAnswer(peer: String, sdp: SocialJSONValue) async throws {}
    func addIceCandidate(peer: String, candidate: SocialJSONValue) async {}

    func closePeer(_ peer: String) {
        closedPeers.append(peer)
    }

    func setMuted(_ muted: Bool, deafened: Bool) {}

    func teardown() {
        isActive = false
        tornDown = true
    }
}

private struct AlwaysGrantMic: MicrophoneAuthorizer {
    func requestAccess() async -> Bool { true }
}

// MARK: - Audit Regression Suite

@Suite("SocialSecurityAndVoiceAuditTests")
@MainActor
struct SocialSecurityAndVoiceAuditTests {

    // MARK: C5-01, C5-07, C5-09: OAuth, Loopback Listener, Session Cache

    @Test("C5-01: OAuth guardrail keeps redirect_to=http://127.0.0.1:53682 and rejects implicit tokens")
    func oauthGuardrailAndRejectImplicitTokens() async throws {
        #expect(LoopbackOAuthCallbackServer.preferredPort == 53682)
        #expect(LoopbackOAuthCallbackServer.redirectURL.absoluteString == "http://127.0.0.1:53682")

        // Raw implicit tokens in GET query must be rejected immediately.
        let queryImplicit = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "GET /?access_token=tok&refresh_token=ref HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n"
        )
        if case .finish(.failure) = queryImplicit {} else {
            Issue.record("Expected GET query implicit tokens to be rejected.")
        }

        // Even if a provider returns .implicitTokens, SeeLumiAuthClient must reject it and require PKCE.
        let store = CountingSessionStore()
        let auth = SeeLumiAuthClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            sessionStore: store,
            oauthProvider: FixedOAuthProvider(payload: .implicitTokens(accessToken: "a", refreshToken: "r", expiresIn: 3600)),
            openExternalURL: { _ in }
        )
        do {
            _ = try await auth.signInWithGoogle()
            Issue.record("Expected signInWithGoogle to reject implicitTokens payload.")
        } catch let err as SocialError {
            if case .oauthFailed = err {} else {
                Issue.record("Expected oauthFailed error, got \(err)")
            }
        }
        #expect(try store.load() == nil)
    }

    @Test("C5-01/C5-07: Host header validation is fail-closed and handles CRLF/LF")
    func hostHeaderFailClosed() {
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\n\r\n", expectedPort: 53682) == false)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: \r\n\r\n", expectedPort: 53682) == false)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\nHost: 127.0.0.1:53682\n\n", expectedPort: 53682) == true)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: localhost:53682\r\n\r\n", expectedPort: 53682) == true)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: 127.0.0.1:53682\r\nHost: evil.com\r\n\r\n", expectedPort: 53682) == false)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", expectedPort: 53682) == false)
    }

    @Test("C5-07: Fragmented TCP POST body waits for full Content-Length")
    func fragmentedPostBodyAssembly() {
        let headers = "POST /callback HTTP/1.1\r\nHost: 127.0.0.1:53682\r\nContent-Length: 14\r\n\r\n"
        let chunk1 = Data((headers + "code=").utf8)
        #expect(LoopbackOAuthCallbackServer.evaluateHTTPRequestBuffer(chunk1) == .incomplete)

        var full = chunk1
        full.append(Data("pkce_1234".utf8))
        if case .complete(let text) = LoopbackOAuthCallbackServer.evaluateHTTPRequestBuffer(full) {
            #expect(text.hasSuffix("code=pkce_1234"))
        } else {
            Issue.record("Expected complete HTTP request once Content-Length is satisfied.")
        }
    }

    @Test("C5-09 & C5-01: validSession uses in-memory cache and signOut blocks in-flight refresh revival")
    func validSessionCacheAndSignOutEpochGuard() async throws {
        let valid = SocialSession(
            accessToken: "tok-live",
            refreshToken: "ref-live",
            expiresAt: Date().addingTimeInterval(3600),
            userId: "u1",
            email: "u1@example.com"
        )
        let store = CountingSessionStore(initial: valid)
        let auth = SeeLumiAuthClient(config: SeeLumiAPIConfig(publishableKey: "sb_pub"), sessionStore: store)

        _ = try await auth.validSession()
        _ = try await auth.validSession()
        _ = try await auth.validSession()
        #expect(store.loadCount == 1)

        // Now test in-flight refresh vs sign-out.
        let expired = SocialSession(
            accessToken: "tok-old",
            refreshToken: "ref-old",
            expiresAt: Date().addingTimeInterval(-60),
            userId: "u1",
            email: "u1@example.com"
        )
        let refreshStore = CountingSessionStore(initial: expired)
        let transport = AsyncStubTransport { request in
            if request.url?.path.contains("token") == true {
                try? await Task.sleep(nanoseconds: 120_000_000)
                let body = """
                {"access_token":"tok-revived","refresh_token":"ref-revived","expires_in":3600,"user":{"id":"u1","email":"u1@example.com"}}
                """
                return (Data(body.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }
        let raceAuth = SeeLumiAuthClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            sessionStore: refreshStore,
            transport: transport
        )

        let refreshTask = Task { try? await raceAuth.refreshSession() }
        try await Task.sleep(nanoseconds: 25_000_000)
        await raceAuth.signOut()
        let revived = await refreshTask.value

        #expect(revived == nil)
        #expect(try refreshStore.load() == nil)
    }

    // MARK: C5-02: KeychainPresenceGate & SocialCoordinator Restore Race

    @Test("C5-02: Background restore does not overwrite sign-out")
    func backgroundRestoreRespectsSignOut() async throws {
        let session = SocialSession(
            accessToken: "tok",
            refreshToken: "ref",
            expiresAt: Date().addingTimeInterval(3600),
            userId: "u-bg",
            email: nil
        )
        let store = CountingSessionStore(initial: session)
        let auth = SeeLumiAuthClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            sessionStore: store,
            transport: AsyncStubTransport { _ in (Data("{}".utf8), 200) }
        )
        let coordinator = SocialCoordinator(
            authClient: auth,
            socialClient: SeeLumiSocialClient(transport: AsyncStubTransport { _ in (Data("[]".utf8), 200) }),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            sessionRestore: .background
        )
        await coordinator.signOut()
        await coordinator.waitForSessionRestore()
        #expect(coordinator.accountMode == .signedOut)
    }

    // MARK: C5-03 & C5-06: Realtime v2, reply_to, Zombie Heartbeat, Sleep/Lock, Study Notification

    @Test("C5-03: Phoenix v2 array encoding, join_ref, subscriptions, and ChatMessage bigint reply_to")
    func realtimeV2AndBigintReplyTo() throws {
        let url = SeeLumiAPIConfig(publishableKey: "sb_pub").realtimeWebSocketURL()
        #expect(url.absoluteString.contains("vsn=2.0.0"))

        let join = PhoenixFrame.phxJoin(topic: "realtime:social-u1", ref: "1", joinRef: "1", payload: ["a": .int(1)])
        let encoded = try join.encode()
        #expect(encoded.hasPrefix("[\"1\",\"1\",\"realtime:social-u1\",\"phx_join\""))
        let decoded = try PhoenixFrame.decode(from: encoded)
        #expect(decoded.joinRef == "1")
        #expect(decoded.ref == "1")

        let social = PhoenixFrame.joinPayload(topic: "realtime:social-u1", userId: "u1", accessToken: "tok")
        let socialTables = social["config"]?.objectValue?["postgres_changes"]?.arrayValue?
            .compactMap { $0.objectValue }
            .map { "\($0["event"]?.stringValue ?? ""):\($0["table"]?.stringValue ?? "")" } ?? []
        #expect(socialTables.contains("UPDATE:messages"))

        let groups = PhoenixFrame.joinPayload(topic: "realtime:groups-u1", userId: "u1", accessToken: "tok")
        let groupTables = groups["config"]?.objectValue?["postgres_changes"]?.arrayValue?
            .compactMap { $0.objectValue?["table"]?.stringValue } ?? []
        #expect(groupTables.contains("group_reads"))

        let ring = PhoenixFrame.joinPayload(topic: "realtime:ring-g1", userId: "u1", accessToken: "tok")
        #expect(ring["config"]?.objectValue?["presence"]?.objectValue?["enabled"] == .bool(false))

        // ChatMessage reply_to supports both Int64/bigint and String.
        let intReplyJSON = Data(#"{"id":9007199254740993,"sender":"u1","body":"hi","reply_to":9007199254740991}"#.utf8)
        let msgInt = try JSONDecoder().decode(ChatMessage.self, from: intReplyJSON)
        #expect(msgInt.id == "9007199254740993")
        #expect(msgInt.replyToId == "9007199254740991")

        let strReplyJSON = Data(#"{"id":"10","sender":"u1","body":"hi","reply_to":"9"}"#.utf8)
        let msgStr = try JSONDecoder().decode(ChatMessage.self, from: strReplyJSON)
        #expect(msgStr.replyToId == "9")
    }

    @Test("C5-03: Zombie heartbeat detection, screen lock vs display sleep separation, and JWT refresh on reconnect")
    func realtimeZombieHeartbeatLockSeparationAndJWTRefresh() async throws {
        let sockets = LockedState<[MockSocket]>([])
        let realtime = SeeLumiRealtimeClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            socketFactory: { _ in
                let s = MockSocket()
                sockets.mutate { $0.append(s) }
                return s
            },
            observeSystemNotifications: false
        )

        let session = SocialSession(
            accessToken: "tok-1",
            refreshToken: "ref-1",
            expiresAt: Date().addingTimeInterval(3600),
            userId: "u1",
            email: nil
        )
        realtime.connect(session: session)
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:social-u1",
            event: "phx_reply",
            payload: ["status": .string("ok")],
            ref: realtime.pendingJoinRef(for: "realtime:social-u1")
        ))
        #expect(realtime.connectionState == .connected)

        // First heartbeat sets pending; second unacked heartbeat drops zombie socket.
        realtime.triggerHeartbeatForTesting()
        #expect(realtime.hasUnackedHeartbeat == true)
        realtime.triggerHeartbeatForTesting()
        #expect(realtime.connectionState == .reconnecting)

        // Separate screen lock vs display sleep: waking display while still locked stays asleep.
        realtime.handleScreenLocked()
        realtime.handleDisplayDidSleep()
        #expect(realtime.isSystemAsleep == true)
        realtime.handleDisplayDidWake()
        #expect(realtime.isSystemAsleep == true)
        realtime.handleScreenUnlocked()
        #expect(realtime.isSystemAsleep == false)

        // JWT refresh before reconnect when server rejects expired token.
        let refreshCalls = LockedState<Int>(0)
        realtime.onTokenRefreshNeeded = {
            refreshCalls.mutate { $0 += 1 }
            return SocialSession(
                accessToken: "tok-refreshed",
                refreshToken: "ref-2",
                expiresAt: Date().addingTimeInterval(3600),
                userId: "u1",
                email: nil
            )
        }
        realtime.disconnect()
        realtime.connect(session: session)
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:social-u1",
            event: "phx_reply",
            payload: ["status": .string("error"), "response": .object(["reason": .string("InvalidJWTToken")])],
            ref: realtime.pendingJoinRef(for: "realtime:social-u1")
        ))
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            let sent = sockets.get().last?.sent.get().joined(separator: "\n") ?? ""
            if refreshCalls.get() == 1 && sent.contains("tok-refreshed") { break }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        #expect(refreshCalls.get() == 1)
        let lastSent = sockets.get().last?.sent.get().joined(separator: "\n") ?? ""
        #expect(lastSent.contains("tok-refreshed"))
        realtime.disconnect()
    }

    @Test("C5-03: Started studying notification debounces and applies cooldown")
    func startedStudyingDebounceAndCooldown() async throws {
        let session = SocialSession(
            accessToken: "tok",
            refreshToken: "ref",
            expiresAt: Date().addingTimeInterval(3600),
            userId: "me",
            email: nil
        )
        let realtime = SeeLumiRealtimeClient(observeSystemNotifications: false)
        let coordinator = SocialCoordinator(
            authClient: SeeLumiAuthClient(sessionStore: CountingSessionStore(initial: session)),
            realtimeClient: realtime,
            sessionRestore: .immediate
        )
        coordinator.studyStartDebounceInterval = 0.05
        coordinator.studyStartCooldownInterval = 1800
        coordinator.resolveDisplayName = { id in id == "f1" ? "Budi" : nil }

        var events: [(String, String)] = []
        coordinator.onFriendStartedStudying = { uid, msg in
            events.append((uid, msg))
        }

        // Initial sync establishes baseline (no notification).
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:study-g1",
            event: "presence_state",
            payload: ["f1": .object(["id": .string("f1"), "state": .string("here")])]
        ))
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(events.isEmpty)

        // Transition to studying -> fires after debounce.
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:study-g1",
            event: "presence_diff",
            payload: ["joins": .object(["f1": .object(["id": .string("f1"), "state": .string("studying")])]), "leaves": .object([:])]
        ))
        let notifyDeadline = Date().addingTimeInterval(1.5)
        while events.isEmpty && Date() < notifyDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        #expect(events.count == 1)
        #expect(events.first?.1 == "Budi started studying")

        // Leave and rejoin within cooldown -> suppressed.
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:study-g1",
            event: "presence_diff",
            payload: ["joins": .object([:]), "leaves": .object(["f1": .object([:])])]
        ))
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:study-g1",
            event: "presence_diff",
            payload: ["joins": .object(["f1": .object(["id": .string("f1"), "state": .string("studying")])]), "leaves": .object([:])]
        ))
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(events.count == 1)
    }

    // MARK: C5-04: E2EE Hardening

    @Test("C5-04: E2EE validates PBKDF2 iteration bounds and SecRandomCopyBytes length")
    func e2eeCryptoHardening() throws {
        let salt = try E2EECrypto.secureRandomBytes(16)
        #expect(salt.count == 16)

        do {
            _ = try E2EECrypto.secureRandomBytes(-1)
            Issue.record("Expected negative random byte count to throw.")
        } catch let err as E2EECrypto.CryptoError {
            if case .randomGenerationFailed = err {} else { Issue.record("Unexpected error \(err)") }
        }

        do {
            _ = try E2EECrypto.pbkdf2Key(passphrase: "secret123", salt: salt, iterations: 10)
            Issue.record("Expected too-low PBKDF2 iterations to throw invalidIterations.")
        } catch let err as E2EECrypto.CryptoError {
            #expect(err == .invalidIterations)
        }

        do {
            _ = try E2EECrypto.pbkdf2Key(passphrase: "secret123", salt: salt, iterations: 99_000_000)
            Issue.record("Expected too-high PBKDF2 iterations to throw invalidIterations.")
        } catch let err as E2EECrypto.CryptoError {
            #expect(err == .invalidIterations)
        }

        let badBackup = E2EECrypto.Backup(kid: "k", salt: E2EECrypto.base64URL(salt), iterations: 1, iv: "iv", blob: "blob")
        do {
            _ = try E2EECrypto.restoreBackup(badBackup, passphrase: "secret123")
            Issue.record("Expected restoreBackup with low iterations to throw invalidIterations.")
        } catch let err as E2EECrypto.CryptoError {
            #expect(err == .invalidIterations)
        }
    }

    // MARK: C5-05 & C5-08: Voice WebRTC & CoreAudio HAL

    @Test("C5-05: WebRTC origin validation allows only https://localhost microphone")
    func webRTCOriginValidation() {
        #expect(WebRTCVoiceEngine.isAllowedMediaOrigin(scheme: "https", host: "localhost", isMicrophone: true) == true)
        #expect(WebRTCVoiceEngine.isAllowedMediaOrigin(scheme: "http", host: "localhost", isMicrophone: true) == false)
        #expect(WebRTCVoiceEngine.isAllowedMediaOrigin(scheme: "https", host: "evil.example", isMicrophone: true) == false)
        #expect(WebRTCVoiceEngine.isAllowedMediaOrigin(scheme: "https", host: "localhost", isMicrophone: false) == false)
    }

    @Test("C5-05: Busy reply preserves active call, DND replies busy, single peer failure keeps group room, sleep tears down")
    func callManagerStabilization() async throws {
        let transport = MockCallTransport()
        var engines: [MockVoiceEngine] = []
        let manager = CallManager(
            transport: transport,
            microphone: AlwaysGrantMic(),
            ringTimeout: 5,
            connectTimeout: 0.15,
            errorLinger: 0.1,
            makeEngine: {
                let e = MockVoiceEngine()
                engines.append(e)
                return e
            }
        )
        manager.isFriend = { _ in true }
        manager.groupMembers = { _ in ["me", "p1", "p2"] }
        manager.activate(userId: "me")

        // 1. Incoming call sets hasIncomingCall and fires onIncomingCallChanged; DND replies busy instead.
        var incomingLog: [String?] = []
        manager.onIncomingCallChanged = { incomingLog.append($0) }
        manager.isDoNotDisturb = { true }
        manager.handleBroadcast(sub: "call-me", event: "invite", payload: ["from": .string("p1")])
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(manager.hasIncomingCall == false)
        #expect(transport.broadcasts.contains { $0.sub == "call-p1" && $0.event == "busy" })

        // 2. Active call + second invite -> replies busy WITHOUT leaving active call channel!
        manager.isDoNotDisturb = { false }
        await manager.startCall(to: "p1")
        #expect(transport.activeChannels.contains("call-p1"))
        manager.handleBroadcast(sub: "call-me", event: "invite", payload: ["from": .string("p2")])
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(manager.call.peer == "p1")
        #expect(transport.activeChannels.contains("call-p1"))
        #expect(transport.broadcasts.contains { $0.sub == "call-p2" && $0.event == "busy" })

        // 3. Fast redial within 300ms does not drop the redialed channel.
        manager.hangUp()
        await manager.startCall(to: "p1")
        try await Task.sleep(nanoseconds: 350_000_000)
        #expect(transport.activeChannels.contains("call-p1"))

        // 4. Mac sleep tears down active call cleanly.
        manager.handleSystemWillSleep()
        #expect(manager.call.phase == .idle)
        #expect(manager.hasLiveAudio == false)

        // 5. Group room: single peer failure drops only that peer, does not leave room.
        await manager.joinRoom("g1")
        manager.handleVoicePresence(sub: "voice-g1", state: ["p1": ["joinedAt": .int(1)], "p2": ["joinedAt": .int(2)]])
        manager.handleVoicePresence(sub: "voice-g1", state: [
            "me": ["joinedAt": .int(3)],
            "p1": ["joinedAt": .int(1)],
            "p2": ["joinedAt": .int(2)]
        ])
        #expect(manager.room.groupId == "g1")
        #expect(manager.room.joining == false)

        engines.last?.onEvent?(.connectionState(peer: "p1", state: "failed"))
        #expect(manager.room.groupId == "g1")
        #expect(engines.last?.closedPeers.contains("p1") == true)

        // Whole engine crash ("*") fails the room.
        engines.last?.onEvent?(.connectionState(peer: "*", state: "failed"))
        #expect(manager.room.error == VoiceCallError.couldntConnect)

        // 6. Incoming call callback fires and clears on decline.
        manager.handleBroadcast(sub: "call-me", event: "invite", payload: ["from": .string("p1")])
        #expect(manager.hasIncomingCall == true)
        #expect(incomingLog.last == "p1")
        manager.declineCall()
        #expect(manager.hasIncomingCall == false)
        #expect(incomingLog.last == .some(nil))
    }

    @Test("C5-08: AudioDeviceCatalog refreshAsync and start/stop observing run cleanly off MainActor")
    func audioDeviceCatalogLifecycle() async {
        let catalog = AudioDeviceCatalog()
        catalog.startObserving()
        catalog.startObserving()
        await catalog.refreshAsync()
        catalog.stopObserving()
        catalog.stopObserving()
    }
}
