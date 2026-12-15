import AppKit
import Foundation
@preconcurrency import WebKit

// MARK: - Ephemeral WebView Sync Types

public enum EphemeralScriptInjectionTime: Equatable, Sendable {
    case atDocumentStart
    case atDocumentEnd

    var wkInjectionTime: WKUserScriptInjectionTime {
        switch self {
        case .atDocumentStart: return .atDocumentStart
        case .atDocumentEnd: return .atDocumentEnd
        }
    }
}

public struct EphemeralUserScript: Equatable, Sendable {
    public let source: String
    public let injectionTime: EphemeralScriptInjectionTime
    public let forMainFrameOnly: Bool

    public init(
        source: String,
        injectionTime: EphemeralScriptInjectionTime = .atDocumentStart,
        forMainFrameOnly: Bool = true
    ) {
        self.source = source
        self.injectionTime = injectionTime
        self.forMainFrameOnly = forMainFrameOnly
    }
}

public struct CapturedCookie: Codable, Equatable, Sendable {
    public let name: String
    public let value: String
    public let domain: String
    public let path: String
    public let isSecure: Bool
    public let isHTTPOnly: Bool
    public let expiresDate: Date?

    public init(
        name: String,
        value: String,
        domain: String,
        path: String = "/",
        isSecure: Bool = true,
        isHTTPOnly: Bool = true,
        expiresDate: Date? = nil
    ) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
        self.expiresDate = expiresDate
    }

    public init(httpCookie: HTTPCookie) {
        self.name = httpCookie.name
        self.value = httpCookie.value
        self.domain = httpCookie.domain
        self.path = httpCookie.path
        self.isSecure = httpCookie.isSecure
        self.isHTTPOnly = httpCookie.isHTTPOnly
        self.expiresDate = httpCookie.expiresDate
    }
}

public struct EphemeralWebSyncRequest: Sendable {
    public let title: String
    public let startURL: URL
    public let allowedHosts: Set<String>
    public let userScripts: [EphemeralUserScript]
    public let messageHandlerName: String
    public let cookiesTargetURL: URL?
    public let cookieNamesToCapture: Set<String>
    public let localStorageKey: String?
    public let completionHostSuffixes: [String]
    public let requiredPayloadKeys: Set<String>
    public let capturePageHTMLOnCompletion: Bool
    public let notFoundFallbackURL: URL?
    public let timeout: TimeInterval

    public init(
        title: String,
        startURL: URL,
        allowedHosts: Set<String> = [],
        userScripts: [EphemeralUserScript] = [],
        messageHandlerName: String = "lumiSync",
        cookiesTargetURL: URL? = nil,
        cookieNamesToCapture: Set<String> = [],
        localStorageKey: String? = nil,
        completionHostSuffixes: [String] = [],
        requiredPayloadKeys: Set<String> = [],
        capturePageHTMLOnCompletion: Bool = false,
        notFoundFallbackURL: URL? = nil,
        timeout: TimeInterval = 300
    ) {
        self.title = title
        self.startURL = startURL
        self.allowedHosts = allowedHosts
        self.userScripts = userScripts
        self.messageHandlerName = messageHandlerName
        self.cookiesTargetURL = cookiesTargetURL
        self.cookieNamesToCapture = cookieNamesToCapture
        self.localStorageKey = localStorageKey
        self.completionHostSuffixes = completionHostSuffixes
        self.requiredPayloadKeys = requiredPayloadKeys
        self.capturePageHTMLOnCompletion = capturePageHTMLOnCompletion
        self.notFoundFallbackURL = notFoundFallbackURL
        self.timeout = timeout
    }
}

public enum EphemeralNavigationActionDecision: Equatable, Sendable {
    case allow
    case cancel
    case upgradeToHTTPS(URL)
}

public struct EphemeralWebSyncResult: Equatable, Sendable {
    public let finalURL: URL?
    public let lastHTTPStatusCode: Int?
    public let interceptedPayloads: [String: String]
    public let cookies: [CapturedCookie]
    public let localStorageValue: String?
    public let pageHTML: String?

    public init(
        finalURL: URL? = nil,
        lastHTTPStatusCode: Int? = nil,
        interceptedPayloads: [String: String] = [:],
        cookies: [CapturedCookie] = [],
        localStorageValue: String? = nil,
        pageHTML: String? = nil
    ) {
        self.finalURL = finalURL
        self.lastHTTPStatusCode = lastHTTPStatusCode
        self.interceptedPayloads = interceptedPayloads
        self.cookies = cookies
        self.localStorageValue = localStorageValue
        self.pageHTML = pageHTML
    }
}

