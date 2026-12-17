import AVFoundation
import Foundation
import WebKit

/// Live microphone permission (TCC). Needs `NSMicrophoneUsageDescription` in Info.plist.
public struct SystemMicrophoneAuthorizer: MicrophoneAuthorizer {
    public init() {}
    public func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

/// WebRTC audio inside a hidden `WKWebView` (system WebKit, no third-party SDK). Uses the same
/// RTCPeerConnection setup as Lumi (Google STUN, audio-only, SDP/ICE JSON passed through untouched).
/// One instance per call; `teardown()` stops the mic tracks, closes peers and drops the web view so
/// no capture, audio session or WebContent process stays alive after hangup.
@MainActor
public final class WebRTCVoiceEngine: NSObject, VoiceMediaEngine, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    public var onEvent: ((VoiceEngineEvent) -> Void)?
    public private(set) var isActive = false

    private final class CleanupBox: @unchecked Sendable {
        private let lock = NSLock()
        private var webView: WKWebView?
        private var loadTask: Task<WKWebView, Error>?

        func setWebView(_ view: WKWebView?) {
            lock.lock(); webView = view; lock.unlock()
        }

        func setLoadTask(_ task: Task<WKWebView, Error>?) {
            lock.lock(); loadTask = task; lock.unlock()
        }

        func cleanupOnDeinit() {
            lock.lock()
            let view = webView
            let task = loadTask
            webView = nil
            loadTask = nil
            lock.unlock()
            task?.cancel()
            if let view {
                Task { @MainActor in
                    WebRTCVoiceEngine.destroyWebView(view)
                }
            }
        }
    }

    private let cleanupBox = CleanupBox()
    private var webView: WKWebView? {
        didSet { cleanupBox.setWebView(webView) }
    }
    private var loadTask: Task<WKWebView, Error>? {
        didSet { cleanupBox.setLoadTask(loadTask) }
    }
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loaded = false

    public override init() {
        super.init()
    }

    deinit {
        cleanupBox.cleanupOnDeinit()
    }

