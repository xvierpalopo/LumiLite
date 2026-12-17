import Foundation
import Testing
@testable import LumiLiteCore

private final class OfflineTransport: SocialHTTPTransport, @unchecked Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

private struct GrantedMic: MicrophoneAuthorizer {
    func requestAccess() async -> Bool { true }
}

@Suite("People coordinator")
@MainActor
struct PeopleCoordinatorTests {
    private func make(signedIn: Bool, keys: InMemoryE2EEKeyStore) -> PeopleCoordinator {
        let session = SocialSession(accessToken: "tok", refreshToken: "ref", expiresAt: Date().addingTimeInterval(3600), userId: "me-1", email: "me@ui.ac.id")
        let transport = OfflineTransport()
        let social = SocialCoordinator(
            authClient: SeeLumiAuthClient(sessionStore: InMemorySocialSessionStore(initial: signedIn ? session : nil), transport: transport),
            socialClient: SeeLumiSocialClient(transport: transport),
            realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
            studyTracker: LocalStudyTrackerStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString)"))
        )
        return PeopleCoordinator(social: social, keyStore: keys, microphone: GrantedMic(), makeEngine: { nil }, observeSystem: false)
    }

    @Test func signedOutStartsNothing() {
        let people = make(signedIn: false, keys: InMemoryE2EEKeyStore())
        #expect(!people.isPollerRunning)
        #expect(!people.calls.hasLiveAudio)
        #expect(people.e2ee == .off)
    }

    @Test func signOutStopsPollerCallsAndCachesButKeepsKeychainKey() async throws {
        let keys = InMemoryE2EEKeyStore()
        try keys.save(E2EECrypto.generateIdentity(), userId: "me-1")
        let people = make(signedIn: true, keys: keys)
        #expect(people.isPollerRunning)
        #expect(people.social.realtimeClient.isChannelLive("call-me-1") == false) // not joined without a socket ack

        await people.signOut()
        #expect(!people.isPollerRunning)
        #expect(!people.calls.hasLiveAudio)
        #expect(!people.calls.hasPendingTimers)
        #expect(people.calls.call.phase == .idle)
        #expect(people.e2ee == .off)
        #expect(people.dmThreads.isEmpty && people.groups.isEmpty && people.openConversation == nil)
        #expect(people.social.realtimeClient.connectionState == .disconnected)
        #expect(try keys.load(userId: "me-1") != nil) // plain sign out keeps the key so history stays readable
    }

    @Test func disconnectEverythingDeletesKeychainKey() async throws {
        let keys = InMemoryE2EEKeyStore()
        try keys.save(E2EECrypto.generateIdentity(), userId: "me-1")
        let people = make(signedIn: true, keys: keys)
        await people.disconnectEverything()
        #expect(try keys.load(userId: "me-1") == nil)
        #expect(!people.isPollerRunning)
    }

    @Test func shutdownReleasesEverything() {
        let people = make(signedIn: true, keys: InMemoryE2EEKeyStore())
        people.shutdown()
        #expect(!people.isPollerRunning)
        #expect(!people.calls.hasLiveAudio)
    }

    @Test func mediaEnvelopeIsSanitised() {
        let ok = ChatMedia.parse([
            "type": .string("gif"), "mime": .string("text/html"), "w": .int(-4), "h": .int(300),
            "url": .string("https://media.giphy.com/x.gif"), "preview": .string("http://media.giphy.com/p.gif"),
            "thumb": .string("javascript:alert(1)")
        ])
        #expect(ok?.mime == "image/jpeg")
        #expect(ok?.width == 200 && ok?.height == 300)
        #expect(ok?.url?.host == "media.giphy.com")
        #expect(ok?.preview == nil)
        #expect(ok?.thumb == nil)
        #expect(ChatMedia.parse(["type": .string("video")]) == nil)
        #expect(ChatMedia.parse(["type": .string("gif"), "url": .string("https://evil.example/giphy.com.gif")])?.url == nil)
    }

    @Test func realtimeRecordDecodesToMessage() {
        let row = PeopleCoordinator.message(from: [
            "id": .int(42), "sender": .string("a"), "recipient": .string("b"), "kind": .string("text"),
            "body": .string("wp1.d.k1.k2.iv.ct"), "created_at": .string("2026-12-17T08:00:00.123456+00:00")
        ])
        #expect(row?.id == "42")
        #expect(row?.senderId == "a" && row?.recipientId == "b")
        #expect(row?.numericId == 42)
        #expect(PeopleCoordinator.isSchemaMissing("relation \"public.e2ee_keys\" does not exist"))
        #expect(!PeopleCoordinator.isSchemaMissing("JWT expired"))
    }
}
