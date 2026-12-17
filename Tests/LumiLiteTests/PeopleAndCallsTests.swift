import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Fakes

@MainActor
private final class FakeTransport: CallSignalTransport {
    var joined: Set<String> = []
    var sent: [(sub: String, event: String, payload: [String: SocialJSONValue])] = []
    var tracked: [String: [String: SocialJSONValue]] = [:]
    var joinOK = true

    func joinChannel(_ sub: String) { joined.insert(sub) }
    func leaveChannel(_ sub: String) { joined.remove(sub) }
    func waitUntilJoined(_ sub: String, timeout: TimeInterval) async -> Bool { joinOK && joined.contains(sub) }
    func sendBroadcast(_ sub: String, event: String, payload: [String: SocialJSONValue]) async throws {
        sent.append((sub, event, payload))
    }
    func trackChannelPresence(_ sub: String, payload: [String: SocialJSONValue]) { tracked[sub] = payload }
    func events(_ sub: String) -> [String] { sent.filter { $0.sub == sub }.map(\.event) }
}

@MainActor
private final class FakeEngine: VoiceMediaEngine {
    var onEvent: ((VoiceEngineEvent) -> Void)?
    var isActive = false
    var tornDown = false
    var peers: Set<String> = []
    var muted = false
    var deafened = false
    var micError: Error?

    func startMicrophone(microphoneId: String?, speakerId: String?) async throws {
        if let micError { throw micError }
        isActive = true
    }
    func createOffer(peer: String) async throws -> SocialJSONValue { peers.insert(peer); return .object(["type": .string("offer"), "sdp": .string("v=0")]) }
    func acceptOffer(peer: String, sdp: SocialJSONValue) async throws -> SocialJSONValue { peers.insert(peer); return .object(["type": .string("answer"), "sdp": .string("v=0")]) }
    func setAnswer(peer: String, sdp: SocialJSONValue) async throws {}
    func addIceCandidate(peer: String, candidate: SocialJSONValue) async {}
    func closePeer(_ peer: String) { peers.remove(peer) }
    func setMuted(_ muted: Bool, deafened: Bool) { self.muted = muted; self.deafened = deafened }
    func teardown() { tornDown = true; isActive = false; peers.removeAll() }
}

private struct Mic: MicrophoneAuthorizer {
    let ok: Bool
    func requestAccess() async -> Bool { ok }
}

private struct MicDenied: LocalizedError { var errorDescription: String? { "NotAllowedError: denied" } }

/// Polls a main-actor condition (timers under parallel test load can run late).
@MainActor
private func waitFor(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while !condition() && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
}

@MainActor
private func settle() async {
    for _ in 0..<20 { await Task.yield() }
    try? await Task.sleep(nanoseconds: 20_000_000)
}

// MARK: - Username / invite / poller

@Suite("People helpers")
@MainActor
struct PeopleHelperTests {
    @Test func usernameCheckIsDebouncedAndOnlyLastQueryCounts() async throws {
        let calls = LockedList()
        let checker = UsernameAvailabilityChecker(debounce: 0.05) { name in
            calls.append(name)
            return name == "taken_name"
        }
        checker.update("ta", currentUsername: nil)
        #expect(checker.state == .invalid("Username needs at least 3 characters."))
        checker.update("tak", currentUsername: nil)
        checker.update("taken", currentUsername: nil)
        checker.update("taken_name", currentUsername: nil)
        #expect(checker.state == .checking)
        await waitFor { checker.state != .checking }
        #expect(checker.state == .taken)
        #expect(calls.items == ["taken_name"])

        checker.update("free_one", currentUsername: nil)
        await waitFor { checker.state != .checking }
        #expect(checker.state == .available)
        #expect(checker.state.allowsSave)
    }

    @Test func usernameCheckValidatesFormatAndOwnHandle() {
        let checker = UsernameAvailabilityChecker(debounce: 0.05) { _ in false }
        checker.update("bad name!", currentUsername: nil)
        #expect(checker.state == .invalid("Use only letters, numbers or _."))
        checker.update("abcdefghijklmnopqrstu", currentUsername: nil)
        #expect(checker.state == .invalid("Username can be at most 20 characters."))
        checker.update("Evans_K", currentUsername: "evans_k")
        #expect(checker.state == .unchanged)
        checker.update("", currentUsername: nil)
        #expect(checker.state == .idle)
        #expect(!UsernameAvailability.taken.allowsSave)
    }