    /// Page script (also executed by unit tests in JavaScriptCore with stubbed WebKit media APIs).
    /// Device choice is best effort: an unknown name, a missing `setSinkId` or one that throws never fails a call.
    public static let script = """
    const cfg={iceServers:[{urls:['stun:stun.l.google.com:19302','stun:stun1.l.google.com:19302']}]};
    const pcs=new Map(),an=new Map();let mic=null,ctx=null,lt=null,deaf=false,spk=null;
    const post=m=>window.webkit.messageHandlers.lumi.postMessage(m);
    function watch(id,s){try{if(!ctx)return;const a=ctx.createAnalyser();a.fftSize=512;ctx.createMediaStreamSource(s).connect(a);an.set(id,a)}catch(e){}}
    function norm(s){return String(s||'').toLowerCase().replace(/\\s+/g,' ').trim()}
    async function pick(kind,label){const want=norm(label);if(!want)return null;try{const ds=(await navigator.mediaDevices.enumerateDevices()).filter(x=>x.kind===kind&&x.label);const d=ds.find(x=>norm(x.label)===want)||ds.find(x=>{const l=norm(x.label);return l.includes(want)||want.includes(l)});return d?d.deviceId:null}catch(e){return null}}
    function sink(audio){if(!spk||!audio||typeof audio.setSinkId!=='function')return;try{const r=audio.setSinkId(spk);if(r&&typeof r.catch==='function')r.catch(()=>{})}catch(e){}}
    async function start(micLabel,speakerLabel){
     try{mic=await navigator.mediaDevices.getUserMedia({audio:true})}catch(e){throw new Error(e.name+': '+e.message)}
     const mid=await pick('audioinput',micLabel);
     try{const cur=mic.getAudioTracks()[0];if(mid&&(!cur||!cur.getSettings||cur.getSettings().deviceId!==mid)){const m2=await navigator.mediaDevices.getUserMedia({audio:{deviceId:{exact:mid}}});mic.getTracks().forEach(t=>t.stop());mic=m2}}catch(e){}
     spk=await pick('audiooutput',speakerLabel);
     try{ctx=new AudioContext();watch('me',mic)}catch(e){ctx=null}
     if(lt){clearInterval(lt);lt=null}
     lt=setInterval(()=>{const o={};for(const[k,a]of an){const d=new Uint8Array(a.fftSize);a.getByteTimeDomainData(d);let s=0;for(const v of d){const x=(v-128)/128;s+=x*x}o[k]=Math.sqrt(s/d.length)}post({type:'levels',levels:o})},250);return true}
    function peer(id){let p=pcs.get(id);if(p)return p;const pc=new RTCPeerConnection(cfg),audio=new Audio();audio.autoplay=true;sink(audio);p={pc,audio,pending:[]};pcs.set(id,p);
     pc.onicecandidate=e=>{if(e.candidate)post({type:'ice',peer:id,candidate:JSON.stringify(e.candidate.toJSON())})};
     pc.ontrack=e=>{const s=e.streams[0]??new MediaStream([e.track]);audio.srcObject=s;audio.muted=deaf;audio.play().catch(()=>{});watch(id,s)};
     pc.onconnectionstatechange=()=>post({type:'state',peer:id,state:pc.connectionState});
     if(mic)mic.getTracks().forEach(t=>pc.addTrack(t,mic));return p}
    async function flush(p){const q=p.pending;p.pending=[];for(const c of q)await p.pc.addIceCandidate(c).catch(()=>{})}
    async function createOffer(id){const p=peer(id);const o=await p.pc.createOffer();await p.pc.setLocalDescription(o);return JSON.stringify(p.pc.localDescription??o)}
    async function acceptOffer(id,sdp){const p=peer(id);await p.pc.setRemoteDescription(JSON.parse(sdp));await flush(p);const a=await p.pc.createAnswer();await p.pc.setLocalDescription(a);return JSON.stringify(p.pc.localDescription??a)}
    async function setAnswer(id,sdp){const p=pcs.get(id);if(!p)return;await p.pc.setRemoteDescription(JSON.parse(sdp));await flush(p)}
    async function addIce(id,c){const p=pcs.get(id),x=JSON.parse(c);if(!p)return;if(p.pc.remoteDescription)await p.pc.addIceCandidate(x).catch(()=>{});else p.pending.push(x)}
    function closePeer(id){const p=pcs.get(id);if(!p)return;p.pc.onicecandidate=p.pc.ontrack=p.pc.onconnectionstatechange=null;p.pc.close();p.audio.srcObject=null;pcs.delete(id);an.delete(id)}
    function setMuted(m,d){deaf=d;if(mic)mic.getAudioTracks().forEach(t=>t.enabled=!m&&!d);for(const p of pcs.values())p.audio.muted=d}
    function teardown(){if(lt)clearInterval(lt);lt=null;for(const id of[...pcs.keys()])closePeer(id);if(mic)mic.getTracks().forEach(t=>t.stop());mic=null;an.clear();if(ctx)ctx.close();ctx=null;return true}
    """

    public static let html = "<!doctype html><html><head><meta charset=\"utf-8\"></head><body><script>\n" + script + "\n</script></body></html>"

