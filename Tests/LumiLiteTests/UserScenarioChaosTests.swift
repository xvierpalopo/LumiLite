import AppKit
import Foundation
import Testing
@testable import LumiLiteCore

private final class ChaosHTTPTransport: SocialHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: @Sendable (URLRequest) async throws -> (Data, Int)
    private var recordedRequests: [URLRequest] = []

    init(_ handler: @escaping @Sendable (URLRequest) async throws -> (Data, Int)) {
        self.handler = handler
    }

    func setHandler(_ next: @escaping @Sendable (URLRequest) async throws -> (Data, Int)) {
        lock.lock()
        handler = next
        lock.unlock()
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let current = lock.withLock { () -> @Sendable (URLRequest) async throws -> (Data, Int) in
            recordedRequests.append(request)
            return handler
        }

        let (data, status) = try await current(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://api.seelumi.dev")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (data, response)
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        value += 1
        let current = value
        lock.unlock()
        return current
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@Suite("User Scenario & Chaos Tests")
struct UserScenarioChaosTests {

    private static func makeSession(
        accessToken: String = "access_valid",
        refreshToken: String = "refresh_v1",
        expiresIn: TimeInterval = 3600,
        userId: String = "user-1",
        email: String = "evans@ui.ac.id"
    ) -> SocialSession {
        SocialSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(expiresIn),
            userId: userId,
            email: email
        )
    }

    private static func sessionJSON(
        accessToken: String,
        refreshToken: String,
        userId: String = "user-1",
        email: String = "evans@ui.ac.id"
    ) -> Data {
        let json = """
        {
            "access_token": "\(accessToken)",
            "refresh_token": "\(refreshToken)",
            "token_type": "bearer",
            "expires_in": 3600,
            "user": { "id": "\(userId)", "email": "\(email)" }
        }
        """
        return Data(json.utf8)
    }

    // MARK: - 1. Cancellation Immunity

    @Test("Cancellation mid-request never logs user out, never wipes Keychain, and never leaks 'offline cancelled'")
    @MainActor
    func cancellationImmunityAcrossSocialAndPeople() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-chaos-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let initialSession = Self.makeSession()
        let store = InMemorySocialSessionStore(initial: initialSession)

        // Transport throws URLError(.cancelled) just like URLSession does when a SwiftUI .task is cancelled.
        let transport = ChaosHTTPTransport { _ in
            throw URLError(.cancelled)
        }

        let auth = SeeLumiAuthClient(sessionStore: store, transport: transport)
        let socialClient = SeeLumiSocialClient(transport: transport)
        let realtime = SeeLumiRealtimeClient(observeSystemNotifications: false)
        let social = SocialCoordinator(
            authClient: auth,
            socialClient: socialClient,
            realtimeClient: realtime,
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir),
            sessionRestore: .immediate
        )
        let people = PeopleCoordinator(
            social: social,
            keyStore: InMemoryE2EEKeyStore(),
            observeSystem: false
        )

        #expect(social.isSignedIn == true)

        // Simulate view .task cancellation during refreshLeaderboard, refreshAll, and refreshGroups.
        let leaderboardTask = Task { await social.refreshLeaderboard(window: .week, groupId: nil) }
        await leaderboardTask.value

        let refreshAllTask = Task { await social.refreshAll() }
        await refreshAllTask.value

        let groupsTask = Task { await people.refreshGroups() }
        await groupsTask.value

        let e2eeTask = Task { await people.bootstrapE2EE() }
        await e2eeTask.value

        // Session MUST stay signed in, Keychain/store untouched, and zero "cancelled" errors shown.
        #expect(social.isSignedIn == true)
        #expect(social.accountMode == .signedIn(userId: "user-1", email: "evans@ui.ac.id"))
        #expect(try store.load() == initialSession)
        #expect(social.errorMessage == nil)
        #expect(social.statusMessage == nil)
        #expect(people.errorText == nil)
        #expect(!(social.errorMessage ?? "").lowercased().contains("cancelled"))
        #expect(!(people.errorText ?? "").lowercased().contains("cancelled"))

        people.shutdown()
    }

    // MARK: - 2. Concurrent Token Refresh (Single-Flight)

    @Test("5 parallel validSession callers on expired token hit Supabase refresh exactly once and never logout")
    func concurrentSingleFlightTokenRefresh() async throws {
        let expiredSession = Self.makeSession(
            accessToken: "access_expired",
            refreshToken: "refresh_v1",
            expiresIn: -30
        )
        let store = InMemorySocialSessionStore(initial: expiredSession)
        let refreshCalls = AtomicCounter()

        // Mock Supabase rotating refresh token: refresh_v1 is valid ONLY once; any 2nd call returns 400 invalid_grant.
        let transport = ChaosHTTPTransport { req in
            let urlStr = req.url?.absoluteString ?? ""
            if urlStr.contains("grant_type=refresh_token") {
                let n = refreshCalls.increment()
                try await Task.sleep(nanoseconds: 80_000_000)
                if n == 1 {
                    return (Self.sessionJSON(accessToken: "access_v2", refreshToken: "refresh_v2"), 200)
                } else {
                    let err = #"{"error":"invalid_grant","error_description":"Invalid Refresh Token: Already Used"}"#
                    return (Data(err.utf8), 400)
                }
            }
            return (Data("[]".utf8), 200)
        }

        let auth = SeeLumiAuthClient(sessionStore: store, transport: transport)

        let results = try await withThrowingTaskGroup(of: SocialSession.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    try await auth.validSession()
                }
            }
            var sessions: [SocialSession] = []
            for try await s in group {
                sessions.append(s)
            }
            return sessions
        }

        #expect(refreshCalls.count == 1)
        #expect(results.count == 5)
        #expect(results.allSatisfy { $0.accessToken == "access_v2" && $0.refreshToken == "refresh_v2" })
        let saved = try store.load()
        #expect(saved?.accessToken == "access_v2")
        #expect(saved?.refreshToken == "refresh_v2")
    }

    @Test("Cancelling caller 1 mid-refresh does not abort single-flight refresh for other callers or lose rotated token")
    func cancelledCallerDoesNotAbortSingleFlightRefresh() async throws {
        let expiredSession = Self.makeSession(
            accessToken: "access_expired",
            refreshToken: "refresh_v1",
            expiresIn: -30
        )
        let store = InMemorySocialSessionStore(initial: expiredSession)
        let refreshCalls = AtomicCounter()

        let transport = ChaosHTTPTransport { req in
            if req.url?.absoluteString.contains("grant_type=refresh_token") == true {
                _ = refreshCalls.increment()
                try await Task.sleep(nanoseconds: 100_000_000)
                return (Self.sessionJSON(accessToken: "access_v2", refreshToken: "refresh_v2"), 200)
            }
            return (Data("[]".utf8), 200)
        }

        let auth = SeeLumiAuthClient(sessionStore: store, transport: transport)

        let caller1 = Task { try await auth.validSession() }
        let caller2 = Task { try await auth.validSession() }

        // Cancel caller 1 immediately (simulating SwiftUI view .task cancelled when switching tabs).
        try await Task.sleep(nanoseconds: 20_000_000)
        caller1.cancel()

        // Caller 2 must still receive the refreshed session and Keychain must have refresh_v2.
        let session2 = try await caller2.value
        #expect(session2.accessToken == "access_v2")
        #expect(refreshCalls.count == 1)
        #expect(try store.load()?.refreshToken == "refresh_v2")

        // Caller 1 throws CancellationError (not unauthorized / not offline).
        do {
            _ = try await caller1.value
        } catch {
            #expect(SocialError.isCancellation(error) == true)
        }
    }

    // MARK: - 3. Transient Network Failure

    @Test("Transient 500, timeout, and offline errors while signed in never auto-logout and clear on next success")
    @MainActor
    func transientNetworkFailuresPreserveSignedInSession() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-chaos-transient-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let initialSession = Self.makeSession()
        let store = InMemorySocialSessionStore(initial: initialSession)
        let transport = ChaosHTTPTransport { _ in
            return (Data(#"{"message":"Internal Server Error"}"#.utf8), 500)
        }

        let auth = SeeLumiAuthClient(sessionStore: store, transport: transport)
        let social = SocialCoordinator(
            authClient: auth,
            socialClient: SeeLumiSocialClient(transport: transport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir),
            sessionRestore: .immediate
        )

        #expect(social.isSignedIn == true)

        // 1. HTTP 500
        await social.refreshAll()
        #expect(social.isSignedIn == true)
        #expect(try store.load() == initialSession)

        // 2. Timeout
        transport.setHandler { _ in throw URLError(.timedOut) }
        await social.refreshLeaderboard(window: .week, groupId: nil)
        #expect(social.isSignedIn == true)
        #expect(try store.load() == initialSession)

        // 3. No internet
        transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        await social.refreshAll()
        #expect(social.isSignedIn == true)
        #expect(social.errorMessage != nil)
        #expect(try store.load() == initialSession)

        // 4. Recovery: next successful request clears errorMessage automatically
        transport.setHandler { _ in return (Data("[]".utf8), 200) }
        await social.refreshLeaderboard(window: .week, groupId: nil)
        #expect(social.isSignedIn == true)
        #expect(social.errorMessage == nil)
    }

    // MARK: - 4. Rapid Tab Switching & State Preservation

    @Test("Rapid 20x tab switching with repeated cancellations preserves state and prevents stale race overwrites")
    @MainActor
    func rapidTabSwitchingChaosPreservesState() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-chaos-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let initialSession = Self.makeSession()
        let store = InMemorySocialSessionStore(initial: initialSession)
        let callIndex = AtomicCounter()

        let transport = ChaosHTTPTransport { req in
            let idx = callIndex.increment()
            // Alternate between fast cancellation, slow response, and normal response.
            if idx % 3 == 0 {
                throw URLError(.cancelled)
            }
            if req.url?.path.contains("study_days") == true {
                let today = SocialDateCodec.dayKey(for: Date())
                let json = #"[{"user_id":"user-1","day":"\#(today)","minutes":45}]"#
                return (Data(json.utf8), 200)
            }
            return (Data("[]".utf8), 200)
        }

        let auth = SeeLumiAuthClient(sessionStore: store, transport: transport)
        let social = SocialCoordinator(
            authClient: auth,
            socialClient: SeeLumiSocialClient(transport: transport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir),
            sessionRestore: .immediate
        )
        let people = PeopleCoordinator(
            social: social,
            keyStore: InMemoryE2EEKeyStore(),
            observeSystem: false
        )

        let windows: [LeaderboardWindow] = [.day, .week, .month]
        for i in 0..<20 {
            let w = windows[i % windows.count]
            let t1 = Task { await social.refreshLeaderboard(window: w, groupId: nil) }
            let t2 = Task { await people.refreshGroups() }
            if i % 2 == 0 {
                t1.cancel()
                t2.cancel()
            }
            await t1.value
            await t2.value
        }

        // Final clean load on .month must settle cleanly with zero leaked errors.
        transport.setHandler { req in
            if req.url?.path.contains("study_days") == true {
                let today = SocialDateCodec.dayKey(for: Date())
                let json = #"[{"user_id":"user-1","day":"\#(today)","minutes":90}]"#
                return (Data(json.utf8), 200)
            }
            return (Data("[]".utf8), 200)
        }
        await social.refreshLeaderboard(window: .month, groupId: nil)

        #expect(social.isSignedIn == true)
        #expect(social.selectedLeaderboardWindow == .month)
        #expect(social.errorMessage == nil)
        #expect(people.errorText == nil)
        #expect(social.leaderboard.first?.minutes == 90)

        people.shutdown()
    }

    // MARK: - 5. Settings Sidebar Layout Guard

    @Test("Settings sidebar width fits Appearance and all 5 EN/ID categories cleanly without mid-word wrapping")
    func settingsSidebarLayoutGuard() {
        let categories = SettingsCatalog.categories
        #expect(categories.count == 5)

        // Expected EN and ID labels
        let enTitles = categories.map { $0.title(isID: false) }
        let idTitles = categories.map { $0.title(isID: true) }
        #expect(enTitles == ["General", "Appearance", "Sound and calls", "Pages", "Privacy"])
        #expect(idTitles == ["Umum", "Tampilan", "Suara dan panggilan", "Halaman", "Privasi"])

        // Sidebar layout math: total width - horizontal padding (6*2) - icon (18) - spacing (6) = available text width.
        let sidebarWidth = SettingsCatalog.recommendedSidebarWidth
        #expect(sidebarWidth >= 124)
        let availableTextWidth = sidebarWidth - 36.0
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]

        // "Appearance" and all single-word category titles in EN & ID must fit at 100% scale with room to spare.
        let appearanceWidth = ("Appearance" as NSString).size(withAttributes: attrs).width
        #expect(appearanceWidth <= availableTextWidth, "Appearance (\(appearanceWidth)pt) must fit inside \(availableTextWidth)pt")

        for title in enTitles {
            let w = (title as NSString).size(withAttributes: attrs).width
            #expect(w <= availableTextWidth, "EN category '\(title)' (\(w)pt) exceeds sidebar text width \(availableTextWidth)pt")
        }

        // All ID labels must fit within minimumScaleFactor (0.82) on a single line.
        let scaledCapacity = availableTextWidth / 0.82
        for title in idTitles {
            let w = (title as NSString).size(withAttributes: attrs).width
            #expect(w <= scaledCapacity, "ID category '\(title)' (\(w)pt) exceeds scaled single-line capacity \(scaledCapacity)pt")
        }
    }
}