    @Test func inviteCodeParsingMatchesLumi() {
        #expect(InviteCodeParser.code(from: "  ab12cd ") == "AB12CD")
        #expect(InviteCodeParser.code(from: "dynamicisland://join/xy9z77/") == "XY9Z77")
        #expect(InviteCodeParser.code(from: "https://seelumi.dev/join?code=q1w2e3#") == "Q1W2E3")
        #expect(InviteCodeParser.problem(for: "   ") == "Enter an invite code or link")
        #expect(InviteCodeParser.problem(for: "a b") != nil)
        #expect(InviteCodeParser.problem(for: "dynamicisland://join/ABCD12") == nil)
    }

    @Test func fallbackPollerStopsOnSleepAndLogoutAndResetsOnRealtime() async throws {
        var fired = 0
        let poller = FriendsRefreshPoller { fired += 1 }
        #expect(!poller.isRunning)
        poller.start()
        #expect(poller.isRunning)
        let firstFire = try #require(poller.nextFireDate)
        #expect(abs(firstFire.timeIntervalSinceNow - 60) < 2)

        try await Task.sleep(nanoseconds: 50_000_000)
        poller.noteRealtimeActivity()
        let reset = try #require(poller.nextFireDate)
        #expect(reset > firstFire)

        poller.systemWillSleep()
        #expect(!poller.isRunning)
        poller.fireNow()
        #expect(fired == 0) // asleep: no network refresh
        poller.systemDidWake()
        #expect(poller.isRunning)
        poller.fireNow()
        #expect(fired == 1)

        poller.stop() // sign-out
        #expect(!poller.isRunning)
        poller.systemDidWake()
        #expect(!poller.isRunning)
        poller.fireNow()
        #expect(fired == 1)
    }
}

final class LockedList: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ v: String) { lock.withLock { values.append(v) } }
    var items: [String] { lock.withLock { values } }
}

// MARK: - Calls

@Suite("Voice calls")
@MainActor
struct VoiceCallTests {
    private func makeManager(mic: Bool = true, engines: Box<[FakeEngine]> = Box([]), ring: TimeInterval = 30) -> (CallManager, FakeTransport) {
        let transport = FakeTransport()
        let manager = CallManager(transport: transport, microphone: Mic(ok: mic), ringTimeout: ring, errorLinger: 0.05) {
            let e = FakeEngine()
            engines.value.append(e)
            return e
        }
        manager.isFriend = { $0 == "bob" }
        manager.groupMembers = { _ in ["alice", "bob", "carol"] }
        manager.activate(userId: "alice")
        return (manager, transport)
    }

    @Test func outgoingCallFullHandshakeAndHangupCleanup() async {
        let engines = Box<[FakeEngine]>([])
        let (m, t) = makeManager(engines: engines)
        #expect(t.joined.contains("call-alice"))

        await m.startCall(to: "bob")
        #expect(m.call.phase == .calling)
        #expect(t.events("call-bob") == ["invite"])
        #expect(t.sent.last?.payload["from"] == .string("alice"))
        #expect(m.hasLiveAudio)

        m.handleBroadcast(sub: "call-alice", event: "accept", payload: ["from": .string("bob")])
        await settle()
        #expect(m.call.phase == .connecting)
        #expect(t.events("call-bob") == ["invite", "offer"])

        engines.value[0].onEvent?(.ice(peer: "bob", candidate: .object(["candidate": .string("c")])))
        await settle()
        #expect(t.events("call-bob").last == "ice")

        engines.value[0].onEvent?(.connectionState(peer: "bob", state: "connected"))
        #expect(m.call.phase == .active)
        #expect(m.call.since != nil)

        m.toggleMute()
        #expect(engines.value[0].muted)

        m.hangUp()
        await settle()
        #expect(t.events("call-bob").last == "hangup")
        #expect(m.call.phase == .idle)
        #expect(engines.value[0].tornDown)
        #expect(!m.hasLiveAudio)
        #expect(!m.hasPendingTimers)
        await waitFor { !t.joined.contains("call-bob") }
        #expect(!t.joined.contains("call-bob"))
    }

    @Test func incomingCallAcceptAnswersOffer() async {
        let engines = Box<[FakeEngine]>([])
        let (m, t) = makeManager(engines: engines)
        var rang: [String?] = []
        m.onRinging = { rang.append($0) }
        m.handleBroadcast(sub: "call-alice", event: "invite", payload: ["from": .string("bob")])
        #expect(m.call.phase == .incoming)
        #expect(rang == ["bob"])
        #expect(!m.hasLiveAudio) // no mic until accepted

        await m.acceptCall()
        #expect(rang == ["bob", nil])
        #expect(m.call.phase == .connecting)
        #expect(t.events("call-bob") == ["accept"])
        m.handleBroadcast(sub: "call-alice", event: "offer", payload: ["from": .string("bob"), "sdp": .object(["type": .string("offer")])])
        await settle()
        #expect(t.events("call-bob") == ["accept", "answer"])
        m.handleBroadcast(sub: "call-alice", event: "hangup", payload: ["from": .string("bob")])
        #expect(m.call.phase == .idle)
        #expect(engines.value[0].tornDown)
    }