public enum EphemeralWebSyncError: LocalizedError, Equatable, Sendable {
    case cancelled
    case timeout
    case alreadyRunning
    case navigationDisallowed(String)
    case webViewFailed(String)
    case missingExpectedData(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "WebView sync was cancelled."
        case .timeout:
            return "WebView sync timed out before receiving data."
        case .alreadyRunning:
            return "Another WebView sync session is already active."
        case .navigationDisallowed(let host):
            return "Navigation to disallowed host '\(host)' was blocked."
        case .webViewFailed(let message):
            return "WebView sync failed: \(message)"
        case .missingExpectedData(let detail):
            return "Expected sync data was not received: \(detail)"
        }
    }
}

@MainActor
public protocol EphemeralWebSyncRunning: AnyObject {
    var isActive: Bool { get }
    func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult
    func cancel()
}

public struct EphemeralWebSyncStep: Equatable, Sendable {
    public let id: String
    public let title: String
    public let startURL: URL
    public let allowedHosts: Set<String>
    public let userScripts: [EphemeralUserScript]
    public let messageHandlerName: String
    public let cookiesTargetURL: URL?
    public let cookieNamesToCapture: Set<String>
    public let localStorageKey: String?
    public let completionHostSuffixes: [String]
    public let requiredPayloadKeys: Set<String>
    public let capturePageHTMLOnCompletion: Bool
    public let postLoadJavaScript: String?
    public let notFoundFallbackURL: URL?
    public let timeout: TimeInterval

    public init(
        id: String,
        title: String,
        startURL: URL,
        allowedHosts: Set<String> = [],
        userScripts: [EphemeralUserScript] = [],
        messageHandlerName: String = "lumiSync",
        cookiesTargetURL: URL? = nil,
        cookieNamesToCapture: Set<String> = [],
        localStorageKey: String? = nil,
        completionHostSuffixes: [String] = [],
        requiredPayloadKeys: Set<String> = [],
        capturePageHTMLOnCompletion: Bool = false,
        postLoadJavaScript: String? = nil,
        notFoundFallbackURL: URL? = nil,
        timeout: TimeInterval = 180
    ) {
        self.id = id
        self.title = title
        self.startURL = startURL
        self.allowedHosts = allowedHosts
        self.userScripts = userScripts
        self.messageHandlerName = messageHandlerName
        self.cookiesTargetURL = cookiesTargetURL
        self.cookieNamesToCapture = cookieNamesToCapture
        self.localStorageKey = localStorageKey
        self.completionHostSuffixes = completionHostSuffixes
        self.requiredPayloadKeys = requiredPayloadKeys
        self.capturePageHTMLOnCompletion = capturePageHTMLOnCompletion
        self.postLoadJavaScript = postLoadJavaScript
        self.notFoundFallbackURL = notFoundFallbackURL
        self.timeout = timeout
    }

    func toSyncRequest() -> EphemeralWebSyncRequest {
        EphemeralWebSyncRequest(
            title: title,
            startURL: startURL,
            allowedHosts: allowedHosts,
            userScripts: userScripts,
            messageHandlerName: messageHandlerName,
            cookiesTargetURL: cookiesTargetURL,
            cookieNamesToCapture: cookieNamesToCapture,
            localStorageKey: localStorageKey,
            completionHostSuffixes: completionHostSuffixes,
            requiredPayloadKeys: requiredPayloadKeys,
            capturePageHTMLOnCompletion: capturePageHTMLOnCompletion,
            notFoundFallbackURL: notFoundFallbackURL,
            timeout: timeout
        )
    }
}

public struct EphemeralWebSequenceRequest: Equatable, Sendable {
    public let windowTitle: String
    public let allowedHosts: Set<String>
    public let steps: [EphemeralWebSyncStep]
    public let totalTimeout: TimeInterval

    public init(
        windowTitle: String,
        allowedHosts: Set<String> = [],
        steps: [EphemeralWebSyncStep],
        totalTimeout: TimeInterval = 360
    ) {
        self.windowTitle = windowTitle
        self.allowedHosts = allowedHosts
        self.steps = steps
        self.totalTimeout = totalTimeout
    }
}

public struct EphemeralWebStepOutcome: Equatable, Sendable {
    public let stepID: String
    public let result: EphemeralWebSyncResult?
    public let errorMessage: String?

    public init(stepID: String, result: EphemeralWebSyncResult?, errorMessage: String? = nil) {
        self.stepID = stepID
        self.result = result
        self.errorMessage = errorMessage
    }
}

public struct EphemeralWebSequenceResult: Equatable, Sendable {
    public let stepOutcomes: [EphemeralWebStepOutcome]

    public init(stepOutcomes: [EphemeralWebStepOutcome]) {
        self.stepOutcomes = stepOutcomes
    }
}

@MainActor
public protocol EphemeralWebSequenceRunning: EphemeralWebSyncRunning {
    func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult
}

// MARK: - Weak Script Message Proxy (Prevents WKUserContentController Retain Cycles)

private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: EphemeralWebSyncEngine?

    init(target: EphemeralWebSyncEngine) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let name = message.name
        let body = message.body
        let frameHost = message.frameInfo.securityOrigin.host
        let frameScheme = message.frameInfo.securityOrigin.protocol
        Task { @MainActor [weak target] in
            target?.handleScriptMessage(name: name, body: body, frameHost: frameHost, frameScheme: frameScheme)
        }
    }
}

