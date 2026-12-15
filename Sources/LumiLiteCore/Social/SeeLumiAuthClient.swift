import AppKit
import CryptoKit
import Foundation
import Network
import Security

// MARK: - Keychain Session Storage

public protocol SocialSessionStore: Sendable {
    func save(_ session: SocialSession) throws
    func load() throws -> SocialSession?
    func delete() throws
}

public final class KeychainSocialSessionStore: SocialSessionStore {
    private let service: String
    private let account: String

    public init(
        service: String = "com.lumilite.social",
        account: String = "seelumi_session"
    ) {
        self.service = service
        self.account = account
    }

    public func save(_ session: SocialSession) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(session)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SocialError.keychainError(addStatus)
            }
            return
        }

        throw SocialError.keychainError(updateStatus)
    }

    public func load() throws -> SocialSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SocialError.keychainError(status)
        }
        guard let data = item as? Data else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SocialSession.self, from: data)
    }

    public func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SocialError.keychainError(status)
        }
    }
}

public final class InMemorySocialSessionStore: SocialSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SocialSession?

    public init(initial: SocialSession? = nil) {
        self.stored = initial
    }

    public func save(_ session: SocialSession) throws {
        lock.lock()
        stored = session
        lock.unlock()
    }

    public func load() throws -> SocialSession? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public func delete() throws {
        lock.lock()
        stored = nil
        lock.unlock()
    }
}

// MARK: - PKCE Generator (RFC 7636)

public struct PKCEParameters: Equatable, Sendable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let codeChallengeMethod: String

    public init(codeVerifier: String, codeChallenge: String, codeChallengeMethod: String = "s256") {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.codeChallengeMethod = codeChallengeMethod
    }

    public static func generate(byteCount: Int = 32) -> PKCEParameters {
        let count = max(32, min(byteCount, 96))
        let verifier = generateRandomURLSafeToken(byteCount: count)
        return PKCEParameters(
            codeVerifier: verifier,
            codeChallenge: challenge(for: verifier),
            codeChallengeMethod: "s256"
        )
    }

    public static func generateRandomURLSafeToken(byteCount: Int = 32) -> String {
        let count = max(16, min(byteCount, 128))
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        let data: Data
        if status == errSecSuccess {
            data = Data(bytes)
        } else {
            var fallback = [UInt8](repeating: 0, count: count)
            for idx in 0..<count {
                fallback[idx] = UInt8.random(in: 0...255)
            }
            data = Data(fallback)
        }
        return base64URLEncode(data)
    }

    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Local Loopback OAuth Callback Listener (127.0.0.1, Zero Subprocess)

public enum OAuthCallbackPayload: Equatable, Sendable {
    case pkceCode(String)
    case implicitTokens(accessToken: String, refreshToken: String, expiresIn: TimeInterval?)
}

public protocol OAuthCallbackProvider: Sendable {
    func awaitCallback(
        expectedState: String,
        timeout: TimeInterval,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload
}

public enum LoopbackCallbackAction: Equatable, Sendable {
    case ignore(statusCode: Int)
    case serveFragmentBridge
    case finish(Result<OAuthCallbackPayload, SocialError>)
}

private final class LoopbackAttemptState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var listener: NWListener?
    private var timeoutItem: DispatchWorkItem?

    func setListener(_ listener: NWListener) {
        lock.lock()
        self.listener = listener
        lock.unlock()
    }

    func setTimeout(_ item: DispatchWorkItem) {
        lock.lock()
        self.timeoutItem = item
        lock.unlock()
    }

    func claimCompletion() -> (listener: NWListener?, timeout: DispatchWorkItem?)? {
        lock.lock()
        defer { lock.unlock() }
        if finished {
            return nil
        }
        finished = true
        let l = listener
        let t = timeoutItem
        listener = nil
        timeoutItem = nil
        return (l, t)
    }
}

public final class LoopbackOAuthCallbackServer: OAuthCallbackProvider, @unchecked Sendable {
    public static let preferredPort: UInt16 = 53682

    public init() {}

