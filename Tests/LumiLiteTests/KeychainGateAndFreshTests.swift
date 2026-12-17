import Foundation
import Testing
@testable import LumiLiteCore

private func isolatedDefaults() -> UserDefaults {
    let name = "lumilite.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

private func tempDir(_ tag: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(tag)-\(UUID().uuidString)")
}

/// Stands in for the Keychain and counts every query that would reach `SecItemCopyMatching`.
private final class SpySessionStore: SocialSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SocialSession?
    private var _loads = 0
    var loads: Int { lock.withLock { _loads } }
    init(_ initial: SocialSession? = nil) { stored = initial }
    func save(_ session: SocialSession) throws { lock.withLock { stored = session } }
    func load() throws -> SocialSession? { lock.withLock { _loads += 1; return stored } }
    func delete() throws { lock.withLock { stored = nil } }
}

private final class SpyScheduleStore: ScheduleCredentialStore, @unchecked Sendable {
    private var items: [String: Data] = [:]
    private(set) var loads = 0
    func save(_ data: Data, service: String, account: String) throws { items[service + account] = data }
    func load(service: String, account: String) throws -> Data? { loads += 1; return items[service + account] }
    func delete(service: String, account: String) throws { items[service + account] = nil }
}

private let session = SocialSession(accessToken: "tok", refreshToken: "ref", expiresAt: Date().addingTimeInterval(3600), userId: "me-1", email: "me@ui.ac.id")

@Suite("Keychain presence gate")
struct KeychainGateTests {
    @Test func newUserProbesOnceThenNeverAgain() throws {
        let spy = SpySessionStore()
        let flags = KeychainPresenceFlags(defaults: isolatedDefaults())
        let gated = GatedSocialSessionStore(base: spy, flags: flags)
        #expect(flags.state(KeychainPresenceFlags.socialSessionKey) == .unknown)
        #expect(try gated.load() == nil)
        #expect(spy.loads == 1)
        #expect(flags.state(KeychainPresenceFlags.socialSessionKey) == .absent)
        for _ in 0..<3 { #expect(try gated.load() == nil) }
        #expect(spy.loads == 1, "no further Keychain query once known absent")
    }

    @Test func signedOutUserNeverQueriesKeychain() throws {
        let spy = SpySessionStore()
        let defaults = isolatedDefaults()
        let gated = GatedSocialSessionStore(base: spy, flags: KeychainPresenceFlags(defaults: defaults))
        try gated.save(session)
        #expect(try gated.load()?.userId == "me-1")
        #expect(spy.loads == 1)
        try gated.delete()  // logout
        #expect(defaults.object(forKey: KeychainPresenceFlags.socialSessionKey) as? Bool == false)
        #expect(try gated.load() == nil)
        #expect(spy.loads == 1, "logged-out launch skips the Keychain")
    }

    @Test func existingUserWithoutFlagIsMigratedByOneRead() throws {
        let spy = SpySessionStore(session)
        let flags = KeychainPresenceFlags(defaults: isolatedDefaults())
        let gated = GatedSocialSessionStore(base: spy, flags: flags)
        #expect(try gated.load()?.userId == "me-1")
        #expect(flags.state(KeychainPresenceFlags.socialSessionKey) == .present)
    }

    @Test func authSignOutClearsFlag() async throws {
        let spy = SpySessionStore(session)
        let flags = KeychainPresenceFlags(defaults: isolatedDefaults())
        let auth = SeeLumiAuthClient(sessionStore: GatedSocialSessionStore(base: spy, flags: flags), transport: OfflineGateTransport())
        await auth.signOut()
        let before = spy.loads
        #expect(auth.loadStoredSession() == nil)
        #expect(spy.loads == before)
        #expect(flags.state(KeychainPresenceFlags.socialSessionKey) == .absent)
    }

    @Test @MainActor func backgroundRestoreSkipsKeychainForSignedOutAndRestoresSignedIn() async throws {
        // Signed out (flag false): init and restore never touch the store.
        let outSpy = SpySessionStore()
        let outFlags = KeychainPresenceFlags(defaults: isolatedDefaults())
        outFlags.set(KeychainPresenceFlags.socialSessionKey, present: false)
        let out = makeCoordinator(store: GatedSocialSessionStore(base: outSpy, flags: outFlags))
        #expect(out.isSignedIn == false)
        await out.waitForSessionRestore()
        #expect(out.isSignedIn == false)
        #expect(outSpy.loads == 0)

        // Signed in: init returns before reading; the session arrives after the background read.
        let inSpy = SpySessionStore(session)
        let inFlags = KeychainPresenceFlags(defaults: isolatedDefaults())
        inFlags.set(KeychainPresenceFlags.socialSessionKey, present: true)
        let signedIn = makeCoordinator(store: GatedSocialSessionStore(base: inSpy, flags: inFlags))
        await signedIn.waitForSessionRestore()
        #expect(signedIn.currentUserId == "me-1")
        #expect(inSpy.loads == 1)
    }

    @MainActor
    private func makeCoordinator(store: SocialSessionStore) -> SocialCoordinator {
        let t = OfflineGateTransport()
        return SocialCoordinator(
            authClient: SeeLumiAuthClient(sessionStore: store, transport: t),
            socialClient: SeeLumiSocialClient(transport: t),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: tempDir("gate")),
            sessionRestore: .background
        )
    }

