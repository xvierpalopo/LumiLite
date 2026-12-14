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

    public init(codeVerifier: String, codeChallenge: String, codeChallengeMethod: String = "S256") {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.codeChallengeMethod = codeChallengeMethod
    }

    public static func generate(byteCount: Int = 32) -> PKCEParameters {
        let count = max(32, min(byteCount, 96))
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
        let verifier = base64URLEncode(data)
        return PKCEParameters(
            codeVerifier: verifier,
            codeChallenge: challenge(for: verifier),
            codeChallengeMethod: "S256"
        )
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

public protocol OAuthCallbackProvider: Sendable {
    func awaitAuthorizationCode(
        timeout: TimeInterval,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> String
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
    public init() {}

    public func awaitAuthorizationCode(
        timeout: TimeInterval = 180,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.lumilite.oauth.loopback")
            let attemptState = LoopbackAttemptState()

            let finish: @Sendable (Result<String, Error>) -> Void = { result in
                guard let claimed = attemptState.claimCompletion() else {
                    return
                }
                claimed.timeout?.cancel()
                claimed.listener?.cancel()
                continuation.resume(with: result)
            }

            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

            let listener: NWListener
            do {
                listener = try NWListener(using: params)
            } catch {
                finish(.failure(SocialError.oauthFailed("Unable to start local OAuth listener: \(error.localizedDescription)")))
                return
            }

            attemptState.setListener(listener)

            let work = DispatchWorkItem {
                finish(.failure(SocialError.oauthCancelled))
            }
            attemptState.setTimeout(work)
            queue.asyncAfter(deadline: .now() + max(5, timeout), execute: work)

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue,
                       let redirectURL = URL(string: "http://127.0.0.1:\(port)") {
                        onListening(redirectURL)
                    } else {
                        finish(.failure(SocialError.oauthFailed("Unable to determine loopback port.")))
                    }
                case .failed(let err):
                    finish(.failure(SocialError.oauthFailed("OAuth loopback listener failed: \(err.localizedDescription)")))
                case .cancelled:
                    finish(.failure(SocialError.oauthCancelled))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
                    if let error {
                        connection.cancel()
                        finish(.failure(SocialError.oauthFailed(error.localizedDescription)))
                        return
                    }
                    let rawRequest = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let parsed = Self.parseCallbackRequest(rawRequest)

                    let htmlBody: String
                    switch parsed {
                    case .success:
                        htmlBody = "<!doctype html><html><body style=\"font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px\"><h2>Signed in to Lumi Lite</h2><p>You can close this browser tab now.</p></body></html>"
                    case .failure(let err):
                        htmlBody = "<!doctype html><html><body style=\"font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px\"><h2>Sign-in could not complete</h2><p>\(err.localizedDescription)</p></body></html>"
                    }

                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(htmlBody.utf8.count)\r\nConnection: close\r\n\r\n\(htmlBody)"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                        finish(parsed)
                    })
                }
            }

            listener.start(queue: queue)
        }
    }

    public static func parseCallbackRequest(_ rawHTTP: String) -> Result<String, Error> {
        guard let firstLine = rawHTTP.components(separatedBy: "\r\n").first ?? rawHTTP.components(separatedBy: "\n").first else {
            return .failure(SocialError.oauthFailed("Empty OAuth callback request."))
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .failure(SocialError.oauthFailed("Malformed OAuth callback request."))
        }
        let pathAndQuery = String(parts[1])
        guard let comps = URLComponents(string: "http://127.0.0.1\(pathAndQuery)") else {
            return .failure(SocialError.oauthFailed("Invalid OAuth callback URL."))
        }
        let items = comps.queryItems ?? []
        if let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty {
            return .success(code)
        }
        let errDesc = items.first(where: { $0.name == "error_description" })?.value
            ?? items.first(where: { $0.name == "error" })?.value
            ?? "Authorization code missing from OAuth callback."
        return .failure(SocialError.oauthFailed(errDesc))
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

    // MARK: - Google OAuth 2.0 PKCE

    public func buildGoogleOAuthURL(redirectURI: String, pkce: PKCEParameters) -> URL {
        Self.appendingQuery(
            to: config.authURL.appendingPathComponent("authorize"),
            items: [
                URLQueryItem(name: "provider", value: "google"),
                URLQueryItem(name: "redirect_to", value: redirectURI),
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

    public func signInWithGoogle(timeout: TimeInterval = 180) async throws -> SocialSession {
        let pkce = PKCEParameters.generate()
        let openURL = self.openExternalURL
        let authClient = self

        let code = try await oauthProvider.awaitAuthorizationCode(timeout: timeout) { redirectURL in
            let authorizeURL = authClient.buildGoogleOAuthURL(
                redirectURI: redirectURL.absoluteString,
                pkce: pkce
            )
            openURL(authorizeURL)
        }
        return try await exchangePKCECode(authCode: code, codeVerifier: pkce.codeVerifier)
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
            let data = try await self.sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
            let refreshed = try Self.decodeSession(from: data)
            try self.sessionStore.save(refreshed)
            return refreshed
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

    public static func classifyAuthError(statusCode: Int, data: Data) -> SocialError {
        let raw = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let code = (raw["error_code"] as? String)
            ?? (raw["code"] as? String)
            ?? (raw["error"] as? String)
            ?? ""
        let message = (raw["msg"] as? String)
            ?? (raw["error_description"] as? String)
            ?? (raw["message"] as? String)
            ?? "Authentication failed (HTTP \(statusCode))."

        let combined = "\(code) \(message)".lowercased()

        if combined.contains("email not confirmed") || combined.contains("confirm") {
            return .emailConfirmationRequired("Check your inbox to confirm your email before signing in.")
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
            if combined.contains("invalid_grant") || combined.contains("invalid login") || combined.contains("invalid credentials") {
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