// MARK: - Ephemeral WKWebView Sync Engine

/// Hosts an isolated, non-persistent `WKWebView` solely for the duration of a campus login/sync,
/// then immediately removes it from the view hierarchy, detaches all `WKUserContentController`
/// handlers/scripts, clears ephemeral website data, closes its window, and nils all references
/// so idle RAM and battery usage return to zero.
@MainActor
public final class EphemeralWebSyncEngine: NSObject, EphemeralWebSyncRunning, EphemeralWebSequenceRunning, WKNavigationDelegate, NSWindowDelegate {
    private let presentsWindow: Bool

    private var webView: WKWebView?
    private var contentController: WKUserContentController?
    private var messageProxy: WeakScriptMessageProxy?
    private var dataStore: WKWebsiteDataStore?
    private var window: NSWindow?
    private var activeRequest: EphemeralWebSyncRequest?
    private var continuation: CheckedContinuation<EphemeralWebSyncResult, Error>?
    private var sequenceContinuation: CheckedContinuation<EphemeralWebSequenceResult, Error>?
    private var activeSequence: EphemeralWebSequenceRequest?
    private var currentStepIndex: Int = 0
    private var sequenceOutcomes: [EphemeralWebStepOutcome] = []
    private var didRunPostLoadJSForCurrentStep: Bool = false
    private var notFoundRedirectCount: Int = 0
    private var timeoutTask: Task<Void, Never>?

    private var interceptedPayloads: [String: String] = [:]
    private var capturedLocalStorageValue: String?
    private var capturedHTML: String?
    private var lastHTTPStatusCode: Int?
    private var lastNavigationURL: URL?
    private var isFinishing = false

    public private(set) var registeredHandlerCount: Int = 0
    public private(set) var teardownCount: Int = 0

    public var isActive: Bool { webView != nil }
    public var hasWebViewReference: Bool { webView != nil }
    public var hasWindowReference: Bool { window != nil }

    /// Exposed internally for unit tests to verify weak-reference deallocation after teardown.
    internal var activeWebViewForTesting: WKWebView? { webView }

    public init(presentsWindow: Bool = true) {
        self.presentsWindow = presentsWindow
        super.init()
    }

    // MARK: - Reusable Read-Only JS Injection Builders

    nonisolated public static func isHostAllowed(_ host: String, allowedDomains: Set<String>) -> Bool {
        let normalizedHost = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !normalizedHost.isEmpty, !allowedDomains.isEmpty else {
            return false
        }
        return allowedDomains.contains { rawDomain in
            let normalizedDomain = rawDomain
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !normalizedDomain.isEmpty else { return false }
            return normalizedHost == normalizedDomain || normalizedHost.hasSuffix(".\(normalizedDomain)")
        }
    }

