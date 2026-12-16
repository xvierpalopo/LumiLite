import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Test Doubles

private final class MockSocialTransport: SocialHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: (URLRequest) throws -> (Data, Int)
    private var recorded: [URLRequest] = []

    init(_ handler: @escaping (URLRequest) throws -> (Data, Int)) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock {
            recorded.append(request)
        }

        let (data, statusCode) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? SeeLumiAPIConfig.defaultBaseURL,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

private final class MockOAuthProvider: OAuthCallbackProvider, @unchecked Sendable {
    let redirectURL: URL
    let payloadToReturn: OAuthCallbackPayload

    init(
        redirectURL: URL = URL(string: "http://127.0.0.1:53682")!,
        payloadToReturn: OAuthCallbackPayload = .pkceCode("pkce_code_xyz")
    ) {
        self.redirectURL = redirectURL
        self.payloadToReturn = payloadToReturn
    }

    func awaitCallback(
        timeout: TimeInterval,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload {
        onListening(redirectURL)
        return payloadToReturn
    }
}

private final class MockRealtimeSocket: RealtimeWebSocketTask, @unchecked Sendable {
    private let lock = NSLock()
    private var _resumed = false
    private var _cancelCount = 0
    private var _sentTexts: [String] = []
    private var receiveContinuation: CheckedContinuation<String, Error>?

    var resumed: Bool {
        lock.lock(); defer { lock.unlock() }
        return _resumed
    }

    var cancelCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _cancelCount
    }

    var sentTexts: [String] {
        lock.lock(); defer { lock.unlock() }
        return _sentTexts
    }

    func resume() {
        lock.lock()
        _resumed = true
        lock.unlock()
    }

    func sendText(_ text: String) async throws {
        lock.withLock {
            _sentTexts.append(text)
        }
    }

    func receiveText() async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            receiveContinuation = cont
            lock.unlock()
        }
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        lock.lock()
        _cancelCount += 1
        let cont = receiveContinuation
        receiveContinuation = nil
        lock.unlock()
        cont?.resume(throwing: CancellationError())
    }
}

// MARK: - Social Engine Test Suite

@Suite("SocialEngineTests")
@MainActor
struct SocialEngineTests {

    @Test("PKCE generates RFC 7636 verifier & S256 challenge and Google OAuth PKCE exchanges code")
    func pkceAndGoogleOAuthFlow() async throws {
        let pkce = PKCEParameters.generate()
        #expect(pkce.codeVerifier.count >= 43 && pkce.codeVerifier.count <= 128)
        #expect(!pkce.codeVerifier.contains("="))
        #expect(!pkce.codeVerifier.contains("+"))
        #expect(!pkce.codeVerifier.contains("/"))
        #expect(pkce.codeChallengeMethod == "s256")
        #expect(pkce.codeChallenge == PKCEParameters.challenge(for: pkce.codeVerifier))
        #expect(!pkce.codeChallenge.contains("="))

        // Verify default publishable key is populated
        #expect(SeeLumiAPIConfig().publishableKey.hasPrefix("sb_publishable_"))

        // Verify loopback HTTP parser extracts authorization code cleanly with matching state
        let parsed = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "GET /?code=abc_123&state=ok HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n",
            expectedState: "ok"
        )
        #expect(parsed == .finish(.success(.pkceCode("abc_123"))))

