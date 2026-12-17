import Darwin
import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Test Doubles

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.withLock { value } }
    func set(_ newValue: T) { lock.withLock { value = newValue } }
    func mutate(_ body: (inout T) -> Void) { lock.withLock { body(&value) } }
}

private final class StubTransport: SocialHTTPTransport, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) -> (Data, Int)
    let requests = LockedBox<[URLRequest]>([])

    init(_ handler: @escaping @Sendable (URLRequest) -> (Data, Int)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.mutate { $0.append(request) }
        let (data, status) = handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }
}

private final class RecordingSocket: RealtimeWebSocketTask, @unchecked Sendable {
    let sent = LockedBox<[String]>([])
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    func resume() {}
    func sendText(_ text: String) async throws { sent.mutate { $0.append(text) } }
    func receiveText() async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            lock.withLock { continuation = cont }
        }
    }
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let cont = lock.withLock { () -> CheckedContinuation<String, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(throwing: CancellationError())
    }
}

/// Listening BSD socket on 127.0.0.1 with a kernel-assigned port (stands in for "Lumi.app owns 53682").
private struct HeldPort {
    let fd: Int32
    let port: UInt16

    static func open(listen shouldListen: Bool) -> HeldPort {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = in_addr_t(UInt32(0x7F00_0001).bigEndian)
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if shouldListen { _ = Darwin.listen(fd, 1) }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        return HeldPort(fd: fd, port: UInt16(bigEndian: bound.sin_port))
    }

    func close() { _ = Darwin.close(fd) }
}

private func freeLoopbackPort() -> UInt16 {
    let held = HeldPort.open(listen: false)
    defer { held.close() }
    return held.port
}

private func waitUntil(_ condition: () -> Bool, attempts: Int = 80) async throws {
    for _ in 0..<attempts where !condition() {
        try await Task.sleep(nanoseconds: 25_000_000)
    }
}

// MARK: - Suite

@Suite("SocialAuthRealtimeTests")
@MainActor
struct SocialAuthRealtimeTests {

    // MARK: OAuth URL / PKCE