    nonisolated public static func makeHostGuardJS(allowedHosts: [String]) -> String {
        let normalized = allowedHosts
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }
            .filter { !$0.isEmpty }
        guard !normalized.isEmpty else { return "" }
        let escaped = normalized.map { host in
            "'\(host.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'"))'"
        }.joined(separator: ", ")
        return """
        var __h = (location.hostname || '').toLowerCase().replace(/\\.$/, '');
        var __allowed = [\(escaped)];
        var __ok = false;
        for (var __i = 0; __i < __allowed.length; __i++) {
          var __d = __allowed[__i];
          if (__h === __d || __h.endsWith('.' + __d)) { __ok = true; break; }
        }
        if (!__ok) return;
        """
    }

    /// Generates a JS script that monkey-patches `window.fetch` and `XMLHttpRequest`
    /// to forward matching JSON/text payloads to `WKScriptMessageHandler`.
    public static func fetchXHRInterceptorScript(
        urlPatterns: [String],
        allowedHosts: [String] = [],
        handlerName: String = "lumiSync"
    ) -> String {
        let hostGuard = makeHostGuardJS(allowedHosts: allowedHosts)
        let escapedPatterns = urlPatterns.map { pattern in
            pattern
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
        }
        let arrayLiteral = escapedPatterns.map { "\"\($0)\"" }.joined(separator: ", ")

        return """
        (function() {
          \(hostGuard)
          if (window.__lumiSyncInstalled) return;
          window.__lumiSyncInstalled = true;
          const patterns = [\(arrayLiteral)].map(function(p) { return new RegExp(p, 'i'); });
          function matchPattern(url) {
            if (!url || typeof url !== 'string') return null;
            for (var i = 0; i < patterns.length; i++) {
              if (patterns[i].test(url)) return patterns[i].source;
            }
            return null;
          }
          function postPayload(key, url, text) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['\(handlerName)']) {
                window.webkit.messageHandlers['\(handlerName)'].postMessage({
                  kind: 'intercept',
                  key: key,
                  url: url,
                  body: text
                });
              }
            } catch (_) {}
          }
          if (typeof window.fetch === 'function') {
            const origFetch = window.fetch;
            window.fetch = function(input, init) {
              const url = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
              const matched = matchPattern(url);
              return origFetch.apply(this, arguments).then(function(response) {
                if (matched && response && response.ok) {
                  try {
                    response.clone().text().then(function(txt) {
                      postPayload(matched, url, txt);
                    }).catch(function() {});
                  } catch (_) {}
                }
                return response;
              });
            };
          }
          if (typeof XMLHttpRequest !== 'undefined') {
            const origOpen = XMLHttpRequest.prototype.open;
            const origSend = XMLHttpRequest.prototype.send;
            XMLHttpRequest.prototype.open = function(method, url) {
              this.__lumiUrl = typeof url === 'string' ? url : String(url || '');
              return origOpen.apply(this, arguments);
            };
            XMLHttpRequest.prototype.send = function() {
              const xhr = this;
              const matched = matchPattern(xhr.__lumiUrl);
              if (matched) {
                xhr.addEventListener('load', function() {
                  if (xhr.status >= 200 && xhr.status < 300 && typeof xhr.responseText === 'string') {
                    postPayload(matched, xhr.__lumiUrl, xhr.responseText);
                  }
                });
              }
              return origSend.apply(this, arguments);
            };
          }
        })();
        """
    }

    /// Generates an event-driven JS observer for `localStorage[key]` on a target host.
    public static func localStorageReaderScript(
        key: String,
        targetHostSuffix: String,
        handlerName: String = "lumiSync"
    ) -> String {
        let escapedKey = key.replacingOccurrences(of: "'", with: "\\'")
        let normalizedTarget = targetHostSuffix
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let escapedHost = normalizedTarget.replacingOccurrences(of: "'", with: "\\'")
        return """
        (function() {
          function checkAndSend() {
            try {
              var host = (location.hostname || '').toLowerCase().replace(/\\.$/, '');
              if (host !== '\(escapedHost)' && !host.endsWith('.\(escapedHost)')) return;
              var val = window.localStorage.getItem('\(escapedKey)');
              if (val && val.length > 0 && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['\(handlerName)']) {
                window.webkit.messageHandlers['\(handlerName)'].postMessage({
                  kind: 'localStorage',
                  key: '\(escapedKey)',
                  body: val
                });
              }
            } catch (_) {}
          }
          try {
            var origSetItem = Storage.prototype.setItem;
            Storage.prototype.setItem = function(k, v) {
              origSetItem.apply(this, arguments);
              if (k === '\(escapedKey)') checkAndSend();
            };
          } catch (_) {}
          window.addEventListener('storage', checkAndSend);
          window.addEventListener('DOMContentLoaded', checkAndSend);
          window.addEventListener('load', checkAndSend);
          checkAndSend();
        })();
        """
    }

    /// Generates a JS snippet that posts `document.documentElement.outerHTML` when the page path matches.
    public static func domHTMLReporterScript(
        urlPathContains: String,
        allowedHosts: [String] = [],
        handlerName: String = "lumiSync"
    ) -> String {
        let hostGuard = makeHostGuardJS(allowedHosts: allowedHosts)
        let escapedPath = urlPathContains.replacingOccurrences(of: "'", with: "\\'")
        return """
        (function() {
          function reportHTML() {
            try {
              \(hostGuard)
              if (location.pathname.indexOf('\(escapedPath)') === -1) return;
              var html = document.documentElement ? document.documentElement.outerHTML : '';
              if (html && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['\(handlerName)']) {
                window.webkit.messageHandlers['\(handlerName)'].postMessage({
                  kind: 'html',
                  key: '\(escapedPath)',
                  body: html
                });
              }
            } catch (_) {}
          }
          window.addEventListener('load', reportHTML);
          if (document.readyState === 'complete') reportHTML();
        })();
        """
    }

    // MARK: - EphemeralWebSyncRunning

    public func run(request: EphemeralWebSyncRequest) async throws -> EphemeralWebSyncResult {
        guard !isActive else {
            throw EphemeralWebSyncError.alreadyRunning
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.startSession(request: request)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel()
            }
        }
    }

    public func runSequence(_ sequence: EphemeralWebSequenceRequest) async throws -> EphemeralWebSequenceResult {
        guard !isActive else {
            throw EphemeralWebSyncError.alreadyRunning
        }
        guard let firstStep = sequence.steps.first else {
            return EphemeralWebSequenceResult(stepOutcomes: [])
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.sequenceContinuation = continuation
                self.activeSequence = sequence
                self.currentStepIndex = 0
                self.sequenceOutcomes = []
                self.didRunPostLoadJSForCurrentStep = false

                var firstRequest = firstStep.toSyncRequest()
                if !sequence.allowedHosts.isEmpty {
                    firstRequest = EphemeralWebSyncRequest(
                        title: sequence.windowTitle,
                        startURL: firstStep.startURL,
                        allowedHosts: firstStep.allowedHosts.union(sequence.allowedHosts),
                        userScripts: firstStep.userScripts,
                        messageHandlerName: firstStep.messageHandlerName,
                        cookiesTargetURL: firstStep.cookiesTargetURL,
                        cookieNamesToCapture: firstStep.cookieNamesToCapture,
                        localStorageKey: firstStep.localStorageKey,
                        completionHostSuffixes: firstStep.completionHostSuffixes,
                        requiredPayloadKeys: firstStep.requiredPayloadKeys,
                        capturePageHTMLOnCompletion: firstStep.capturePageHTMLOnCompletion,
                        notFoundFallbackURL: firstStep.notFoundFallbackURL,
                        timeout: firstStep.timeout
                    )
                }
                self.startSession(request: firstRequest)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel()
            }
        }
    }

    public func cancel() {
        finish(with: .failure(EphemeralWebSyncError.cancelled))
    }

    // MARK: - Session Lifecycle

    internal func startSessionForTesting(request: EphemeralWebSyncRequest) {
        startSession(request: request)
    }

    internal func completeSessionForTesting(result: EphemeralWebSyncResult) {
        finish(with: .success(result))
    }

    private func startSession(request: EphemeralWebSyncRequest) {
        self.activeRequest = request
        self.interceptedPayloads = [:]
        self.capturedLocalStorageValue = nil
        self.capturedHTML = nil
        self.lastHTTPStatusCode = nil
        self.lastNavigationURL = request.startURL
        self.notFoundRedirectCount = 0
        self.isFinishing = false

        let store = WKWebsiteDataStore.nonPersistent()
        let controller = WKUserContentController()
        let proxy = WeakScriptMessageProxy(target: self)

        controller.add(proxy, name: request.messageHandlerName)
        registeredHandlerCount = 1

        for script in request.userScripts {
            let wkScript = WKUserScript(
                source: script.source,
                injectionTime: script.injectionTime.wkInjectionTime,
                forMainFrameOnly: script.forMainFrameOnly
            )
            controller.addUserScript(wkScript)
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.userContentController = controller
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 920, height: 680), configuration: config)
        wv.navigationDelegate = self
        // Use a standard Safari-compatible User-Agent so Microsoft Entra / SSO pages accept login cleanly.
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

        self.dataStore = store
        self.contentController = controller
        self.messageProxy = proxy
        self.webView = wv

        if presentsWindow {
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            panel.title = request.title
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.contentView = wv
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.window = panel
        }

        let timeoutSeconds = max(request.timeout, 1)
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isActive else { return }
            self.finish(with: .failure(EphemeralWebSyncError.timeout))
        }

        wv.load(URLRequest(url: request.startURL))
    }

    /// Immediately destroys the `WKWebView`, removes it from superview, clears `WKUserContentController`,
    /// wipes ephemeral `WKWebsiteDataStore` data, closes the window, and nils all references.
    public func teardown() {
        timeoutTask?.cancel()
        timeoutTask = nil

        if let wv = webView {
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
            wv.removeFromSuperview()
        }

        if let controller = contentController {
            if let handlerName = activeRequest?.messageHandlerName {
                controller.removeScriptMessageHandler(forName: handlerName)
            }
            controller.removeAllScriptMessageHandlers()
            controller.removeAllUserScripts()
        }
        registeredHandlerCount = 0

        if let store = dataStore {
            let cookieStore = store.httpCookieStore
            cookieStore.getAllCookies { cookies in
                for cookie in cookies {
                    cookieStore.delete(cookie)
                }
            }
            store.removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast
            ) {}
        }

        if let win = window {
            win.delegate = nil
            win.contentView = nil
            win.orderOut(nil)
            win.close()
        }

        window = nil
        webView = nil
        contentController = nil
        messageProxy = nil
        dataStore = nil
        interceptedPayloads.removeAll()
        capturedLocalStorageValue = nil
        capturedHTML = nil
        activeRequest = nil
        activeSequence = nil
        currentStepIndex = 0
        sequenceOutcomes = []
        didRunPostLoadJSForCurrentStep = false
        notFoundRedirectCount = 0
        lastHTTPStatusCode = nil
        lastNavigationURL = nil
        teardownCount += 1
    }

    private func finish(with result: Result<EphemeralWebSyncResult, Error>) {
        guard !isFinishing else { return }
        isFinishing = true

        let pending = continuation
        let pendingSequence = sequenceContinuation
        continuation = nil
        sequenceContinuation = nil
        teardown()

        if let pending {
            switch result {
            case .success(let value):
                pending.resume(returning: value)
            case .failure(let error):
                pending.resume(throwing: error)
            }
        }
        if let pendingSequence {
            switch result {
            case .success(let value):
                pendingSequence.resume(returning: EphemeralWebSequenceResult(stepOutcomes: [
                    EphemeralWebStepOutcome(stepID: "step-0", result: value)
                ]))
            case .failure(let error):
                pendingSequence.resume(throwing: error)
            }
        }
    }

    private func finishSequence(with result: Result<EphemeralWebSequenceResult, Error>) {
        guard !isFinishing else { return }
        isFinishing = true

        let pendingSequence = sequenceContinuation
        sequenceContinuation = nil
        continuation = nil
        teardown()

        if let pendingSequence {
            switch result {
            case .success(let value):
                pendingSequence.resume(returning: value)
            case .failure(let error):
                pendingSequence.resume(throwing: error)
            }
        }
    }

    private func advanceSequence(with stepResult: EphemeralWebSyncResult?, errorMessage: String? = nil) {
        guard let sequence = activeSequence, currentStepIndex < sequence.steps.count else {
            finishSequence(with: .success(EphemeralWebSequenceResult(stepOutcomes: sequenceOutcomes)))
            return
        }

        let currentStep = sequence.steps[currentStepIndex]
        sequenceOutcomes.append(
            EphemeralWebStepOutcome(
                stepID: currentStep.id,
                result: stepResult,
                errorMessage: errorMessage
            )
        )

        let nextIndex = currentStepIndex + 1
        guard nextIndex < sequence.steps.count else {
            finishSequence(with: .success(EphemeralWebSequenceResult(stepOutcomes: sequenceOutcomes)))
            return
        }

        currentStepIndex = nextIndex
        let nextStep = sequence.steps[nextIndex]
        interceptedPayloads = [:]
        capturedLocalStorageValue = nil
        capturedHTML = nil
        didRunPostLoadJSForCurrentStep = false
        notFoundRedirectCount = 0
        lastHTTPStatusCode = nil
        lastNavigationURL = nextStep.startURL

        let mergedAllowedHosts = nextStep.allowedHosts.union(sequence.allowedHosts)
        let nextRequest = EphemeralWebSyncRequest(
            title: nextStep.title,
            startURL: nextStep.startURL,
            allowedHosts: mergedAllowedHosts,
            userScripts: nextStep.userScripts,
            messageHandlerName: nextStep.messageHandlerName,
            cookiesTargetURL: nextStep.cookiesTargetURL,
            cookieNamesToCapture: nextStep.cookieNamesToCapture,
            localStorageKey: nextStep.localStorageKey,
            completionHostSuffixes: nextStep.completionHostSuffixes,
            requiredPayloadKeys: nextStep.requiredPayloadKeys,
            capturePageHTMLOnCompletion: nextStep.capturePageHTMLOnCompletion,
            notFoundFallbackURL: nextStep.notFoundFallbackURL,
            timeout: nextStep.timeout
        )
        activeRequest = nextRequest
        window?.title = nextStep.title

        if let controller = contentController {
            controller.removeAllUserScripts()
            for script in nextStep.userScripts {
                let wkScript = WKUserScript(
                    source: script.source,
                    injectionTime: script.injectionTime.wkInjectionTime,
                    forMainFrameOnly: script.forMainFrameOnly
                )
                controller.addUserScript(wkScript)
            }
        }

        timeoutTask?.cancel()
        let timeoutSeconds = max(nextStep.timeout, 1)
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isActive else { return }
            let diagnostic = Self.formatSafeDiagnostic(
                stage: "timeout",
                httpStatus: self.lastHTTPStatusCode,
                url: self.webView?.url ?? self.lastNavigationURL,
                reason: EphemeralWebSyncError.timeout.localizedDescription
            )
            self.advanceSequence(with: nil, errorMessage: diagnostic)
        }

        webView?.load(URLRequest(url: nextStep.startURL))
    }

    // MARK: - Script Message Handling

    fileprivate func handleScriptMessage(
        name: String,
        body: Any,
        frameHost: String? = nil,
        frameScheme: String? = nil
    ) {
        guard let request = activeRequest, name == request.messageHandlerName else { return }
        if let frameScheme, frameScheme.lowercased() != "https" {
            return
        }
        if let frameHost {
            let targetDomains = request.completionHostSuffixes.isEmpty
                ? request.allowedHosts
                : Set(request.completionHostSuffixes)
            guard Self.isHostAllowed(frameHost, allowedDomains: targetDomains) else {
                return
            }
        }
        guard let dict = body as? [String: Any],
              let kind = dict["kind"] as? String,
              let payload = dict["body"] as? String else {
            return
        }

        switch kind {
        case "intercept":
            let key = (dict["key"] as? String) ?? (dict["url"] as? String) ?? "payload"
            interceptedPayloads[key] = payload
            if let urlStr = dict["url"] as? String {
                interceptedPayloads[urlStr] = payload
            }
        case "localStorage":
            capturedLocalStorageValue = payload
        case "html":
            capturedHTML = payload
        default:
            break
        }

        evaluateCompletionIfReady()
    }

    private func evaluateCompletionIfReady() {
        guard let request = activeRequest, !isFinishing else { return }

        if let requiredKey = request.localStorageKey {
            guard let val = capturedLocalStorageValue, !val.isEmpty else { return }
            _ = requiredKey
            collectAndFinish()
            return
        }

        if !request.requiredPayloadKeys.isEmpty {
            let allPresent = request.requiredPayloadKeys.allSatisfy { req in
                interceptedPayloads.keys.contains(where: { $0.localizedCaseInsensitiveContains(req) })
            }
            guard allPresent else { return }
            collectAndFinish()
            return
        }

        if request.capturePageHTMLOnCompletion, let html = capturedHTML, !html.isEmpty {
            collectAndFinish()
        }
    }

    private func collectAndFinish() {
        guard let request = activeRequest, !isFinishing else { return }
        let finalURL = webView?.url
        let payloads = interceptedPayloads
        let localStorageVal = capturedLocalStorageValue
        let htmlVal = capturedHTML

        Task { @MainActor [weak self] in
            guard let self, !self.isFinishing else { return }
            var capturedCookies: [CapturedCookie] = []

            if let store = self.dataStore {
                let allCookies = await store.httpCookieStore.allCookies()
                let targetHost = request.cookiesTargetURL?.host?.lowercased()
                capturedCookies = allCookies.compactMap { cookie in
                    if let targetHost {
                        let cookieDomain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        guard targetHost == cookieDomain || targetHost.hasSuffix(".\(cookieDomain)") else {
                            return nil
                        }
                    }
                    if !request.cookieNamesToCapture.isEmpty, !request.cookieNamesToCapture.contains(cookie.name) {
                        return nil
                    }
                    return CapturedCookie(httpCookie: cookie)
                }
            }

            var resolvedHTML = htmlVal
            if resolvedHTML == nil, request.capturePageHTMLOnCompletion, let wv = self.webView {
                resolvedHTML = try? await wv.evaluateJavaScript("document.documentElement.outerHTML") as? String
            }

            let result = EphemeralWebSyncResult(
                finalURL: finalURL,
                lastHTTPStatusCode: self.lastHTTPStatusCode,
                interceptedPayloads: payloads,
                cookies: capturedCookies,
                localStorageValue: localStorageVal,
                pageHTML: resolvedHTML
            )
            if self.activeSequence != nil {
                self.advanceSequence(with: result)
            } else {
                self.finish(with: .success(result))
            }
        }
    }

    // MARK: - WKNavigationDelegate

    public static func resolveNavigationActionPolicy(
        url: URL,
        allowedHosts: Set<String>,
        isMainFrame: Bool
    ) -> EphemeralNavigationActionDecision {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "about" {
            let abs = url.absoluteString.lowercased()
            return (abs == "about:blank" || abs == "about:srcdoc") ? .allow : .cancel
        }

        let host = url.host?.lowercased() ?? ""
        let isAllowedHost = isHostAllowed(host, allowedDomains: allowedHosts)

        if scheme == "https" {
            return isAllowedHost ? .allow : .cancel
        }

        if scheme == "http", isMainFrame, !host.isEmpty, isAllowedHost {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "https"
            if comps?.port == 80 {
                comps?.port = nil
            }
            if let upgraded = comps?.url {
                return .upgradeToHTTPS(upgraded)
            }
        }

        return .cancel
    }

    public static func isIgnorableNavigationError(_ error: Error) -> Bool {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return true
        }
        if nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102 {
            return true
        }
        return false
    }

    public static func formatSafeDiagnostic(
        stage: String,
        httpStatus: Int? = nil,
        url: URL? = nil,
        reason: String
    ) -> String {
        var parts: [String] = [stage]
        if let httpStatus {
            parts.append("HTTP \(httpStatus)")
        }
        if let path = url?.path, !path.isEmpty {
            parts.append(path)
        }
        let cleanedReason = reason
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cappedReason = String(cleanedReason.prefix(140))
        if !cappedReason.isEmpty {
            parts.append(cappedReason)
        }
        return parts.joined(separator: " · ")
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let request = activeRequest, let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if isMainFrame {
            lastNavigationURL = url
        }

        switch Self.resolveNavigationActionPolicy(
            url: url,
            allowedHosts: request.allowedHosts,
            isMainFrame: isMainFrame
        ) {
        case .allow:
            if navigationAction.targetFrame == nil {
                decisionHandler(.cancel)
                webView.load(navigationAction.request)
            } else {
                decisionHandler(.allow)
            }
        case .upgradeToHTTPS(let upgradedURL):
            decisionHandler(.cancel)
            webView.load(URLRequest(url: upgradedURL))
        case .cancel:
            decisionHandler(.cancel)
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if navigationResponse.isForMainFrame {
            if let http = navigationResponse.response as? HTTPURLResponse {
                lastHTTPStatusCode = http.statusCode
            }
            if let responseURL = navigationResponse.response.url {
                lastNavigationURL = responseURL
            }
        }
        decisionHandler(.allow)
    }

    public static func isNotFoundPage(title: String, bodyText: String, url: URL? = nil) -> Bool {
        _ = url
        let combined = "\(title) \(bodyText)".lowercased()
        if combined.contains("ugmfw") && combined.contains("not found") {
            return true
        }
        if combined.contains("404") && combined.contains("not found") {
            return true
        }
        if combined.contains("halaman tidak ditemukan") || combined.contains("error 404") {
            return true
        }
        return false
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let request = activeRequest, !isFinishing else { return }
        guard let currentHost = webView.url?.host?.lowercased() else { return }

        let onCompletionHost = request.completionHostSuffixes.isEmpty || request.completionHostSuffixes.contains { suffix in
            let s = suffix.lowercased()
            return currentHost == s || currentHost.hasSuffix(".\(s)")
        }
        guard onCompletionHost else { return }

        if let fallbackURL = request.notFoundFallbackURL, notFoundRedirectCount < 2 {
            let currentURL = webView.url
            webView.evaluateJavaScript("[document.title || '', (document.body && document.body.innerText ? document.body.innerText.slice(0, 1200) : '')]") { [weak self] raw, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isFinishing, let wv = self.webView else { return }
                    let arr = raw as? [String]
                    let title = arr?.first ?? ""
                    let bodyText = (arr?.count ?? 0) > 1 ? (arr?[1] ?? "") : ""
                    if Self.isNotFoundPage(title: title, bodyText: bodyText, url: currentURL) {
                        if currentURL?.absoluteString != fallbackURL.absoluteString || currentURL?.path != "/" {
                            self.notFoundRedirectCount += 1
                            wv.load(URLRequest(url: fallbackURL))
                            return
                        }
                    }
                    self.continueDidFinish(webView: wv, request: request)
                }
            }
            return
        }

        continueDidFinish(webView: webView, request: request)
    }

    private func continueDidFinish(webView: WKWebView, request: EphemeralWebSyncRequest) {
        guard !isFinishing else { return }
        if let sequence = activeSequence,
           currentStepIndex < sequence.steps.count,
           let postLoadJS = sequence.steps[currentStepIndex].postLoadJavaScript,
           !didRunPostLoadJSForCurrentStep {
            let path = (webView.url?.path ?? "").lowercased()
            if !path.hasPrefix("/login"), !path.hasPrefix("/logout"), !path.hasPrefix("/pub"), !path.hasPrefix("/auth") {
                didRunPostLoadJSForCurrentStep = true
                webView.evaluateJavaScript(postLoadJS, completionHandler: nil)
            }
        }

        // Check localStorage directly if requested
        if let storageKey = request.localStorageKey {
            let escapedKey = storageKey.replacingOccurrences(of: "'", with: "\\'")
            webView.evaluateJavaScript("window.localStorage.getItem('\(escapedKey)')") { [weak self] value, _ in
                Task { @MainActor [weak self] in
                    guard let self, let str = value as? String, !str.isEmpty else { return }
                    self.capturedLocalStorageValue = str
                    self.evaluateCompletionIfReady()
                }
            }
        }

        // Check required cookies (e.g. SIX `khongguan` after MS365 redirect + /logout presence)
        if !request.cookieNamesToCapture.isEmpty, request.requiredPayloadKeys.isEmpty, request.localStorageKey == nil {
            let path = (webView.url?.path ?? "").lowercased()
            guard !path.hasPrefix("/login"), !path.hasPrefix("/logout"), !path.hasPrefix("/pub") else { return }

            webView.evaluateJavaScript("Boolean(document.querySelector('a[href*=\"/logout\"]'))") { [weak self] hasLogout, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isFinishing else { return }
                    guard (hasLogout as? Bool) == true else { return }
                    guard let store = self.dataStore else { return }
                    let allCookies = await store.httpCookieStore.allCookies()
                    let hasAll = request.cookieNamesToCapture.allSatisfy { name in
                        allCookies.contains { $0.name == name && !$0.value.isEmpty }
                    }
                    if hasAll {
                        self.collectAndFinish()
                    }
                }
            }
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    internal func simulateNavigationFailureForTesting(_ error: Error) {
        handleNavigationFailure(error)
    }

    private func handleNavigationFailure(_ error: Error) {
        if Self.isIgnorableNavigationError(error) {
            return
        }
        let message = Self.formatSafeDiagnostic(
            stage: "navigation",
            httpStatus: lastHTTPStatusCode,
            url: webView?.url ?? lastNavigationURL,
            reason: error.localizedDescription
        )
        if activeSequence != nil && currentStepIndex > 0 {
            advanceSequence(with: nil, errorMessage: message)
        } else {
            finish(with: .failure(EphemeralWebSyncError.webViewFailed(message)))
        }
    }

    // MARK: - NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        if !isFinishing {
            finish(with: .failure(EphemeralWebSyncError.cancelled))
        }
    }
}