        let config = SeeLumiAPIConfig(publishableKey: "sb_publishable_test")
        let transport = MockSocialTransport { req in
            let path = req.url?.path ?? ""
            let query = req.url?.query ?? ""
            if path.hasSuffix("/auth/v1/token") && query.contains("grant_type=pkce") {
                let json = """
                {
                  "access_token": "acc_pkce_1",
                  "refresh_token": "ref_pkce_1",
                  "token_type": "bearer",
                  "expires_in": 3600,
                  "user": { "id": "uid-google-1", "email": "mahasiswa@itb.ac.id" }
                }
                """
                return (Data(json.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }

        let openedBox = OSAllocatedBox<URL?>(nil)
        let store = InMemorySocialSessionStore()
        let authClient = SeeLumiAuthClient(
            config: config,
            sessionStore: store,
            transport: transport,
            oauthProvider: MockOAuthProvider(payloadToReturn: .pkceCode("google_code_99")),
            openExternalURL: { url in openedBox.set(url) }
        )

        let session = try await authClient.signInWithGoogle()
        #expect(session.userId == "uid-google-1")
        #expect(session.email == "mahasiswa@itb.ac.id")
        #expect(try store.load()?.accessToken == "acc_pkce_1")

        let authorizeURL = try #require(openedBox.get())
        let authorizeStr = authorizeURL.absoluteString
        #expect(authorizeStr.contains("/auth/v1/authorize"))
        #expect(authorizeStr.contains("provider=google"))
        #expect(authorizeStr.contains("redirect_to=http%3A%2F%2F127.0.0.1%3A53682&"))
        #expect(!authorizeStr.contains("state="))
        #expect(authorizeStr.contains("code_challenge_method=s256"))

        let tokenReq = try #require(transport.requests.first)
        #expect(tokenReq.value(forHTTPHeaderField: "apikey") == "sb_publishable_test")
        let bodyText = String(data: tokenReq.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(bodyText.contains("google_code_99"))
        #expect(bodyText.contains("code_verifier"))
    }

    @Test("Email sign-in, automatic token refresh, and sign-out epoch last_seen offline mark")
    func emailAuthRefreshAndSignOut() async throws {
        let config = SeeLumiAPIConfig(publishableKey: "sb_pub_key")
        let transport = MockSocialTransport { req in
            let path = req.url?.path ?? ""
            let query = req.url?.query ?? ""
            if path.hasSuffix("/auth/v1/token") && query.contains("grant_type=password") {
                let json = """
                {
                  "access_token": "acc_expired",
                  "refresh_token": "ref_valid",
                  "expires_at": 1000,
                  "user": { "id": "uid-ugm-1", "email": "student@mail.ugm.ac.id" }
                }
                """
                return (Data(json.utf8), 200)
            }
            if path.hasSuffix("/auth/v1/token") && query.contains("grant_type=refresh_token") {
                let json = """
                {
                  "access_token": "acc_refreshed",
                  "refresh_token": "ref_next",
                  "expires_in": 3600,
                  "user": { "id": "uid-ugm-1", "email": "student@mail.ugm.ac.id" }
                }
                """
                return (Data(json.utf8), 200)
            }
            return (Data("{}".utf8), 200)
        }

        let store = InMemorySocialSessionStore()
        let authClient = SeeLumiAuthClient(config: config, sessionStore: store, transport: transport)
        let socialClient = SeeLumiSocialClient(config: config, transport: transport)

        let signedIn = try await authClient.signInWithPassword(email: "student@mail.ugm.ac.id", password: "password123")
        #expect(signedIn.accessToken == "acc_expired")

        // Expired token triggers automatic refresh
        let valid = try await authClient.validSession(now: Date())
        #expect(valid.accessToken == "acc_refreshed")
        #expect(try store.load()?.refreshToken == "ref_next")

        // Sign out marks profiles.last_seen to epoch 1970-01-01T00:00:00.000Z and clears store
        await authClient.signOut { uid, token in
            try? await socialClient.markOfflineOnSignOut(userId: uid, accessToken: token)
        }
        #expect(try store.load() == nil)

        let offlinePatch = transport.requests.first {
            $0.httpMethod == "PATCH" && ($0.url?.path.hasSuffix("/rest/v1/profiles") == true)
        }
        let patchBody = String(data: offlinePatch?.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(patchBody.contains(SocialDateCodec.offlineEpochISO8601))
    }

    @Test("shareStudy gating blocks study_days upsert when false and retries without subjects on PGRST204")
    func shareStudyGatingAndSubjectsFallback() async throws {
        let config = SeeLumiAPIConfig(publishableKey: "sb_pub")
        let callCounter = OSAllocatedBox<Int>(0)
        let transport = MockSocialTransport { req in
            if req.url?.path.hasSuffix("/rest/v1/study_days") == true {
                let attempt = callCounter.increment()
                let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
                if attempt == 1 && body.contains("subjects") {
                    let errJSON = #"{"code":"PGRST204","message":"Could not find the 'subjects' column"}"#
                    return (Data(errJSON.utf8), 400)
                }
                return (Data("[]".utf8), 201)
            }
            return (Data("[]".utf8), 200)
        }

        let socialClient = SeeLumiSocialClient(config: config, transport: transport)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-study-gating-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tracker = LocalStudyTrackerStore(directoryURL: tempDir)
        #expect(tracker.privacy.shareStudy == false)

        let syncEvents = OSAllocatedBox<[StudySyncTransition]>([])
        tracker.onStudySyncTransition = { transition, record, _ in
            syncEvents.append(transition)
            _ = try? await socialClient.upsertStudyDay(record, shareStudy: true, accessToken: "tok")
        }

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        tracker.startSession(mode: .pomodoro, label: "OS", subject: "OS", userId: "uid-1", now: t0)
        tracker.pauseSession(userId: "uid-1", now: t0.addingTimeInterval(25 * 60))
        tracker.resumeSession(userId: "uid-1", now: t0.addingTimeInterval(30 * 60))
        _ = tracker.finishSession(userId: "uid-1", now: t0.addingTimeInterval(45 * 60))

        // Give any stray Tasks a chance to run
        try await Task.sleep(nanoseconds: 50_000_000)

        // shareStudy == false -> 0 sync triggers, 0 HTTP calls, but local minutes recorded!
        #expect(syncEvents.get().isEmpty)
        #expect(transport.requests.isEmpty)
        #expect(tracker.computeStats(now: t0.addingTimeInterval(45 * 60)).todayMinutes == 40)

        // Direct client gating check when shareStudy == false
        let record = StudyDayRecord(userId: "uid-1", day: "2026-12-14", minutes: 1200, subjects: ["OS": 1200])
        let skipped = try await socialClient.upsertStudyDay(record, shareStudy: false, accessToken: "tok")
        #expect(skipped == false)
        #expect(transport.requests.isEmpty)

        // Now enable shareStudy == true -> clamps minutes to 960 and handles PGRST204 fallback omitting subjects
        let sent = try await socialClient.upsertStudyDay(record, shareStudy: true, accessToken: "tok")
        #expect(sent == true)
        #expect(transport.requests.count == 2)

        let firstBody = String(data: transport.requests[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(firstBody.contains("960"))
        #expect(firstBody.contains("subjects"))

        let retryBody = String(data: transport.requests[1].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(retryBody.contains("960"))
        #expect(!retryBody.contains("subjects"))
    }

    @Test("Phoenix Channels frame codec, sleep/wake auto-disconnect, 3-min offline threshold, and local startedAt duration")
    func phoenixCodecAndSleepWakeBatteryGuard() async throws {
        // 1. Frame encode/decode (v1 object & v2 array)
        let hb = PhoenixFrame.heartbeat(ref: "7")
        let encodedHB = try hb.encode()
        let decodedHB = try PhoenixFrame.decode(from: encodedHB)
        #expect(decodedHB.topic == "phoenix")
        #expect(decodedHB.event == "heartbeat")
        #expect(decodedHB.ref == "7")

        let v2Array = #"["1","2","realtime:study-g1","presence_diff",{"joins":{"u2":{"metas":[{"id":"u2","state":"studying","label":"Algo","since":"2026-12-14T06:00:00.000Z","todayMin":50}]}},"leaves":{}}]"#
        let decodedV2 = try PhoenixFrame.decode(from: v2Array)
        #expect(decodedV2.topic == "realtime:study-g1")
        #expect(decodedV2.event == "presence_diff")

        // 2. Realtime client sleep/wake lifecycle
        let socketsBox = OSAllocatedBox<[MockRealtimeSocket]>([])
        let realtime = SeeLumiRealtimeClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            socketFactory: { _ in
                let sock = MockRealtimeSocket()
                socketsBox.append(sock)
                return sock
            },
            observeSystemNotifications: false
        )

        // Before sign-in: disconnected, 0 timers
        #expect(realtime.connectionState == .disconnected)
        #expect(realtime.hasActiveHeartbeatTimer == false)
        #expect(realtime.hasActiveLastSeenTimer == false)

        let session = SocialSession(
            accessToken: "tok_rt",
            refreshToken: "ref_rt",
            expiresAt: Date().addingTimeInterval(3600),
            userId: "uid-rt-1",
            email: "test@ui.ac.id"
        )
        realtime.connect(session: session, studyGroupIds: ["g1"])

        // Not "Live" until the server acks the social join with phx_reply ok.
        #expect(realtime.connectionState == .connecting)
        let socialTopic = "realtime:social-uid-rt-1"
        realtime.handleInboundFrame(PhoenixFrame(
            topic: socialTopic, event: "phx_reply",
            payload: ["status": .string("ok"), "response": .object([:])],
            ref: realtime.pendingJoinRef(for: socialTopic)
        ))
        #expect(realtime.connectionState == .connected)
        #expect(realtime.hasActiveHeartbeatTimer == true)
        #expect(realtime.hasActiveLastSeenTimer == true)
        #expect(realtime.joinedTopics.contains("realtime:social-uid-rt-1"))
        #expect(realtime.joinedTopics.contains("realtime:groups-uid-rt-1"))
        #expect(realtime.joinedTopics.contains("realtime:study-g1"))

        // Process inbound presence_diff and verify local startedAt duration (no timer)
        realtime.handleInboundFrame(decodedV2)
        let friendPresence = try #require(realtime.friendPresences["u2"])
        #expect(friendPresence.isStudying == true)
        #expect(friendPresence.label == "Algo")
        let checkNow = try #require(SocialDateCodec.parseISO8601("2026-12-14T06:45:00.000Z"))
        #expect(Int(friendPresence.elapsedStudySeconds(at: checkNow)) == 45 * 60)
        #expect(friendPresence.formattedLiveDuration(at: checkNow) == "45m")

        // System sleep / screen lock -> immediately cancels socket and stops BOTH timers
        realtime.handleSystemWillSleep()
        #expect(realtime.connectionState == .pausedForSleep)
        #expect(realtime.hasActiveHeartbeatTimer == false)
        #expect(realtime.hasActiveLastSeenTimer == false)
        #expect(socketsBox.get().first?.cancelCount == 1)

        // System wake -> reconnects with backoff (attempt 0 = 10ms) and restores timers
        realtime.handleSystemDidWake()
        for _ in 0..<40 where socketsBox.get().count < 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(realtime.connectionState == .reconnecting)
        realtime.handleInboundFrame(PhoenixFrame(
            topic: socialTopic, event: "phx_reply",
            payload: ["status": .string("ok")],
            ref: realtime.pendingJoinRef(for: socialTopic)
        ))
        #expect(realtime.connectionState == .connected)
        #expect(realtime.hasActiveHeartbeatTimer == true)
        #expect(realtime.hasActiveLastSeenTimer == true)
        #expect(socketsBox.get().count == 2)

        // Disconnect clears timers & stays disconnected on subsequent wake
        realtime.disconnect()
        realtime.handleSystemWillSleep()
        realtime.handleSystemDidWake()
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(realtime.connectionState == .disconnected)
        #expect(realtime.hasActiveHeartbeatTimer == false)
        #expect(realtime.hasActiveLastSeenTimer == false)

        // 3. 3-minute offline threshold per lumi-social-spec.md §4.2
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let freshProfile = SocialProfile(id: "a", presence: .online, lastSeen: now.addingTimeInterval(-120))
        let staleProfile = SocialProfile(id: "b", presence: .online, lastSeen: now.addingTimeInterval(-200))
        let invisibleProfile = SocialProfile(id: "c", presence: .invisible, lastSeen: now)
        #expect(freshProfile.effectivePresence(now: now) == .online)
        #expect(staleProfile.effectivePresence(now: now) == .offline)
        #expect(invisibleProfile.effectivePresence(now: now) == .offline)
    }

    @Test("Local study tracker streak calculation, JSON persistence, and client-side leaderboard ranking")
    func localStreakPersistenceAndLeaderboard() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-streak-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let today = try #require(SocialDateCodec.date(fromDayKey: "2026-12-14", calendar: cal)).addingTimeInterval(10 * 3600)
        let store = LocalStudyTrackerStore(directoryURL: tempDir, calendar: cal)

        // Older 4-day streak: Dec 5, 6, 7, 8
        for offset in [-9, -8, -7, -6] {
            let d = try #require(cal.date(byAdding: .day, value: offset, to: today))
            store.logManualMinutes(30, subject: "Algo", on: d)
        }
        // Current 3-day streak: Dec 12, 13, 14
        store.logManualMinutes(45, subject: "OS", on: try #require(cal.date(byAdding: .day, value: -2, to: today)))
        store.logManualMinutes(60, subject: "DB", on: try #require(cal.date(byAdding: .day, value: -1, to: today)))
        store.logManualMinutes(90, subject: "OS", on: today)

        let stats = store.computeStats(now: today)
        #expect(stats.currentStreakDays == 3)
        #expect(stats.longestStreakDays == 4)
        #expect(stats.todayMinutes == 90)
        #expect(stats.weekMinutes == 225) // Dec 8 (30) + Dec 12 (45) + Dec 13 (60) + Dec 14 (90)
        #expect(stats.last7Days.count == 7)
        #expect(stats.last7Days.last?.isToday == true)
        #expect(stats.last7Days.last?.minutes == 90)

        // Reload from JSON on disk and confirm identical state
        let reloaded = LocalStudyTrackerStore(directoryURL: tempDir, calendar: cal)
        #expect(reloaded.computeStats(now: today) == stats)

        // Client-side leaderboard sorting (minutes desc, then streak desc)
        let profiles: [String: SocialProfile] = [
            "u1": SocialProfile(id: "u1", username: "evans", displayName: "Evans"),
            "u2": SocialProfile(id: "u2", username: "siti", displayName: "Siti"),
            "u3": SocialProfile(id: "u3", username: "budi", displayName: "Budi")
        ]
        let records = [
            StudyDayRecord(userId: "u1", day: "2026-12-14", minutes: 90),
            StudyDayRecord(userId: "u2", day: "2026-12-14", minutes: 90),
            StudyDayRecord(userId: "u2", day: "2026-12-13", minutes: 30),
            StudyDayRecord(userId: "u3", day: "2026-12-14", minutes: 40)
        ]

        let dailyRanks = StudyLeaderboardCalculator.compute(
            window: .day,
            records: records,
            profiles: profiles,
            currentUserId: "u1",
            now: today,
            calendar: cal
        )
        #expect(dailyRanks.count == 3)
        // u2 and u1 tie at 90m today, u2 wins tiebreak with 2d streak vs u1's 1d streak
        #expect(dailyRanks[0].userId == "u2")
        #expect(dailyRanks[0].rank == 1)
        #expect(dailyRanks[1].userId == "u1")
        #expect(dailyRanks[1].isCurrentUser == true)
        #expect(dailyRanks[2].userId == "u3")
    }

    @Test("Offline and server email/RLS rejection fall back cleanly to Local Study Tracking Only + defensive decoding")
    func offlineAndServerRejectionFallback() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-fallback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Server rejects non-UI email domain with HTTP 403
        let rejectingTransport = MockSocialTransport { _ in
            let body = #"{"error_code":"signup_disabled","msg":"Email domain not allowed by policy"}"#
            return (Data(body.utf8), 403)
        }
        let coordinator = SocialCoordinator(
            authClient: SeeLumiAuthClient(
                sessionStore: InMemorySocialSessionStore(),
                transport: rejectingTransport
            ),
            socialClient: SeeLumiSocialClient(transport: rejectingTransport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir)
        )

        await coordinator.signInWithEmail(email: "student@itb.ac.id", password: "password123")
        #expect(coordinator.accountMode.isLocalOnly == true)
        #expect(coordinator.isSignedIn == false)

        // Local study tracker remains 100% functional after fallback
        coordinator.studyTracker.logManualMinutes(25, subject: "Kalkulus")
        #expect(coordinator.studyTracker.computeStats().todayMinutes == 25)

        // 2. Offline network error also falls back to Local Study Tracking Only
        let offlineTransport = MockSocialTransport { _ in
            throw URLError(.notConnectedToInternet)
        }
        let offlineCoordinator = SocialCoordinator(
            authClient: SeeLumiAuthClient(
                sessionStore: InMemorySocialSessionStore(),
                transport: offlineTransport
            ),
            socialClient: SeeLumiSocialClient(transport: offlineTransport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir)
        )
        await offlineCoordinator.signInWithEmail(email: "student@ui.ac.id", password: "password123")
        #expect(offlineCoordinator.accountMode.isLocalOnly == true)

        // 3. Defensive decoding ignores unknown server keys and unknown enum values
        let weirdProfileJSON = Data(#"{"id":"p1","username":"aria","presence":"hyperfocus_v2","extra_future_col":123,"last_seen":null}"#.utf8)
        let decodedProfile = try JSONDecoder().decode(SocialProfile.self, from: weirdProfileJSON)
        #expect(decodedProfile.id == "p1")
        #expect(decodedProfile.presence == .offline)
        #expect(decodedProfile.effectiveDisplayName == "aria")
    }

    @Test("Loopback OAuth anti-CSRF state, Host header, implicit bridge nonce, error classification, and study boundary grace")
    func loopbackSecurityAndStudyBoundaryGrace() async throws {
        // 1. State mismatch rejected
        let badState = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "GET /?code=abc&state=wrong HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n",
            expectedState: "expected_state"
        )
        if case .finish(.failure) = badState {} else {
            Issue.record("Expected state mismatch to fail.")
        }

        // 2. Favicon ignored
        #expect(LoopbackOAuthCallbackServer.parseCallbackRequest("GET /favicon.ico HTTP/1.1\r\n\r\n") == .ignore(statusCode: 204))

        // 3. Disallowed Host header rejected (DNS rebinding guard)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: evil.example.com:53682\r\n\r\n", expectedPort: 53682) == false)
        #expect(LoopbackOAuthCallbackServer.isAllowedLoopbackHostHeader("GET / HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n", expectedPort: 53682) == true)

        // 4. Implicit bridge POST requires valid bridgeNonce + state
        let validPost = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "POST /callback HTTP/1.1\r\nHost: 127.0.0.1:53682\r\nX-Lumi-Bridge-Nonce: nonce_1\r\n\r\naccess_token=tok_1&refresh_token=ref_1&expires_in=3600&state=st_1",
            expectedState: "st_1",
            expectedBridgeNonce: "nonce_1"
        )
        #expect(validPost == .finish(.success(.implicitTokens(accessToken: "tok_1", refreshToken: "ref_1", expiresIn: 3600))))

        let badNoncePost = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "POST /callback HTTP/1.1\r\nHost: 127.0.0.1:53682\r\nX-Lumi-Bridge-Nonce: wrong\r\n\r\naccess_token=tok_1&refresh_token=ref_1&state=st_1",
            expectedState: "st_1",
            expectedBridgeNonce: "nonce_1"
        )
        if case .finish(.failure) = badNoncePost {} else {
            Issue.record("Expected invalid bridge nonce to fail.")
        }

        // 5. HTML escaping & error sanitization
        #expect(SeeLumiAuthClient.htmlEscape("<script>\"x\"</script>") == "&lt;script&gt;&quot;x&quot;&lt;/script&gt;")
        let sanitized = SeeLumiAuthClient.sanitizeErrorMessage("bad eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig access_token=secret123")
        #expect(!sanitized.contains("eyJhbGci"))
        #expect(!sanitized.contains("secret123"))

        // 6. LocalStudyTrackerStore boundary grace (59.95s -> 1m, 1499.95s -> 25m) and startSession flush
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-grace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let tracker = LocalStudyTrackerStore(directoryURL: tempDir)
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        tracker.startSession(mode: .pomodoro, label: "Focus 1", now: t0)
        let rec1 = tracker.finishSession(now: t0.addingTimeInterval(59.95))
        #expect(rec1?.minutes == 1)

        tracker.startSession(mode: .pomodoro, label: "Focus 2", now: t0.addingTimeInterval(100))
        let rec2 = tracker.finishSession(now: t0.addingTimeInterval(100 + 1499.95))
        #expect(rec2?.minutes == 25)
    }
}

// MARK: - Thread-Safe Box for Test Captures

private final class OSAllocatedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

private extension OSAllocatedBox where T == Int {
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private extension OSAllocatedBox {
    func append<Element>(_ element: Element) where T == [Element] {
        lock.lock()
        value.append(element)
        lock.unlock()
    }
}
