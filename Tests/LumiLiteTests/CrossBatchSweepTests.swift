import Foundation
import JavaScriptCore
import Testing
@testable import LumiLiteCore

// Cross-batch wiring regressions (5A ↔ 5B ↔ 5C ↔ 5D ↔ 5E sweep).

/// PostgREST stand-in: serves e2ee_keys for "me-1"/"peer-1", empty backups, echoes inserted messages.
private final class PeopleRoutingTransport: SocialHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _postedMessages: [[String: Any]] = []
    let keyRows: [String: String]

    init(keyRows: [String: String]) { self.keyRows = keyRows }

    var postedMessages: [[String: Any]] { lock.withLock { _postedMessages } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!
        let path = url.path
        let query = url.query?.removingPercentEncoding ?? ""
        var body = "[]"
        var status = 200
        if path.hasSuffix("/e2ee_keys"), request.httpMethod == "GET" {
            body = "[" + keyRows.filter { query.contains($0.key) }.map(\.value).joined(separator: ",") + "]"
        } else if path.hasSuffix("/messages"), request.httpMethod == "POST",
                  let raw = request.httpBody,
                  var obj = try JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            lock.withLock { _postedMessages.append(obj) }
            obj["id"] = 42
            obj["created_at"] = "2026-12-17T10:00:00Z"
            body = String(data: try JSONSerialization.data(withJSONObject: [obj]), encoding: .utf8)!
            status = 201
        } else if request.httpMethod == "POST" {
            status = 201
            body = ""
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

private struct GrantedMicrophone: MicrophoneAuthorizer {
    func requestAccess() async -> Bool { true }
}

private func keyRow(userId: String, identity: E2EECrypto.Identity) throws -> String {
    let jwk = String(data: try JSONEncoder().encode(identity.publicJwk), encoding: .utf8)!
    return #"{"user_id":"\#(userId)","kid":"\#(identity.kid)","public_key":\#(jwk),"created_at":"2026-12-01T00:00:00Z"}"#
}

@MainActor
private func makeSocial(signedIn: Bool, transport: SocialHTTPTransport) -> SocialCoordinator {
    let session = SocialSession(accessToken: "tok", refreshToken: "ref", expiresAt: Date().addingTimeInterval(3600), userId: "me-1", email: "me@ui.ac.id")
    return SocialCoordinator(
        authClient: SeeLumiAuthClient(sessionStore: InMemorySocialSessionStore(initial: signedIn ? session : nil), transport: transport),
        socialClient: SeeLumiSocialClient(transport: transport),
        realtimeClient: SeeLumiRealtimeClient(observeSystemNotifications: false),
        studyTracker: LocalStudyTrackerStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)"))
    )
}

@Suite("Notes → Chat (E2EE handoff)")
@MainActor
struct NotesToChatTests {
    @Test func noteMessageIsTrimmedCappedAndRejectsEmpty() {
        #expect(ChatShareTarget.message(fromNote: "  \n ") == nil)
        #expect(ChatShareTarget.message(fromNote: "  Bab 3\nRingkasan  ") == "Bab 3\nRingkasan")
        let long = String(repeating: "a", count: 2500)
        let capped = ChatShareTarget.message(fromNote: long)
        #expect(capped?.count == ChatShareTarget.maxLength)
        #expect(capped?.hasSuffix("…") == true)
    }