    @Test func e2eeAndCampusStoresAreGatedToo() throws {
        let defaults = isolatedDefaults()
        let flags = KeychainPresenceFlags(defaults: defaults)
        let keys = GatedE2EEKeyStore(base: InMemoryE2EEKeyStore(), flags: flags)
        try keys.save(E2EECrypto.generateIdentity(), userId: "u1")
        #expect(flags.state(KeychainPresenceFlags.e2eeKey(userId: "u1")) == .present)
        try keys.deleteAll()  // Disconnect everything
        #expect(flags.state(KeychainPresenceFlags.e2eeKey(userId: "u1")) == .absent)
        #expect(try keys.load(userId: "u1") == nil)

        let spy = SpyScheduleStore()
        let campus = GatedScheduleCredentialStore(base: spy, flags: flags)
        #expect(try campus.load(service: "s", account: "a") == nil)
        #expect(try campus.load(service: "s", account: "a") == nil)
        #expect(spy.loads == 1)
        try campus.save(Data([1]), service: "s", account: "a")
        #expect(try campus.load(service: "s", account: "a") == Data([1]))
        try campus.delete(service: "s", account: "a")
        #expect(try campus.load(service: "s", account: "a") == nil)
        #expect(spy.loads == 2)
    }
}

private struct OfflineGateTransport: SocialHTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

@Suite("Campus fresh: SIBANGKU Exams")
@MainActor
struct CampusFreshTests {
    private func seat(_ title: String, room: String = "2.2301", day: Double = 0) -> SibangkuExamSeat {
        let start = Date(timeIntervalSince1970: 1_800_000_000 + day * 86_400)
        return SibangkuExamSeat(title: title, course: title, seat: "A12", room: room, start: start, end: start.addingTimeInterval(7200), isTimed: true)
    }

    @Test func trackerFreshSeenChanged() {
        let tracker = CampusFreshTracker(defaults: isolatedDefaults())
        #expect(tracker.isExamsFresh(nil) == false)
        #expect(tracker.isExamsFresh(SibangkuSnapshot(seats: [], checkedAt: Date())) == false)

        let first = SibangkuSnapshot(seats: [seat("UTS Basdat"), seat("UTS SDA", day: 1)], checkedAt: Date())
        #expect(tracker.isExamsFresh(first))
        tracker.markExamsSeen(first)
        #expect(tracker.isExamsFresh(first) == false)

        // Same schedule re-synced later, in another order: still seen.
        let resync = SibangkuSnapshot(seats: first.seats.reversed(), checkedAt: Date().addingTimeInterval(3600))
        #expect(tracker.isExamsFresh(resync) == false)

        // Room moved: fresh again.
        let moved = SibangkuSnapshot(seats: [seat("UTS Basdat", room: "3.3111"), seat("UTS SDA", day: 1)], checkedAt: Date())
        #expect(tracker.isExamsFresh(moved))
    }

    @Test func hubStoreFlagFollowsIngestAndSeen() {
        let defaults = isolatedDefaults()
        let hub = CampusHubStore(
            campus: .ui,
            customizationDirectory: tempDir("fresh-cust"),
            extrasCache: CampusExtrasOfflineCache(directoryURL: tempDir("fresh-extras")),
            sibangkuCache: SibangkuOfflineCache(directoryURL: tempDir("fresh-sib")),
            freshTracker: CampusFreshTracker(defaults: defaults)
        )
        #expect(hub.isExamsFresh == false)

        let snap = SibangkuSnapshot(seats: [seat("UAS Basdat")], checkedAt: Date())
        hub.ingestSibangku(snap)
        #expect(hub.isExamsFresh)
        hub.markExamsSeen()
        #expect(hub.isExamsFresh == false)

        hub.ingestSibangku(SibangkuSnapshot(seats: snap.seats, checkedAt: Date().addingTimeInterval(60)))
        #expect(hub.isExamsFresh == false)

        hub.ingestSibangku(SibangkuSnapshot(seats: snap.seats + [seat("UAS SDA", day: 2)], checkedAt: Date()))
        #expect(hub.isExamsFresh)

        hub.clearSyncedData()
        #expect(hub.isExamsFresh == false)
    }
}