    @Test func busyStrangerAndMissedCall() async throws {
        let (m, t) = makeManager(ring: 0.05)
        m.handleBroadcast(sub: "call-alice", event: "invite", payload: ["from": .string("stranger")])
        #expect(m.call.phase == .idle) // not a friend: ignored

        m.handleBroadcast(sub: "call-alice", event: "invite", payload: ["from": .string("bob")])
        await waitFor { m.call.phase == .idle && !m.hasPendingTimers }
        #expect(m.call.phase == .idle)
        #expect(m.call.error == "Missed call" || m.call.error == nil)

        // Use a normal ring timeout for the busy + decline assertions so heavy parallel test load cannot expire the ring timer mid-test.
        let (m2, t2) = makeManager(ring: 5)
        await m2.startCall(to: "bob")
        m2.handleBroadcast(sub: "call-alice", event: "invite", payload: ["from": .string("bob")])
        await settle()
        #expect(t2.events("call-bob").contains("busy"))
        m2.handleBroadcast(sub: "call-alice", event: "decline", payload: ["from": .string("bob")])
        #expect(m2.call.error == "Call declined")
        #expect(!m2.hasLiveAudio)
        _ = t
    }

    @Test func microphoneDeniedGivesFriendlyErrorAndNoAudio() async {
        let (m, t) = makeManager(mic: false)
        await m.startCall(to: "bob")
        #expect(m.call.phase == .idle)
        #expect(m.call.error == VoiceCallError.micDenied)
        #expect(!m.hasLiveAudio)
        #expect(t.events("call-bob").isEmpty)
    }

    @Test func groupVoiceRoomPresenceOffersToHigherIdsAndLeaveReleasesEverything() async {
        let engines = Box<[FakeEngine]>([])
        let (m, t) = makeManager(engines: engines)
        await m.joinRoom("g1")
        #expect(m.room.joining)
        #expect(t.joined.contains("voice-g1"))

        m.handleVoicePresence(sub: "voice-g1", state: [:]) // first sync → track
        #expect(t.tracked["voice-g1"]?["joinedAt"] != nil)

        m.handleVoicePresence(sub: "voice-g1", state: [
            "bob": ["joinedAt": .int(1)], "alice": ["joinedAt": .int(2)], "mallory": ["joinedAt": .int(3)]
        ])
        await settle()
        #expect(m.room.members == ["bob", "alice", "mallory"])
        #expect(!m.room.joining)
        // "alice" < "bob" → alice offers; mallory isn't a group member → ignored.
        #expect(t.events("voice-g1") == ["offer"])
        #expect(t.sent.last?.payload["to"] == .string("bob"))

        m.handleBroadcast(sub: "voice-g1", event: "answer", payload: ["from": .string("bob"), "to": .string("alice"), "sdp": .object([:])])
        m.toggleRoomDeafen()
        #expect(engines.value[0].deafened && engines.value[0].muted)

        m.leaveRoom()
        #expect(m.room.groupId == nil)
        #expect(!t.joined.contains("voice-g1"))
        #expect(engines.value[0].tornDown)
        #expect(!m.hasLiveAudio)
    }

    @Test func fullRoomIsRefused() async {
        let (m, t) = makeManager()
        await m.joinRoom("g1")
        var state: [String: [String: SocialJSONValue]] = [:]
        for i in 0..<6 { state["u\(i)"] = ["joinedAt": .int(i)] }
        m.handleVoicePresence(sub: "voice-g1", state: state)
        #expect(m.room.error == VoiceCallError.full)
        #expect(!m.hasLiveAudio)
        #expect(!t.joined.contains("voice-g1"))
    }

    @Test func deactivateOnLogoutReleasesCallRoomAndChannel() async {
        let engines = Box<[FakeEngine]>([])
        let (m, t) = makeManager(engines: engines)
        await m.startCall(to: "bob")
        #expect(m.hasLiveAudio)
        m.deactivate()
        await settle()
        #expect(!m.hasLiveAudio)
        #expect(!m.hasPendingTimers)
        #expect(m.call.phase == .idle)
        let allDown = engines.value.allSatisfy { $0.tornDown }
        #expect(allDown)
        #expect(!t.joined.contains("call-alice"))
        #expect(m.myId == nil)
    }

    @Test func micErrorMapping() {
        #expect(CallManager.micMessage(MicDenied()) == VoiceCallError.micDenied)
    }
}

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}