    @Test func sendNoteGoesThroughEncryptedDMPath() async throws {
        let mine = E2EECrypto.generateIdentity()
        let peer = E2EECrypto.generateIdentity()
        let transport = PeopleRoutingTransport(keyRows: [
            "me-1": try keyRow(userId: "me-1", identity: mine),
            "peer-1": try keyRow(userId: "peer-1", identity: peer)
        ])
        let keys = InMemoryE2EEKeyStore()
        try keys.save(mine, userId: "me-1")
        let people = PeopleCoordinator(social: makeSocial(signedIn: true, transport: transport), keyStore: keys,
                                       microphone: GrantedMicrophone(), makeEngine: { nil }, observeSystem: false)
        await people.bootstrapE2EE()
        #expect(people.e2ee == .ready)

        let note = "  Catatan kuliah: rumus Bayes P(A|B)  "
        let error = await people.sendNote(note, to: .direct("peer-1"))
        #expect(error == nil)

        let posted = try #require(transport.postedMessages.last)
        let wire = try #require(posted["body"] as? String)
        #expect(wire.hasPrefix("wp1.d."))
        #expect(!wire.contains("Bayes"))
        #expect(posted["recipient"] as? String == "peer-1")
        #expect(posted["kind"] as? String == "text")

        // The recipient decrypts exactly the trimmed note.
        let plain = try E2EECrypto.decryptDM(
            body: wire, senderId: "me-1", recipientId: "peer-1", kind: "text",
            myId: "peer-1", identity: peer, peer: .init(userId: "me-1", kid: mine.kid, jwk: mine.publicJwk)
        )
        #expect(plain == "Catatan kuliah: rumus Bayes P(A|B)")
        #expect(people.dmThreads["peer-1"]?.last?.id == "42")
        people.shutdown()
    }

    @Test func sendNoteWhenSignedOutSendsNothing() async {
        let transport = PeopleRoutingTransport(keyRows: [:])
        let people = PeopleCoordinator(social: makeSocial(signedIn: false, transport: transport), keyStore: InMemoryE2EEKeyStore(),
                                       microphone: GrantedMicrophone(), makeEngine: { nil }, observeSystem: false)
        #expect(people.shareTargets.isEmpty)
        let error = await people.sendNote("hello", to: .direct("peer-1"))
        #expect(error != nil)
        #expect(transport.postedMessages.isEmpty)
    }

    @Test func emptyNoteIsRefused() async {
        let transport = PeopleRoutingTransport(keyRows: [:])
        let people = PeopleCoordinator(social: makeSocial(signedIn: true, transport: transport), keyStore: InMemoryE2EEKeyStore(),
                                       microphone: GrantedMicrophone(), makeEngine: { nil }, observeSystem: false)
        let error = await people.sendNote("   ", to: .direct("peer-1"))
        #expect(error == "This note is empty")
        #expect(transport.postedMessages.isEmpty)
        people.shutdown()
    }
}

@Suite("Voice engine device picking (JavaScriptCore)")
@MainActor
struct VoiceEngineScriptTests {
    /// Runs the real page script with stubbed WebKit media APIs.
    private func context(setSinkId: String, audioContextThrows: Bool = false) -> JSContext {
        let ctx = JSContext()!
        ctx.exceptionHandler = { _, exc in Issue.record("JS exception: \(exc?.toString() ?? "?")") }
        ctx.evaluateScript("""
        var window={webkit:{messageHandlers:{lumi:{postMessage(){}}}}};
        var gumCalls=[];var stopped=0;
        function track(id){return {enabled:true,getSettings(){return {deviceId:id}},stop(){stopped++}}}
        function stream(id){const t=track(id);return {getAudioTracks(){return [t]},getTracks(){return [t]}}}
        var navigator={mediaDevices:{
          async enumerateDevices(){return [
            {kind:'audioinput',label:'MacBook Pro Microphone',deviceId:'mic-built-in'},
            {kind:'audioinput',label:'AirPods Pro (2nd generation)',deviceId:'mic-airpods'},
            {kind:'audiooutput',label:'External Headphones',deviceId:'spk-ext'}]},
          async getUserMedia(c){gumCalls.push(JSON.stringify(c));const id=c.audio&&c.audio.deviceId?c.audio.deviceId.exact:'default';return stream(id)}}};
        var sinkCalls=0;
        function Audio(){this.autoplay=false;\(setSinkId)}
        function AudioContext(){if(\(audioContextThrows ? "true" : "false"))throw new Error('NotAllowedError');this.createAnalyser=()=>({fftSize:0,getByteTimeDomainData(){}});this.createMediaStreamSource=()=>({connect(){}});this.close=()=>{}}
        function setInterval(){return 1} function clearInterval(){}
        function RTCPeerConnection(){this.addTrack=()=>{};this.close=()=>{}}
        function MediaStream(){}
        """)
        ctx.evaluateScript(WebRTCVoiceEngine.script)
        return ctx
    }