    public func awaitCallback(
        expectedState: String,
        timeout: TimeInterval = 120,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload {
        let clampedTimeout = min(max(5, timeout), 180)
        let queue = DispatchQueue(label: "com.lumilite.oauth.loopback")
        let attemptState = LoopbackAttemptState()
        let bridgeNonce = PKCEParameters.generateRandomURLSafeToken(byteCount: 24)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let finish: @Sendable (Result<OAuthCallbackPayload, Error>) -> Void = { result in
                    guard let claimed = attemptState.claimCompletion() else {
                        return
                    }
                    claimed.timeout?.cancel()
                    claimed.listener?.cancel()
                    continuation.resume(with: result)
                }

                @Sendable func startListener(port: NWEndpoint.Port, allowFallbackOnFailure: Bool) {
                    let params = NWParameters.tcp
                    params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)

                    let listener: NWListener
                    do {
                        listener = try NWListener(using: params)
                    } catch {
                        if allowFallbackOnFailure {
                            startListener(port: .any, allowFallbackOnFailure: false)
                        } else {
                            finish(.failure(SocialError.oauthFailed("Unable to start local OAuth listener.")))
                        }
                        return
                    }

                    attemptState.setListener(listener)

                    listener.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            if let boundPort = listener.port?.rawValue,
                               let redirectURL = URL(string: "http://127.0.0.1:\(boundPort)") {
                                onListening(redirectURL)
                            } else {
                                finish(.failure(SocialError.oauthFailed("Unable to determine loopback port.")))
                            }
                        case .failed:
                            if allowFallbackOnFailure {
                                listener.cancel()
                                startListener(port: .any, allowFallbackOnFailure: false)
                            } else {
                                finish(.failure(SocialError.oauthFailed("OAuth loopback listener failed.")))
                            }
                        case .cancelled:
                            finish(.failure(SocialError.oauthCancelled))
                        default:
                            break
                        }
                    }