    private func ensureWebView() async throws -> WKWebView {
        if let webView, loaded { return webView }
        if let existingTask = loadTask {
            return try await existingTask.value
        }
        let task = Task<WKWebView, Error> { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            let config = WKWebViewConfiguration()
            config.mediaTypesRequiringUserActionForPlayback = []
            config.preferences.inactiveSchedulingPolicy = .none
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(WeakScriptHandler(self), name: "lumi")
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
            view.uiDelegate = self
            view.navigationDelegate = self
            self.webView = view
            do {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    self.loadContinuation = cont
                    view.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))
                }
                guard self.webView === view else {
                    Self.destroyWebView(view)
                    throw CancellationError()
                }
                self.loaded = true
                return view
            } catch {
                if self.webView === view {
                    self.webView = nil
                    self.loaded = false
                }
                Self.destroyWebView(view)
                throw error
            }
        }
        loadTask = task
        defer {
            if loadTask == task { loadTask = nil }
        }
        return try await task.value
    }

    private func call(_ body: String, _ args: [String: Any] = [:]) async throws -> Any? {
        let view = try await ensureWebView()
        return try await view.callAsyncJavaScript(body, arguments: args, contentWorld: .page)
    }

    private func jsonString(_ value: SocialJSONValue) -> String {
        (try? String(data: JSONEncoder().encode(value), encoding: .utf8) ?? "null") ?? "null"
    }

    private func jsonValue(_ any: Any?) throws -> SocialJSONValue {
        guard let s = any as? String else { throw SocialError.decodingError("No session description") }
        return try JSONDecoder().decode(SocialJSONValue.self, from: Data(s.utf8))
    }

    public func startMicrophone(microphoneId: String?, speakerId: String?) async throws {
        // Arguments are device *names* (Settings › Calls stores CoreAudio UIDs; WebKit ids change per call).
        _ = try await call("return await start(micId, speakerId)", ["micId": microphoneId ?? "", "speakerId": speakerId ?? ""])
        isActive = true
    }

    public func createOffer(peer: String) async throws -> SocialJSONValue {
        try jsonValue(try await call("return await createOffer(id)", ["id": peer]))
    }

    public func acceptOffer(peer: String, sdp: SocialJSONValue) async throws -> SocialJSONValue {
        try jsonValue(try await call("return await acceptOffer(id, sdp)", ["id": peer, "sdp": jsonString(sdp)]))
    }

    public func setAnswer(peer: String, sdp: SocialJSONValue) async throws {
        _ = try await call("await setAnswer(id, sdp); return true", ["id": peer, "sdp": jsonString(sdp)])
    }

    public func addIceCandidate(peer: String, candidate: SocialJSONValue) async {
        _ = try? await call("await addIce(id, c); return true", ["id": peer, "c": jsonString(candidate)])
    }

    public func closePeer(_ peer: String) {
        webView?.callAsyncJavaScript("closePeer(id); return true", arguments: ["id": peer], in: nil, in: .page, completionHandler: nil)
    }

    public func setMuted(_ muted: Bool, deafened: Bool) {
        webView?.callAsyncJavaScript("setMuted(m, d); return true", arguments: ["m": muted, "d": deafened], in: nil, in: .page, completionHandler: nil)
    }

    public func teardown() {
        isActive = false
        onEvent = nil
        loadTask?.cancel()
        loadTask = nil
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
        guard let view = webView else { return }
        let wasLoaded = loaded
        webView = nil
        loaded = false
        guard wasLoaded else {
            Self.destroyWebView(view)
            return
        }
        // Stop tracks & clearInterval inside the page first, with a guaranteed fallback destroy
        // in case WebContent is unresponsive or crashed.
        var destroyed = false
        let finishDestroy: @MainActor () -> Void = {
            guard !destroyed else { return }
            destroyed = true
            Self.destroyWebView(view)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            finishDestroy()
        }
        view.callAsyncJavaScript("return teardown()", arguments: [:], in: nil, in: .page) { _ in
            Task { @MainActor in
                finishDestroy()
            }
        }
    }

    private static func destroyWebView(_ view: WKWebView) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "lumi")
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.loadHTMLString("", baseURL: nil)
    }

    public nonisolated static func isAllowedMediaOrigin(scheme: String, host: String, isMicrophone: Bool) -> Bool {
        isMicrophone && scheme.lowercased() == "https" && host.lowercased() == "localhost"
    }

    // MARK: WebKit delegates

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ice":
            if let peer = body["peer"] as? String, let c = body["candidate"] as? String,
               let value = try? JSONDecoder().decode(SocialJSONValue.self, from: Data(c.utf8)) {
                onEvent?(.ice(peer: peer, candidate: value))
            }
        case "state":
            if let peer = body["peer"] as? String, let state = body["state"] as? String {
                onEvent?(.connectionState(peer: peer, state: state))
            }
        case "levels":
            if let raw = body["levels"] as? [String: Any] {
                onEvent?(.levels(raw.compactMapValues { ($0 as? NSNumber)?.doubleValue }))
            }
        default:
            break
        }
    }

    public func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        let allowed = Self.isAllowedMediaOrigin(scheme: origin.protocol, host: origin.host, isMicrophone: type == .microphone)
        decisionHandler(allowed ? .grant : .deny)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let handler = onEvent
        teardown()
        handler?(.connectionState(peer: "*", state: "failed"))
    }
}

/// Breaks the WKUserContentController → handler retain cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}