    private func run(_ ctx: JSContext, _ call: String) -> (ok: Bool, error: String?) {
        ctx.evaluateScript("var __ok=null,__err=null;(\(call)).then(r=>{__ok=r},e=>{__err=String(e)});")
        let err = ctx.evaluateScript("__err")
        return (ctx.evaluateScript("__ok")?.toBool() ?? false, err?.isNull == false ? err?.toString() : nil)
    }

    @Test func throwingSetSinkIdNeverFailsTheCall() {
        let ctx = context(setSinkId: "this.setSinkId=function(){sinkCalls++;throw new TypeError('setSinkId unsupported')}")
        let result = run(ctx, "start('macbook pro microphone','external headphones')")
        #expect(result.ok && result.error == nil)
        #expect(ctx.evaluateScript("spk")?.toString() == "spk-ext")
        ctx.evaluateScript("var created=peer('peer-1')")
        #expect(ctx.evaluateScript("sinkCalls")?.toInt32() == 1)
        #expect(ctx.evaluateScript("pcs.size")?.toInt32() == 1)
    }

    @Test func rejectingOrMissingSetSinkIdIsIgnored() {
        let rejecting = context(setSinkId: "this.setSinkId=function(){sinkCalls++;return Promise.reject(new Error('NotFoundError'))}")
        #expect(run(rejecting, "start('', 'External Headphones')").ok)
        rejecting.evaluateScript("peer('p')")
        #expect(rejecting.evaluateScript("pcs.size")?.toInt32() == 1)

        let missing = context(setSinkId: "")
        #expect(run(missing, "start('', 'External Headphones')").ok)
        missing.evaluateScript("peer('p')")
        #expect(missing.evaluateScript("pcs.size")?.toInt32() == 1)
    }

    @Test func micNameMatchingIsCaseInsensitiveAndPartial() {
        let ctx = context(setSinkId: "")
        #expect(run(ctx, "start('AirPods Pro', '')").ok)
        #expect(ctx.evaluateScript("mic.getAudioTracks()[0].getSettings().deviceId")?.toString() == "mic-airpods")
        #expect(ctx.evaluateScript("spk")?.isNull == true)
    }

    @Test func unknownDeviceFallsBackToSystemDefault() {
        let ctx = context(setSinkId: "this.setSinkId=function(){sinkCalls++;return Promise.resolve()}")
        #expect(run(ctx, "start('USB Mic That Was Unplugged', 'Old Speaker')").ok)
        #expect(ctx.evaluateScript("mic.getAudioTracks()[0].getSettings().deviceId")?.toString() == "default")
        #expect(ctx.evaluateScript("gumCalls.length")?.toInt32() == 1)
        ctx.evaluateScript("peer('p')")
        #expect(ctx.evaluateScript("sinkCalls")?.toInt32() == 0)
    }

    @Test func audioContextFailureStillStartsTheCall() {
        let ctx = context(setSinkId: "", audioContextThrows: true)
        #expect(run(ctx, "start('', '')").ok)
        #expect(ctx.evaluateScript("ctx")?.isNull == true)
    }
}

@Suite("Study ↔ People presence")
@MainActor
struct StudyPresenceWiringTests {
    private func makeFocus(_ social: SocialCoordinator) -> FocusSessionCoordinator {
        FocusSessionCoordinator(pomodoro: PomodoroTimer(), tracker: social.studyTracker)
    }

    @Test func timerTransitionsPublishStudyingRestingHere() {
        let social = makeSocial(signedIn: true, transport: PeopleRoutingTransport(keyRows: [:]))
        let focus = makeFocus(social)
        social.bindFocusSession(focus)
        #expect(focus.userIdProvider() == "me-1")

        #expect(focus.startCountdown(seconds: 600, goal: "Kalkulus"))
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "studying")
        #expect(social.realtimeClient.currentStudyPresence?["id"]?.stringValue == "me-1")