                    listener.newConnectionHandler = { connection in
                        connection.start(queue: queue)
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, error in
                            if let error {
                                connection.cancel()
                                finish(.failure(SocialError.oauthFailed(SeeLumiAuthClient.sanitizeErrorMessage(error.localizedDescription))))
                                return
                            }
                            let rawRequest = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                            let boundPort = listener.port?.rawValue
                            let action: LoopbackCallbackAction
                            if !Self.isAllowedLoopbackHostHeader(rawRequest, expectedPort: boundPort) {
                                action = .finish(.failure(.oauthFailed("Rejected OAuth callback with invalid Host header.")))
                            } else {
                                action = Self.parseCallbackRequest(
                                    rawRequest,
                                    expectedState: expectedState,
                                    expectedBridgeNonce: bridgeNonce
                                )
                            }

                            switch action {
                            case .ignore(let statusCode):
                                let response = Self.httpResponse(statusCode: statusCode, body: "")
                                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                                    connection.cancel()
                                })
                            case .serveFragmentBridge:
                                let html = Self.fragmentBridgeHTML(expectedState: expectedState, bridgeNonce: bridgeNonce)
                                let response = Self.httpResponse(statusCode: 200, body: html, nonce: bridgeNonce)
                                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                                    connection.cancel()
                                })
                            case .finish(let result):
                                let htmlBody: String
                                let statusCode: Int
                                switch result {
                                case .success:
                                    statusCode = 200
                                    htmlBody = "<!doctype html><html><body style=\"font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px\"><h2>Signed in to Lumi Lite</h2><p>You can close this browser tab now.</p></body></html>"
                                case .failure(let err):
                                    statusCode = 400
                                    let safeMsg = SeeLumiAuthClient.htmlEscape(err.localizedDescription)
                                    htmlBody = "<!doctype html><html><body style=\"font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px\"><h2>Sign-in could not complete</h2><p>\(safeMsg)</p></body></html>"
                                }
                                let response = Self.httpResponse(statusCode: statusCode, body: htmlBody)
                                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                                    connection.cancel()
                                    finish(result.mapError { $0 as Error })
                                })
                            }
                        }
                    }

                    listener.start(queue: queue)
                }

                let work = DispatchWorkItem {
                    finish(.failure(SocialError.oauthCancelled))
                }
                attemptState.setTimeout(work)
                queue.asyncAfter(deadline: .now() + clampedTimeout, execute: work)

                let preferred = NWEndpoint.Port(rawValue: Self.preferredPort) ?? .any
                startListener(port: preferred, allowFallbackOnFailure: preferred != .any)
            }
        } onCancel: {
            if let claimed = attemptState.claimCompletion() {
                claimed.timeout?.cancel()
                claimed.listener?.cancel()
            }
        }
    }

    public static func isAllowedLoopbackHostHeader(_ rawHTTP: String, expectedPort: UInt16?) -> Bool {
        let lines = rawHTTP.components(separatedBy: "\r\n")
        guard let hostLine = lines.first(where: { $0.lowercased().hasPrefix("host:") }) else {
            return true
        }
        let value = hostLine.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "127.0.0.1" {
            return true
        }
        if let expectedPort, value == "127.0.0.1:\(expectedPort)" {
            return true
        }
        return false
    }

    public static func parseCallbackRequest(
        _ rawHTTP: String,
        expectedState: String? = nil,
        expectedBridgeNonce: String? = nil
    ) -> LoopbackCallbackAction {
        let normalized = rawHTTP.replacingOccurrences(of: "\r\n", with: "\n")
        let sections = normalized.components(separatedBy: "\n\n")
        let headerBlock = sections.first ?? ""
        let bodyBlock = sections.dropFirst().joined(separator: "\n\n")
        let headerLines = headerBlock.components(separatedBy: "\n")

        guard let firstLine = headerLines.first, !firstLine.isEmpty else {
            return .finish(.failure(.oauthFailed("Empty OAuth callback request.")))
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .finish(.failure(.oauthFailed("Malformed OAuth callback request.")))
        }
        let method = parts[0].uppercased()
        let pathAndQuery = String(parts[1])
        guard let comps = URLComponents(string: "http://127.0.0.1\(pathAndQuery)") else {
            return .finish(.failure(.oauthFailed("Invalid OAuth callback URL.")))
        }
        let path = comps.path.isEmpty ? "/" : comps.path

        if method == "GET" && path == "/favicon.ico" {
            return .ignore(statusCode: 204)
        }

        if method == "POST" && path == "/callback" {
            if let expectedBridgeNonce {
                let providedNonce = headerLines
                    .first(where: { $0.lowercased().hasPrefix("x-lumi-bridge-nonce:") })?
                    .dropFirst("x-lumi-bridge-nonce:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard SeeLumiAuthClient.constantTimeEquals(providedNonce, expectedBridgeNonce) else {
                    return .finish(.failure(.oauthFailed("Invalid OAuth bridge nonce.")))
                }
            }
            var bodyComps = URLComponents()
            bodyComps.percentEncodedQuery = bodyBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            let items = bodyComps.queryItems ?? []
            return evaluateCallbackItems(items, expectedState: expectedState, allowBridgeFallback: false)
        }

        let items = comps.queryItems ?? []
        return evaluateCallbackItems(items, expectedState: expectedState, allowBridgeFallback: method == "GET")
    }

    private static func evaluateCallbackItems(
        _ items: [URLQueryItem],
        expectedState: String?,
        allowBridgeFallback: Bool
    ) -> LoopbackCallbackAction {
        let returnedState = items.first(where: { $0.name == "state" })?.value ?? ""

        if let errDesc = items.first(where: { $0.name == "error_description" })?.value
            ?? items.first(where: { $0.name == "error" })?.value,
           !errDesc.isEmpty {
            return .finish(.failure(.oauthFailed(SeeLumiAuthClient.sanitizeErrorMessage(errDesc))))
        }

        if let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty {
            if let expectedState, !SeeLumiAuthClient.constantTimeEquals(returnedState, expectedState) {
                return .finish(.failure(.oauthFailed("OAuth state validation failed.")))
            }
            return .finish(.success(.pkceCode(code)))
        }

        if let accessToken = items.first(where: { $0.name == "access_token" })?.value, !accessToken.isEmpty,
           let refreshToken = items.first(where: { $0.name == "refresh_token" })?.value, !refreshToken.isEmpty {
            if let expectedState, !SeeLumiAuthClient.constantTimeEquals(returnedState, expectedState) {
                return .finish(.failure(.oauthFailed("OAuth state validation failed.")))
            }
            let expiresIn = items.first(where: { $0.name == "expires_in" })?.value.flatMap(TimeInterval.init)
            return .finish(.success(.implicitTokens(accessToken: accessToken, refreshToken: refreshToken, expiresIn: expiresIn)))
        }

        if allowBridgeFallback {
            if let expectedState, !returnedState.isEmpty, !SeeLumiAuthClient.constantTimeEquals(returnedState, expectedState) {
                return .finish(.failure(.oauthFailed("OAuth state validation failed.")))
            }
            return .serveFragmentBridge
        }

        return .finish(.failure(.oauthFailed("Authorization code missing from OAuth callback.")))
    }

    private static func fragmentBridgeHTML(expectedState: String, bridgeNonce: String) -> String {
        let safeState = SeeLumiAuthClient.htmlEscape(expectedState)
        let safeNonce = SeeLumiAuthClient.htmlEscape(bridgeNonce)
        return """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><title>Lumi Lite Sign-In</title></head>
        <body style="font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px">
        <h2 id="title">Completing sign-in...</h2>
        <p id="msg">Please wait.</p>
        <script nonce="\(safeNonce)">
        (function(){
          var hash = window.location.hash ? window.location.hash.substring(1) : '';
          var search = window.location.search ? window.location.search.substring(1) : '';
          var params = new URLSearchParams(hash || search);
          if (!params.get('state') && '\(safeState)') { params.set('state', '\(safeState)'); }
          if (!params.get('access_token') && !params.get('code') && !params.get('error')) {
            params.set('error', 'missing_code');
          }
          fetch('/callback', {
            method: 'POST',
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'X-Lumi-Bridge-Nonce': '\(safeNonce)'
            },
            body: params.toString()
          }).then(function(r){
            document.getElementById('title').textContent = r.ok ? 'Signed in to Lumi Lite' : 'Sign-in could not complete';
            document.getElementById('msg').textContent = r.ok ? 'You can close this browser tab now.' : 'Return to Lumi Lite for details.';
          }).catch(function(){
            document.getElementById('title').textContent = 'Sign-in could not complete';
            document.getElementById('msg').textContent = 'Unable to reach local callback.';
          });
        })();
        </script>
        </body>
        </html>
        """
    }

    private static func httpResponse(statusCode: Int, body: String, nonce: String? = nil) -> String {
        let reason = statusCode == 204 ? "No Content" : (statusCode == 200 ? "OK" : "Bad Request")
        let csp = nonce.map { "default-src 'none'; script-src 'nonce-\($0)'; connect-src 'self'; style-src 'unsafe-inline'" }
            ?? "default-src 'none'; style-src 'unsafe-inline'"
        var headers = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Security-Policy: \(csp)",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store",
            "Connection: close"
        ]
        if statusCode != 204 {
            headers.append("Content-Type: text/html; charset=utf-8")
            headers.append("Content-Length: \(body.utf8.count)")
        }
        return headers.joined(separator: "\r\n") + "\r\n\r\n" + body
    }
}

