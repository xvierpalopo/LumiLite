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

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loaded = false

    public override init() {
        super.init()
    }

    public static let html = """
    <!doctype html><html><head><meta charset="utf-8"></head><body><script>
    const cfg={iceServers:[{urls:['stun:stun.l.google.com:19302','stun:stun1.l.google.com:19302']}]};
    const pcs=new Map(),an=new Map();let mic=null,ctx=null,lt=null,deaf=false,spk=null;
    const post=m=>window.webkit.messageHandlers.lumi.postMessage(m);
    function watch(id,s){try{if(!ctx)return;const a=ctx.createAnalyser();a.fftSize=512;ctx.createMediaStreamSource(s).connect(a);an.set(id,a)}catch(e){}}
    async function pick(kind,label){if(!label)return null;try{const ds=(await navigator.mediaDevices.enumerateDevices()).filter(x=>x.kind===kind&&x.label);const d=ds.find(x=>x.label===label)||ds.find(x=>x.label.includes(label)||label.includes(x.label));return d?d.deviceId:null}catch(e){return null}}
    async function start(micLabel,speakerLabel){
     try{mic=await navigator.mediaDevices.getUserMedia({audio:true})}catch(e){throw new Error(e.name+': '+e.message)}
     const mid=await pick('audioinput',micLabel);const cur=mic.getAudioTracks()[0];
     if(mid&&(!cur||cur.getSettings().deviceId!==mid)){try{const m2=await navigator.mediaDevices.getUserMedia({audio:{deviceId:{exact:mid}}});mic.getTracks().forEach(t=>t.stop());mic=m2}catch(e){}}
     spk=await pick('audiooutput',speakerLabel);
     ctx=new AudioContext();watch('me',mic);
     lt=setInterval(()=>{const o={};for(const[k,a]of an){const d=new Uint8Array(a.fftSize);a.getByteTimeDomainData(d);let s=0;for(const v of d){const x=(v-128)/128;s+=x*x}o[k]=Math.sqrt(s/d.length)}post({type:'levels',levels:o})},250);return true}
    function peer(id){let p=pcs.get(id);if(p)return p;const pc=new RTCPeerConnection(cfg),audio=new Audio();audio.autoplay=true;if(spk&&audio.setSinkId)audio.setSinkId(spk).catch(()=>{});p={pc,audio,pending:[]};pcs.set(id,p);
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
    </script></body></html>
    """

    private func ensureWebView() async throws -> WKWebView {
        if let webView, loaded { return webView }
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.inactiveSchedulingPolicy = .none
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakScriptHandler(self), name: "lumi")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        view.uiDelegate = self
        view.navigationDelegate = self
        webView = view
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            loadContinuation = cont
            view.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))
        }
        loaded = true
        return view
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
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
        guard let view = webView else { return }
        webView = nil
        loaded = false
        // Stop tracks inside the page first, then destroy the view (kills capture + WebContent process).
        view.callAsyncJavaScript("return teardown()", arguments: [:], in: nil, in: .page) { _ in
            view.stopLoading()
            view.configuration.userContentController.removeScriptMessageHandler(forName: "lumi")
            view.loadHTMLString("", baseURL: nil)
            view.navigationDelegate = nil
            view.uiDelegate = nil
        }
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
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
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