        focus.pauseTimed()
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "resting")

        focus.cancelTimed()
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "here")
        focus.cancelTimed()
    }

    @Test func pomodoroAndStopwatchAlsoReachPresence() {
        let social = makeSocial(signedIn: true, transport: PeopleRoutingTransport(keyRows: [:]))
        let focus = makeFocus(social)
        social.bindFocusSession(focus)

        focus.startPomodoro()
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "studying")
        focus.cancelTimed()

        focus.toggleStopwatch()
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "studying")
        focus.toggleStopwatch()
        // Lumi keeps a just-stopped stopwatch "resting" for 30 minutes.
        #expect(social.realtimeClient.currentStudyPresence?["state"]?.stringValue == "resting")
        focus.lapOrResetStopwatch()
    }

    @Test func signedOutUserPublishesNothing() {
        let social = makeSocial(signedIn: false, transport: PeopleRoutingTransport(keyRows: [:]))
        let focus = makeFocus(social)
        social.bindFocusSession(focus)
        #expect(focus.userIdProvider() == "local")
        focus.startCountdown(seconds: 60)
        #expect(social.realtimeClient.currentStudyPresence == nil)
        focus.cancelTimed()
    }

    @Test func studyingNowCountsFriendsAndGroupOnlyMembers() {
        let summary = SocialCoordinator.studyingNowSummary(
            presences: [
                "f1": FriendPresence(id: "f1", state: "studying"),
                "g1": FriendPresence(id: "g1", state: "studying"),
                "f2": FriendPresence(id: "f2", state: "resting"),
                "me-1": FriendPresence(id: "me-1", state: "studying")
            ],
            friendIds: ["f1", "f2"],
            currentUserId: "me-1"
        )
        #expect(summary.friendCount == 1)
        #expect(summary.groupOnlyCount == 1)
        #expect(!summary.faceIds.contains("me-1"))
    }
}

@Suite("To-do → Timer")
@MainActor
struct TodoTimerHandoffTests {
    @Test func startWorkingStartsFocusCountdownWithTaskGoal() throws {
        let suite = "sweep-todo-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let todos = TodoStore(userDefaults: defaults)
        let id = try #require(todos.add(title: "Laporan Basis Data"))
        let item = try #require(todos.item(id: id))
        let focus = FocusSessionCoordinator(
            pomodoro: PomodoroTimer(),
            tracker: LocalStudyTrackerStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)"))
        )
        focus.mode = .stopwatch

        #expect(focus.startWorking(on: item, todos: todos, focusSeconds: 25 * 60))
        #expect(focus.mode == .timer)
        #expect(focus.countdown.isRunning)
        #expect(focus.countdown.goal == "Laporan Basis Data")
        #expect(focus.countdown.todoId == id)
        #expect(focus.isWorking(on: id))
        #expect(todos.workingOnID == id)
        #expect(focus.presenceState() == .studying)

        focus.cancelTimed()
        #expect(!focus.isWorking(on: id))
    }

    @Test func doneTaskCannotStart() throws {
        let suite = "sweep-todo-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let todos = TodoStore(userDefaults: defaults)
        let id = try #require(todos.add(title: "Selesai"))
        todos.toggle(id: id)
        let item = try #require(todos.item(id: id))
        let focus = FocusSessionCoordinator(
            pomodoro: PomodoroTimer(),
            tracker: LocalStudyTrackerStore(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)"))
        )
        #expect(!focus.startWorking(on: item, todos: todos, focusSeconds: 60))
        #expect(!focus.countdown.isActive)
    }
}

@Suite("Dock wheel")
struct DockWheelTests {
    @Test func verticalWheelBecomesHorizontal() {
        #expect(DockWheelMapping.horizontalDelta(dx: 0, dy: -3) == -3)
        #expect(DockWheelMapping.horizontalDelta(dx: 1, dy: 4) == 4)
    }

    @Test func horizontalOrEmptyEventsPassThrough() {
        #expect(DockWheelMapping.horizontalDelta(dx: 5, dy: 1) == nil)
        #expect(DockWheelMapping.horizontalDelta(dx: 0, dy: 0) == nil)
        #expect(DockWheelMapping.horizontalDelta(dx: 3, dy: 3) == nil)
    }
}