// MARK: - GoTrue Auth Client

public enum SocialSignUpResult: Equatable, Sendable {
    case authenticated(SocialSession)
    case confirmationRequired(email: String)
}

private actor TokenRefreshCoordinator {
    private var inFlightTask: Task<SocialSession, Error>?

    func coalesce(_ operation: @Sendable @escaping () async throws -> SocialSession) async throws -> SocialSession {
        if let existing = inFlightTask {
            return try await existing.value
        }
        let task = Task { try await operation() }
        inFlightTask = task
        defer { inFlightTask = nil }
        return try await task.value
    }
}

public final class SeeLumiAuthClient: Sendable {
    public let config: SeeLumiAPIConfig
    private let sessionStore: any SocialSessionStore
    private let transport: any SocialHTTPTransport
    private let oauthProvider: any OAuthCallbackProvider
    private let openExternalURL: @Sendable (URL) -> Void
    private let refreshCoordinator = TokenRefreshCoordinator()
    private let refreshHandlerLock = NSLock()
    private nonisolated(unsafe) var refreshHandlerStorage: (@Sendable (SocialSession) -> Void)?

    public var onSessionRefreshed: (@Sendable (SocialSession) -> Void)? {
        get {
            refreshHandlerLock.lock()
            defer { refreshHandlerLock.unlock() }
            return refreshHandlerStorage
        }
        set {
            refreshHandlerLock.lock()
            refreshHandlerStorage = newValue
            refreshHandlerLock.unlock()
        }
    }