    @Test("authorize URL sends exactly redirect_to=http://127.0.0.1:53682 with PKCE and no state")
    func authorizeURLMatchesLumi() throws {
        let client = SeeLumiAuthClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_publishable_test"),
            sessionStore: InMemorySocialSessionStore()
        )
        let pkce = PKCEParameters(codeVerifier: "v", codeChallenge: "abc-_123")
        let url = client.buildGoogleOAuthURL(
            redirectURI: LoopbackOAuthCallbackServer.redirectURL.absoluteString,
            pkce: pkce
        )
        #expect(url.absoluteString ==
            "https://api.seelumi.dev/auth/v1/authorize?provider=google&redirect_to=http%3A%2F%2F127.0.0.1%3A53682&code_challenge=abc-_123&code_challenge_method=s256")
        let decoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "redirect_to" })?.value
        #expect(decoded == "http://127.0.0.1:53682")
        #expect(LoopbackOAuthCallbackServer.preferredPort == 53682)
        #expect(LoopbackOAuthCallbackServer.defaultTimeout == 300)
    }

    @Test("callback accepts GoTrue's ?code= without client state, surfaces error_description, ignores junk")
    func callbackParsing() {
        #expect(LoopbackOAuthCallbackServer.parseCallbackRequest(
            "GET /?code=auth_code_1 HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n"
        ) == .finish(.success(.pkceCode("auth_code_1"))))

        let denied = LoopbackOAuthCallbackServer.parseCallbackRequest(
            "GET /?error=access_denied&error_description=User+denied HTTP/1.1\r\n\r\n"
        )
        #expect(denied == .finish(.failure(.oauthFailed("User denied"))))

        // No code in query → fragment bridge (tokens may be in #hash), never an early failure.
        #expect(LoopbackOAuthCallbackServer.parseCallbackRequest("GET / HTTP/1.1\r\n\r\n") == .serveFragmentBridge)
        #expect(LoopbackOAuthCallbackServer.parseCallbackRequest("PUT /?code=x HTTP/1.1\r\n\r\n") == .ignore(statusCode: 400))
    }

    // MARK: Loopback port handling

    @Test("port probe reports EADDRINUSE while another process listens, nil once free")
    func portProbe() {
        let held = HeldPort.open(listen: true)
        #expect(LoopbackOAuthCallbackServer.probeLoopbackPort(held.port) == EADDRINUSE)
        held.close()
        #expect(LoopbackOAuthCallbackServer.probeLoopbackPort(held.port) == nil)
    }

    @Test("busy port fails fast with oauthPortInUse (no random-port fallback)")
    func busyPortFailsFast() async {
        let held = HeldPort.open(listen: true)
        defer { held.close() }
        let server = LoopbackOAuthCallbackServer(port: held.port)
        let listened = LockedBox(false)
        await #expect(throws: SocialError.oauthPortInUse(held.port)) {
            _ = try await server.awaitCallback(timeout: 5) { _ in listened.set(true) }
        }
        #expect(listened.get() == false)
    }

    @Test("real loopback: receives code, holds the tab until exchange, serves success page, frees the port")
    func loopbackEndToEnd() async throws {
        let port = freeLoopbackPort()
        let server = LoopbackOAuthCallbackServer(port: port)
        let pageBox = LockedBox<String?>(nil)
        let redirectBox = LockedBox<URL?>(nil)

        let payload = try await server.awaitCallback(timeout: 10) { redirect in
            redirectBox.set(redirect)
            Task.detached {
                let url = URL(string: "\(redirect.absoluteString)/?code=live_code_7")!
                if let (data, _) = try? await URLSession.shared.data(from: url) {
                    pageBox.set(String(data: data, encoding: .utf8))
                }
            }
        }
        #expect(payload == .pkceCode("live_code_7"))
        #expect(redirectBox.get()?.absoluteString == "http://127.0.0.1:\(port)")

        // Tab still waiting: nothing served before the token exchange finishes.
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(pageBox.get() == nil)

        server.completeCallback(success: true, message: nil)
        try await waitUntil { pageBox.get() != nil }
        #expect(pageBox.get()?.contains("Login berhasil") == true)

        try await waitUntil { LoopbackOAuthCallbackServer.probeLoopbackPort(port) == nil }
        #expect(LoopbackOAuthCallbackServer.probeLoopbackPort(port) == nil)
    }

    @Test("Cancel closes the listener immediately; timeout reports oauthTimedOut")
    func cancelAndTimeout() async throws {
        let port = freeLoopbackPort()
        let server = LoopbackOAuthCallbackServer(port: port)
        let listening = LockedBox(false)
        let task = Task {
            try await server.awaitCallback(timeout: 60) { _ in listening.set(true) }
        }
        try await waitUntil { listening.get() }
        #expect(LoopbackOAuthCallbackServer.probeLoopbackPort(port) == EADDRINUSE)
        task.cancel()
        await #expect(throws: SocialError.oauthCancelled) { _ = try await task.value }
        try await waitUntil { LoopbackOAuthCallbackServer.probeLoopbackPort(port) == nil }
        #expect(LoopbackOAuthCallbackServer.probeLoopbackPort(port) == nil)

        // Retry on the same port right away works (SO_REUSEADDR), then times out cleanly.
        await #expect(throws: SocialError.oauthTimedOut) {
            _ = try await server.awaitCallback(timeout: 1) { _ in }
        }
    }

    // MARK: Profile onboarding gate

    @Test("username rules match Lumi (3–20 letters, numbers or _)")
    func usernameRules() {
        #expect(SocialCoordinator.usernameProblem("ab") != nil)
        #expect(SocialCoordinator.usernameProblem("a_very_long_username_21") != nil)
        #expect(SocialCoordinator.usernameProblem("bad name") != nil)
        #expect(SocialCoordinator.usernameProblem("evans.k") != nil)
        #expect(SocialCoordinator.usernameProblem("evans_k99") == nil)
        #expect(SocialCoordinator.profileSaveMessage(for: .serverError(statusCode: 409, code: "23505", message: "dup"))
            .contains("taken"))
    }

    @Test("new Google account without profile is gated, saveProfile upserts and unlocks friends")
    func profileOnboardingGate() async throws {
        let saved = LockedBox(false)
        let transport = StubTransport { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/rest/v1/profiles") {
                if req.httpMethod == "POST" {
                    saved.set(true)
                    return (Data(#"[{"id":"uid-new","username":"evans_k","display_name":"Evans"}]"#.utf8), 201)
                }
                return (Data((saved.get() ? #"[{"id":"uid-new","username":"evans_k","display_name":"Evans"}]"# : "[]").utf8), 200)
            }
            return (Data("[]".utf8), 200)
        }
        let session = SocialSession(
            accessToken: "acc", refreshToken: "ref",
            expiresAt: Date().addingTimeInterval(3600), userId: "uid-new", email: "new@gmail.com"
        )
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-onb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let coordinator = SocialCoordinator(
            authClient: SeeLumiAuthClient(sessionStore: InMemorySocialSessionStore(initial: session), transport: transport),
            socialClient: SeeLumiSocialClient(transport: transport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir)
        )
        #expect(coordinator.profileStatus == .unknown)
        #expect(coordinator.needsProfileSetup == false)

        await coordinator.refreshAll()
        #expect(coordinator.needsProfileSetup == true)

        // Invalid input never reaches the server.
        #expect(await coordinator.saveProfile(username: "x", displayName: "") == false)
        #expect(saved.get() == false)

        #expect(await coordinator.saveProfile(username: "evans_k", displayName: "Evans") == true)
        #expect(coordinator.needsProfileSetup == false)
        #expect(coordinator.currentProfile?.username == "evans_k")

        let upsert = try #require(transport.requests.get().first { $0.httpMethod == "POST" })
        #expect(upsert.url?.query?.contains("on_conflict=id") == true)
        #expect(upsert.value(forHTTPHeaderField: "Prefer")?.contains("merge-duplicates") == true)
        let body = String(data: upsert.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("\"username\":\"evans_k\""))
        #expect(body.contains("\"id\":\"uid-new\""))
    }

    // MARK: Realtime join config & Live state

    @Test("phx_join carries realtime-js config: postgres_changes per channel and presence key = user id")
    func joinPayloadConfig() throws {
        let social = PhoenixFrame.joinPayload(topic: "realtime:social-u1", userId: "u1", accessToken: "tok")
        #expect(social["access_token"] == .string("tok"))
        let socialConfig = try #require(social["config"]?.objectValue)
        #expect(socialConfig["private"] == .bool(false))
        #expect(socialConfig["broadcast"] == .object(["ack": .bool(false), "self": .bool(false)]))
        let tables = socialConfig["postgres_changes"]?.arrayValue?.compactMap { $0.objectValue }
            .map { "\($0["event"]?.stringValue ?? ""):\($0["table"]?.stringValue ?? "")" }
        #expect(tables == ["*:friendships", "*:activity", "UPDATE:profiles", "INSERT:messages", "UPDATE:messages"])

        let groups = PhoenixFrame.joinPayload(topic: "realtime:groups-u1", userId: "u1", accessToken: "tok")
        let groupTables = groups["config"]?.objectValue?["postgres_changes"]?.arrayValue?
            .compactMap { $0.objectValue?["table"]?.stringValue }
        #expect(groupTables == ["groups", "group_members", "group_messages", "group_reads"])

        let study = PhoenixFrame.joinPayload(topic: "realtime:study-g1", userId: "u1", accessToken: "tok")
        #expect(study["config"]?.objectValue?["presence"] == .object(["key": .string("u1"), "enabled": .bool(true)]))
    }

    @Test("Live only after phx_reply ok; rejected join shows Error and backs off; presence tracks after study ack")
    func liveStateAndPresence() async throws {
        let sockets = LockedBox<[RecordingSocket]>([])
        let realtime = SeeLumiRealtimeClient(
            config: SeeLumiAPIConfig(publishableKey: "sb_pub"),
            socketFactory: { _ in
                let s = RecordingSocket()
                sockets.mutate { $0.append(s) }
                return s
            },
            observeSystemNotifications: false
        )
        let session = SocialSession(
            accessToken: "tok", refreshToken: "ref",
            expiresAt: Date().addingTimeInterval(3600), userId: "u1", email: nil
        )
        func reply(_ topic: String, _ status: String, reason: String? = nil) {
            var payload: [String: SocialJSONValue] = ["status": .string(status)]
            if let reason { payload["response"] = .object(["reason": .string(reason)]) }
            realtime.handleInboundFrame(PhoenixFrame(
                topic: topic, event: "phx_reply", payload: payload, ref: realtime.pendingJoinRef(for: topic)
            ))
        }

        realtime.connect(session: session, studyGroupIds: ["g1"])
        #expect(realtime.connectionState == .connecting)
        try await waitUntil { (sockets.get().first?.sent.get().count ?? 0) >= 3 }
        let joinTexts = sockets.get()[0].sent.get().filter { $0.contains("phx_join") }
        #expect(joinTexts.count == 3)
        #expect(joinTexts.allSatisfy { $0.contains("\"config\"") && $0.contains("\"access_token\":\"tok\"") })

        // Ack for a different ref is ignored.
        realtime.handleInboundFrame(PhoenixFrame(
            topic: "realtime:social-u1", event: "phx_reply", payload: ["status": .string("ok")], ref: "999"
        ))
        #expect(realtime.connectionState == .connecting)

        reply("realtime:social-u1", "ok")
        #expect(realtime.connectionState == .connected)

        // Presence: set before the study ack → sent right after the ack.
        let presence = SocialCoordinator.studyPresencePayload(
            userId: "u1",
            activeSession: ActiveLocalStudySession(
                mode: .pomodoro, label: "Kalkulus", subject: nil, groupId: nil, together: false,
                startedAt: Date(timeIntervalSince1970: 1_800_000_000), activeSegmentStartedAt: Date(),
                accumulatedSeconds: 0, flushedMinutesToDay: 0
            ),
            shareStudy: true,
            todayMinutes: 42
        )
        realtime.updateStudyPresence(presence)
        reply("realtime:study-g1", "ok")
        try await waitUntil { sockets.get()[0].sent.get().contains { $0.contains("\"track\"") } }
        let track = try #require(sockets.get()[0].sent.get().first { $0.contains("\"track\"") })
        #expect(track.contains("realtime:study-g1"))
        #expect(track.contains("\"state\":\"studying\""))
        #expect(track.contains("\"label\":\"Kalkulus\""))
        #expect(track.contains("\"since\":1800000000000"))
        #expect(track.contains("\"todayMin\":42"))

        realtime.updateStudyPresence(nil)
        try await waitUntil { sockets.get()[0].sent.get().contains { $0.contains("\"untrack\"") } }
        #expect(sockets.get()[0].sent.get().contains { $0.contains("\"untrack\"") })

        // Server rejects a fresh join (e.g. expired JWT) → honest Error, socket closed, reconnect scheduled.
        realtime.disconnect()
        realtime.connect(session: session)
        reply("realtime:social-u1", "error", reason: "InvalidJWTToken")
        #expect(realtime.connectionState == .error("InvalidJWTToken"))
        #expect(realtime.hasActiveHeartbeatTimer == false)
        #expect(realtime.reconnectAttempt == 1)

        realtime.disconnect()
        #expect(realtime.connectionState == .disconnected)
        #expect(realtime.currentStudyPresence == nil)
        #expect(SeeLumiRealtimeClient.backoffDelay(forAttempt: 99) == 120)
    }

    @Test("presence payload honours Share study and pause state")
    func presencePayloadPrivacy() {
        let active = ActiveLocalStudySession(
            mode: .pomodoro, label: "OS", subject: nil, groupId: nil, together: false,
            startedAt: Date(), activeSegmentStartedAt: nil,
            accumulatedSeconds: 60, flushedMinutesToDay: 1
        )
        let paused = SocialCoordinator.studyPresencePayload(userId: "u", activeSession: active, shareStudy: true, todayMinutes: 5)
        #expect(paused["state"] == .string("resting"))
        #expect(paused["label"] == .string(""))

        let idle = SocialCoordinator.studyPresencePayload(userId: "u", activeSession: nil, shareStudy: true, todayMinutes: 5)
        #expect(idle["state"] == .string("here"))
        #expect(idle["todayMin"] == .int(5))

        var running = active
        running.activeSegmentStartedAt = Date()
        let hidden = SocialCoordinator.studyPresencePayload(userId: "u", activeSession: running, shareStudy: false, todayMinutes: 5)
        #expect(hidden["state"] == .string("studying"))
        #expect(hidden["label"] == .string(""))
        #expect(hidden["since"] == .int(0))
        #expect(hidden["todayMin"] == nil)
    }
}