    public init(
        config: SeeLumiAPIConfig = SeeLumiAPIConfig(),
        sessionStore: any SocialSessionStore = KeychainSocialSessionStore(),
        transport: any SocialHTTPTransport = URLSession.shared,
        oauthProvider: any OAuthCallbackProvider = LoopbackOAuthCallbackServer(),
        openExternalURL: @Sendable @escaping (URL) -> Void = { url in
            Task { @MainActor in
                NSWorkspace.shared.open(url)
            }
        }
    ) {
        self.config = config
        self.sessionStore = sessionStore
        self.transport = transport
        self.oauthProvider = oauthProvider
        self.openExternalURL = openExternalURL
    }

    public func loadStoredSession() -> SocialSession? {
        try? sessionStore.load()
    }

    // MARK: - Email & Password (Campus-Agnostic)

    public func signInWithPassword(email: String, password: String) async throws -> SocialSession {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            throw SocialError.invalidCredentials("Enter both email and password.")
        }

        let url = Self.appendingQuery(
            to: config.authURL.appendingPathComponent("token"),
            items: [URLQueryItem(name: "grant_type", value: "password")]
        )
        let body = try JSONEncoder().encode([
            "email": trimmedEmail,
            "password": password
        ])

        let data = try await sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
        let session = try Self.decodeSession(from: data)
        try sessionStore.save(session)
        return session
    }

    public func signUp(email: String, password: String) async throws -> SocialSignUpResult {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, password.count >= 6 else {
            throw SocialError.invalidCredentials("Enter a valid email and a password of at least 6 characters.")
        }

        let url = config.authURL.appendingPathComponent("signup")
        let body = try JSONEncoder().encode([
            "email": trimmedEmail,
            "password": password
        ])

        let data = try await sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
        if let session = try? Self.decodeSession(from: data) {
            try sessionStore.save(session)
            return .authenticated(session)
        }
        return .confirmationRequired(email: trimmedEmail)
    }

    // MARK: - Google OAuth 2.0 PKCE / Implicit Loopback

    public func buildGoogleOAuthURL(
        redirectURI: String,
        pkce: PKCEParameters,
        state: String? = nil
    ) -> URL {
        let finalRedirect: String
        if let state, !state.isEmpty, let baseRedirect = URL(string: redirectURI) {
            finalRedirect = Self.appendingQuery(
                to: baseRedirect,
                items: [URLQueryItem(name: "state", value: state)]
            ).absoluteString
        } else {
            finalRedirect = redirectURI
        }

        return Self.appendingQuery(
            to: config.authURL.appendingPathComponent("authorize"),
            items: [
                URLQueryItem(name: "provider", value: "google"),
                URLQueryItem(name: "redirect_to", value: finalRedirect),
                URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
                URLQueryItem(name: "code_challenge_method", value: pkce.codeChallengeMethod)
            ]
        )
    }

    public func exchangePKCECode(authCode: String, codeVerifier: String) async throws -> SocialSession {
        let url = Self.appendingQuery(
            to: config.authURL.appendingPathComponent("token"),
            items: [URLQueryItem(name: "grant_type", value: "pkce")]
        )
        let body = try JSONEncoder().encode([
            "auth_code": authCode,
            "code_verifier": codeVerifier
        ])

        let data = try await sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
        let session = try Self.decodeSession(from: data)
        try sessionStore.save(session)
        return session
    }

    public func signInWithGoogle(timeout: TimeInterval = 120) async throws -> SocialSession {
        let pkce = PKCEParameters.generate()
        let state = PKCEParameters.generateRandomURLSafeToken(byteCount: 24)
        let openURL = self.openExternalURL
        let authClient = self

        let payload = try await oauthProvider.awaitCallback(expectedState: state, timeout: timeout) { redirectURL in
            let authorizeURL = authClient.buildGoogleOAuthURL(
                redirectURI: redirectURL.absoluteString,
                pkce: pkce,
                state: state
            )
            openURL(authorizeURL)
        }

        switch payload {
        case .pkceCode(let code):
            return try await exchangePKCECode(authCode: code, codeVerifier: pkce.codeVerifier)
        case .implicitTokens(let accessToken, let refreshToken, let expiresIn):
            let userURL = config.authURL.appendingPathComponent("user")
            let userData = try await sendAuthRequest(url: userURL, method: "GET", body: nil, bearerToken: accessToken)
            let userDTO = try JSONDecoder().decode(ImplicitUserDTO.self, from: userData)
            guard !userDTO.id.isEmpty else {
                throw SocialError.decodingError("Unable to resolve user ID from Google OAuth session.")
            }
            let session = SocialSession(
                accessToken: accessToken,
                refreshToken: refreshToken,
                expiresAt: Date().addingTimeInterval(expiresIn ?? 3600),
                userId: userDTO.id,
                email: userDTO.email
            )
            try sessionStore.save(session)
            return session
        }
    }

    private struct ImplicitUserDTO: Decodable {
        let id: String
        let email: String?
    }

    // MARK: - Auto-Refresh & Sign Out

    public func validSession(now: Date = Date()) async throws -> SocialSession {
        guard let existing = try sessionStore.load() else {
            throw SocialError.unauthorized("You are not signed in to SeeLumi Social.")
        }
        if !existing.isExpired(now: now, leeway: 60) {
            return existing
        }
        return try await refreshSession()
    }

    public func refreshSession() async throws -> SocialSession {
        try await refreshCoordinator.coalesce { [self] in
            guard let existing = try self.sessionStore.load(), !existing.refreshToken.isEmpty else {
                throw SocialError.unauthorized("Session expired. Please sign in again.")
            }

            let url = Self.appendingQuery(
                to: self.config.authURL.appendingPathComponent("token"),
                items: [URLQueryItem(name: "grant_type", value: "refresh_token")]
            )
            let body = try JSONEncoder().encode(["refresh_token": existing.refreshToken])
            do {
                let data = try await self.sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
                let refreshed = try Self.decodeSession(from: data)
                try self.sessionStore.save(refreshed)
                self.onSessionRefreshed?(refreshed)
                return refreshed
            } catch let err as SocialError {
                switch err {
                case .invalidCredentials, .unauthorized:
                    try? self.sessionStore.delete()
                default:
                    break
                }
                throw err
            }
        }
    }

    /// Per lumi-social-spec.md §2.1: marks `profiles.last_seen = 1970-01-01T00:00:00.000Z` before signing out.
    public func signOut(
        markOfflineHandler: (@Sendable (_ userId: String, _ accessToken: String) async -> Void)? = nil
    ) async {
        let existing = try? sessionStore.load()
        if let existing {
            if let markOfflineHandler {
                await markOfflineHandler(existing.userId, existing.accessToken)
            }
            let logoutURL = config.authURL.appendingPathComponent("logout")
            _ = try? await sendAuthRequest(
                url: logoutURL,
                method: "POST",
                body: nil,
                bearerToken: existing.accessToken
            )
        }
        try? sessionStore.delete()
    }

    // MARK: - Request & Error Handling

    private func sendAuthRequest(
        url: URL,
        method: String,
        body: Data?,
        bearerToken: String?
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        if !config.publishableKey.isEmpty {
            request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        }
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        } else if !config.publishableKey.isEmpty {
            request.setValue("Bearer \(config.publishableKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let urlError as URLError {
            throw SocialError.offline(
                "Unable to reach SeeLumi server (\(urlError.localizedDescription)). Local Study Tracking remains active."
            )
        } catch {
            throw SocialError.offline(
                "Network unavailable. Switched to Local Study Tracking Only mode."
            )
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw Self.classifyAuthError(statusCode: http.statusCode, data: data)
        }
        return data
    }

    public static func decodeSession(from data: Data) throws -> SocialSession {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(SocialSession.self, from: data)
        } catch {
            throw SocialError.decodingError("Unable to decode SeeLumi auth session.")
        }
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    public static func htmlEscape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    public static func sanitizeErrorMessage(_ raw: String) -> String {
        var cleaned = raw
            .replacingOccurrences(of: #"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, with: "[redacted]", options: .regularExpression)
            .replacingOccurrences(of: #"(?:access_token|refresh_token)=[^&\s]+"#, with: "[redacted]", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"sb_(?:publishable|secret)_[A-Za-z0-9_-]+"#, with: "[redacted]", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            cleaned = "Authentication failed."
        }
        return String(cleaned.prefix(240))
    }

    public static func classifyAuthError(statusCode: Int, data: Data) -> SocialError {
        let raw = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = (raw["error_code"] as? String)
            ?? (raw["code"] as? String)
            ?? (raw["error"] as? String)
            ?? ""
        let rawMessage = (raw["msg"] as? String)
            ?? (raw["error_description"] as? String)
            ?? (raw["message"] as? String)
            ?? "Authentication failed (HTTP \(statusCode))."
        let message = sanitizeErrorMessage(rawMessage)
        let combined = "\(code) \(message)".lowercased()

        if combined.contains("email not confirmed") || combined.contains("confirm") {
            return .emailConfirmationRequired("Check your inbox to confirm your email before signing in.")
        }

        if combined.contains("user_already_exists") || combined.contains("already registered") {
            return .invalidCredentials("An account with this email already exists. Try signing in instead.")
        }

        let oauthMarkers = [
            "flow_state_not_found",
            "flow_state_expired",
            "bad_code_verifier",
            "bad_oauth_state",
            "bad_oauth_callback",
            "redirect"
        ]
        if oauthMarkers.contains(where: { combined.contains($0) }) {
            return .oauthFailed("Google sign-in could not be verified (\(message)). Please try again.")
        }

        if statusCode == 429 {
            return .serverError(statusCode: 429, code: code.isEmpty ? nil : code, message: "Too many sign-in attempts. Please wait a moment and try again.")
        }

        let rejectionMarkers = [
            "domain",
            "allowlist",
            "whitelist",
            "not allowed",
            "signup_disabled",
            "signups not allowed",
            "row-level security",
            "rls",
            "policy",
            "forbidden"
        ]
        if statusCode == 403 || (statusCode == 422 && rejectionMarkers.contains(where: { combined.contains($0) })) ||
            rejectionMarkers.contains(where: { combined.contains($0) }) {
            return .serverRejectedAccount(
                "SeeLumi server restricted this account (\(message)). Continuing in Local Study Tracking Only mode."
            )
        }

        if statusCode == 400 || statusCode == 401 {
            if combined.contains("invalid_grant") || combined.contains("invalid login") || combined.contains("invalid_credentials") || combined.contains("invalid credentials") {
                return .invalidCredentials("Incorrect email or password.")
            }
            return .unauthorized(message)
        }

        if statusCode >= 500 {
            return .offline("SeeLumi server is temporarily unavailable (HTTP \(statusCode)). Local Study Tracking remains active.")
        }

        return .serverError(statusCode: statusCode, code: code.isEmpty ? nil : code, message: message)
    }

    private static func appendingQuery(to url: URL, items: [URLQueryItem]) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var current = comps.queryItems ?? []
        current.append(contentsOf: items)
        comps.queryItems = current
        return comps.url ?? url
    }
}
