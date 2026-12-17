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

// MARK: - Local Loopback OAuth Callback Listener (127.0.0.1:53682, Zero Subprocess)

public enum OAuthCallbackPayload: Equatable, Sendable {
    case pkceCode(String)
    case implicitTokens(accessToken: String, refreshToken: String, expiresIn: TimeInterval?)
}

/// Mirrors Lumi's Rust `oauth_wait`: listen on the fixed loopback port, hand back the `code`,
/// and let the caller answer the browser tab only after the PKCE exchange has finished.
public protocol OAuthCallbackProvider: Sendable {
    func awaitCallback(
        timeout: TimeInterval,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload

    /// Answers the browser tab that delivered the callback. No-op when nothing is pending.
    func completeCallback(success: Bool, message: String?)
}

public extension OAuthCallbackProvider {
    func completeCallback(success: Bool, message: String?) {}
}

public enum LoopbackCallbackAction: Equatable, Sendable {
    case ignore(statusCode: Int)
    case serveFragmentBridge
    case finish(Result<OAuthCallbackPayload, SocialError>)
}

/// One sign-in attempt. Every exit path (callback, timeout, cancel, listener failure) goes through
/// `finish`, which runs once, closes the listener and resumes the continuation.
private final class LoopbackAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<OAuthCallbackPayload, Error>?
    private var listener: NWListener?
    private var timeoutItem: DispatchWorkItem?
    private var finished = false

    /// Returns false when the attempt already finished (cancelled before the continuation existed).
    func install(_ continuation: CheckedContinuation<OAuthCallbackPayload, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        self.continuation = continuation
        return true
    }

    @discardableResult
    func setListener(_ listener: NWListener) -> Bool {
        lock.lock()
        if finished {
            lock.unlock()
            listener.cancel()
            return false
        }
        self.listener = listener
        lock.unlock()
        return true
    }

    @discardableResult
    func setTimeout(_ item: DispatchWorkItem) -> Bool {
        lock.lock()
        if finished {
            lock.unlock()
            item.cancel()
            return false
        }
        self.timeoutItem = item
        lock.unlock()
        return true
    }

    func finish(_ result: Result<OAuthCallbackPayload, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        let l = listener
        let t = timeoutItem
        continuation = nil
        listener = nil
        timeoutItem = nil
        lock.unlock()

        t?.cancel()
        l?.cancel()
        cont?.resume(with: result)
    }
}

public final class LoopbackOAuthCallbackServer: OAuthCallbackProvider, @unchecked Sendable {
    /// Fixed port whitelisted by `api.seelumi.dev` (Lumi `sQ=53682`). There is no random-port fallback:
    /// any other port would fail the server's `redirect_to` allow-list.
    public static let preferredPort: UInt16 = 53682
    public static let defaultTimeout: TimeInterval = 300
    public static let redirectURL = URL(string: "http://127.0.0.1:53682")!

    private let port: UInt16
    private let pendingLock = NSLock()
    private var pendingConnection: NWConnection?

    public init(port: UInt16 = LoopbackOAuthCallbackServer.preferredPort) {
        self.port = port
    }

    public func awaitCallback(
        timeout: TimeInterval = LoopbackOAuthCallbackServer.defaultTimeout,
        onListening: @Sendable @escaping (URL) -> Void
    ) async throws -> OAuthCallbackPayload {
        let clampedTimeout = min(max(1, timeout), 600)
        let port = self.port
        let queue = DispatchQueue(label: "com.lumilite.oauth.loopback")
        let attempt = LoopbackAttempt()
        let bridgeNonce = PKCEParameters.generateRandomURLSafeToken(byteCount: 24)
        completeCallback(success: false, message: "A newer sign-in attempt started.")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard attempt.install(continuation) else {
                    continuation.resume(throwing: SocialError.oauthCancelled)
                    return
                }

                // Fail fast and clearly when another process (e.g. Lumi.app) already owns the port.
                if let errorCode = Self.probeLoopbackPort(port) {
                    attempt.finish(.failure(errorCode == EADDRINUSE
                        ? SocialError.oauthPortInUse(port)
                        : SocialError.oauthFailed("Unable to open local sign-in port \(port) (errno \(errorCode)).")))
                    return
                }

                guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                    attempt.finish(.failure(SocialError.oauthFailed("Invalid loopback port.")))
                    return
                }
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
                // SO_REUSEADDR: a TIME_WAIT socket from the previous attempt must not block a retry.
                params.allowLocalEndpointReuse = true

                let listener: NWListener
                do {
                    listener = try NWListener(using: params)
                } catch {
                    attempt.finish(.failure(Self.listenerError(error, port: port)))
                    return
                }
                guard attempt.setListener(listener) else {
                    return
                }

                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        onListening(Self.redirectURL(port: port))
                    case .failed(let error):
                        attempt.finish(.failure(Self.listenerError(error, port: port)))
                    case .cancelled:
                        attempt.finish(.failure(SocialError.oauthCancelled))
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { [weak self] connection in
                    connection.start(queue: queue)
                    Self.receiveFullHTTPRequest(on: connection) { [weak self] rawRequest in
                        guard let rawRequest else {
                            Self.send(Self.httpResponse(statusCode: 400, body: ""), on: connection)
                            return
                        }
                        let action: LoopbackCallbackAction
                        if !Self.isAllowedLoopbackHostHeader(rawRequest, expectedPort: port) {
                            action = .ignore(statusCode: 400)
                        } else {
                            action = Self.parseCallbackRequest(rawRequest, expectedBridgeNonce: bridgeNonce)
                        }

                        switch action {
                        case .ignore(let statusCode):
                            Self.send(Self.httpResponse(statusCode: statusCode, body: ""), on: connection)
                        case .serveFragmentBridge:
                            let html = Self.fragmentBridgeHTML(bridgeNonce: bridgeNonce)
                            Self.send(Self.httpResponse(statusCode: 200, body: html, nonce: bridgeNonce), on: connection)
                        case .finish(.success(let payload)):
                            // Hold the tab open until the token exchange settles (`completeCallback`).
                            self?.setPending(connection)
                            attempt.finish(.success(payload))
                        case .finish(.failure(let err)):
                            let html = Self.resultHTML(success: false, message: err.localizedDescription)
                            Self.send(Self.httpResponse(statusCode: 400, body: html), on: connection)
                            attempt.finish(.failure(err))
                        }
                    }
                }

                let work = DispatchWorkItem {
                    attempt.finish(.failure(SocialError.oauthTimedOut))
                }
                guard attempt.setTimeout(work) else {
                    return
                }
                queue.asyncAfter(deadline: .now() + clampedTimeout, execute: work)

                listener.start(queue: queue)
            }
        } onCancel: {
            attempt.finish(.failure(SocialError.oauthCancelled))
            self.completeCallback(success: false, message: "Sign-in was cancelled.")
        }
    }

    public func completeCallback(success: Bool, message: String?) {
        pendingLock.lock()
        let connection = pendingConnection
        pendingConnection = nil
        pendingLock.unlock()
        guard let connection else { return }
        let html = Self.resultHTML(success: success, message: message)
        Self.send(Self.httpResponse(statusCode: success ? 200 : 400, body: html), on: connection)
    }

    private func setPending(_ connection: NWConnection) {
        pendingLock.lock()
        let previous = pendingConnection
        pendingConnection = connection
        pendingLock.unlock()
        previous?.cancel()
    }

    public static func redirectURL(port: UInt16) -> URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    /// Binds (without listening) a throwaway socket with `SO_REUSEADDR` to `127.0.0.1:port`.
    /// Returns nil when the port is free, else the `errno` (EADDRINUSE when another process listens).
    public static func probeLoopbackPort(_ port: UInt16) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return errno }
        defer { close(fd) }
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = in_addr_t(UInt32(0x7F00_0001).bigEndian)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc == 0 ? nil : errno
    }

    static func listenerError(_ error: Error, port: UInt16) -> SocialError {
        if let nwError = error as? NWError, case .posix(let code) = nwError, code == .EADDRINUSE {
            return .oauthPortInUse(port)
        }
        return .oauthFailed("Local sign-in listener failed: \(SeeLumiAuthClient.sanitizeErrorMessage(error.localizedDescription))")
    }

    private static func send(_ response: String, on connection: NWConnection) {
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    public enum HTTPRequestReadState: Equatable, Sendable {
        case incomplete
        case complete(String)
        case invalid
    }

    /// Evaluates whether accumulated TCP bytes contain a complete HTTP/1.x request
    /// (including the full POST body according to `Content-Length`).
    public static func evaluateHTTPRequestBuffer(_ buffer: Data, maxBytes: Int = 32768) -> HTTPRequestReadState {
        if buffer.count > maxBytes {
            return .invalid
        }
        guard !buffer.isEmpty else {
            return .incomplete
        }
        let crlfSep = Data("\r\n\r\n".utf8)
        let lfSep = Data("\n\n".utf8)
        let headerRange: Range<Data.Index>
        if let r = buffer.range(of: crlfSep) {
            headerRange = r
        } else if let r = buffer.range(of: lfSep) {
            headerRange = r
        } else {
            return .incomplete
        }

        let headerData = buffer[..<headerRange.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .invalid
        }
        let headerLines = headerString
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        let contentLengthLines = headerLines.filter { $0.lowercased().hasPrefix("content-length:") }
        if contentLengthLines.count > 1 {
            return .invalid
        }
        var expectedBodyLength = 0
        if let clLine = contentLengthLines.first {
            let rawVal = clLine.dropFirst("content-length:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Int(rawVal), parsed >= 0, headerRange.upperBound + parsed <= maxBytes else {
                return .invalid
            }
            expectedBodyLength = parsed
        }

        let bodyByteCount = buffer.count - headerRange.upperBound
        if bodyByteCount < expectedBodyLength {
            return .incomplete
        }
        let sliceEnd = min(buffer.count, headerRange.upperBound + expectedBodyLength)
        let finalData = expectedBodyLength > 0 ? buffer[..<sliceEnd] : buffer
        guard let rawRequest = String(data: finalData, encoding: .utf8) else {
            return .invalid
        }
        return .complete(rawRequest)
    }

    private static func receiveFullHTTPRequest(
        on connection: NWConnection,
        accumulated: Data = Data(),
        maxBytes: Int = 32768,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        let remaining = maxBytes - accumulated.count
        guard remaining > 0 else {
            completion(nil)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(16384, remaining)) { data, _, isComplete, error in
            if error != nil {
                connection.cancel()
                return
            }
            var next = accumulated
            if let data {
                next.append(data)
            }
            switch Self.evaluateHTTPRequestBuffer(next, maxBytes: maxBytes) {
            case .complete(let request):
                completion(request)
            case .invalid:
                completion(nil)
            case .incomplete:
                if isComplete {
                    completion(String(data: next, encoding: .utf8))
                } else {
                    Self.receiveFullHTTPRequest(on: connection, accumulated: next, maxBytes: maxBytes, completion: completion)
                }
            }
        }
    }

    public static func isAllowedLoopbackHostHeader(_ rawHTTP: String, expectedPort: UInt16?) -> Bool {
        let normalized = rawHTTP.replacingOccurrences(of: "\r\n", with: "\n")
        let headerBlock = normalized.components(separatedBy: "\n\n").first ?? normalized
        let lines = headerBlock.components(separatedBy: "\n")
        let hostLines = lines.filter { $0.lowercased().hasPrefix("host:") }
        // Fail-closed: require exactly one non-empty Host header.
        guard hostLines.count == 1, let hostLine = hostLines.first else {
            return false
        }
        let value = hostLine.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else {
            return false
        }
        if let expectedPort {
            return value == "127.0.0.1:\(expectedPort)" || value == "localhost:\(expectedPort)"
        }
        return value == "127.0.0.1" || value == "localhost"
    }

    /// GoTrue redirects to exactly `http://127.0.0.1:53682/?code=<auth_code>` (or `?error=…&error_description=…`).
    /// No client `state` is round-tripped: CSRF is handled by GoTrue's own state and the PKCE `code_verifier`,
    /// which never leaves this process. `expectedState` is only checked when a caller explicitly passes one.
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

        guard method == "GET" else {
            return .ignore(statusCode: 400)
        }
        let items = comps.queryItems ?? []
        return evaluateCallbackItems(items, expectedState: expectedState, allowBridgeFallback: true)
    }

    private static func evaluateCallbackItems(
        _ items: [URLQueryItem],
        expectedState: String?,
        allowBridgeFallback: Bool
    ) -> LoopbackCallbackAction {
        func value(_ name: String) -> String? {
            guard let v = items.first(where: { $0.name == name })?.value, !v.isEmpty else { return nil }
            return v
        }
        func stateMatches() -> Bool {
            guard let expectedState else { return true }
            return SeeLumiAuthClient.constantTimeEquals(value("state") ?? "", expectedState)
        }

        if let errDesc = value("error_description") ?? value("error") {
            // GoTrue form-encodes spaces as "+" in error_description.
            let readable = errDesc.replacingOccurrences(of: "+", with: " ")
            return .finish(.failure(.oauthFailed(SeeLumiAuthClient.sanitizeErrorMessage(readable))))
        }

        if let code = value("code") {
            guard stateMatches() else {
                return .finish(.failure(.oauthFailed("OAuth state validation failed.")))
            }
            return .finish(.success(.pkceCode(code)))
        }

        if let accessToken = value("access_token"), let refreshToken = value("refresh_token") {
            if allowBridgeFallback {
                // Reject raw implicit tokens delivered in GET query parameters (PKCE code required).
                return .finish(.failure(.oauthFailed("Implicit OAuth tokens in query parameters are not allowed. Use PKCE authorization code.")))
            }
            guard stateMatches() else {
                return .finish(.failure(.oauthFailed("OAuth state validation failed.")))
            }
            let expiresIn = value("expires_in").flatMap(TimeInterval.init)
            return .finish(.success(.implicitTokens(accessToken: accessToken, refreshToken: refreshToken, expiresIn: expiresIn)))
        }
        if allowBridgeFallback && (value("access_token") != nil || value("refresh_token") != nil) {
            return .finish(.failure(.oauthFailed("Implicit OAuth tokens in query parameters are not allowed. Use PKCE authorization code.")))
        }

        // No code in the query: tokens may sit in the URL fragment, which only the browser can read.
        if allowBridgeFallback {
            return .serveFragmentBridge
        }

        return .finish(.failure(.oauthFailed("Authorization code missing from OAuth callback.")))
    }

    static func resultHTML(success: Bool, message: String?) -> String {
        let title = success ? "Login berhasil" : "Login belum berhasil"
        let body = success
            ? "Kamu bisa menutup tab ini dan kembali ke Lumi Lite."
            : SeeLumiAuthClient.htmlEscape(message ?? "Kembali ke Lumi Lite untuk detailnya.")
        return "<!doctype html><html><head><meta charset=\"utf-8\"><title>Lumi Lite</title></head><body style=\"font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px\"><h2>\(title)</h2><p>\(body)</p></body></html>"
    }

    private static func fragmentBridgeHTML(bridgeNonce: String) -> String {
        let safeNonce = SeeLumiAuthClient.htmlEscape(bridgeNonce)
        return """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><title>Lumi Lite Sign-In</title></head>
        <body style="font-family:-apple-system,sans-serif;background:#111;color:#fff;padding:32px">
        <h2 id="title">Menyelesaikan login...</h2>
        <p id="msg">Tunggu sebentar.</p>
        <script nonce="\(safeNonce)">
        (function(){
          var hash = window.location.hash ? window.location.hash.substring(1) : '';
          var search = window.location.search ? window.location.search.substring(1) : '';
          var params = new URLSearchParams(hash || search);
          if (!params.get('code') && !params.get('error')) {
            params.set('error', 'missing_code');
          }
          fetch('/callback', {
            method: 'POST',
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'X-Lumi-Bridge-Nonce': '\(safeNonce)'
            },
            body: params.toString()
          }).then(function(r){ return r.text(); }).then(function(html){
            document.open(); document.write(html); document.close();
          }).catch(function(){
            document.getElementById('title').textContent = 'Login belum berhasil';
            document.getElementById('msg').textContent = 'Tidak bisa menghubungi Lumi Lite.';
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
        defer {
            if inFlightTask == task {
                inFlightTask = nil
            }
        }
        return try await task.value
    }

    func cancelInFlight() {
        inFlightTask?.cancel()
        inFlightTask = nil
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
    private let sessionCacheLock = NSLock()
    private nonisolated(unsafe) var cachedSessionStorage: SocialSession?
    private nonisolated(unsafe) var sessionEpochStorage: UInt64 = 0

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

    private func currentSessionEpoch() -> UInt64 {
        sessionCacheLock.lock()
        defer { sessionCacheLock.unlock() }
        return sessionEpochStorage
    }

    private func readCachedSession() -> SocialSession? {
        sessionCacheLock.lock()
        defer { sessionCacheLock.unlock() }
        return cachedSessionStorage
    }

    private func recordAuthenticatedSession(_ session: SocialSession) {
        sessionCacheLock.lock()
        sessionEpochStorage &+= 1
        cachedSessionStorage = session
        sessionCacheLock.unlock()
    }

    private func cacheLoadedSession(_ session: SocialSession?, expectedEpoch: UInt64) {
        sessionCacheLock.lock()
        if sessionEpochStorage == expectedEpoch {
            cachedSessionStorage = session
        }
        sessionCacheLock.unlock()
    }

    private func invalidateSessionForSignOut() -> SocialSession? {
        sessionCacheLock.lock()
        sessionEpochStorage &+= 1
        let previous = cachedSessionStorage
        cachedSessionStorage = nil
        sessionCacheLock.unlock()
        return previous
    }

    public func loadStoredSession() -> SocialSession? {
        if let cached = readCachedSession() {
            return cached
        }
        let epoch = currentSessionEpoch()
        let loaded = try? sessionStore.load()
        cacheLoadedSession(loaded, expectedEpoch: epoch)
        return loaded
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
        recordAuthenticatedSession(session)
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
            recordAuthenticatedSession(session)
            return .authenticated(session)
        }
        return .confirmationRequired(email: trimmedEmail)
    }

    // MARK: - Google OAuth 2.0 PKCE / Implicit Loopback

    /// Builds exactly what supabase-js `_getUrlForProvider` sends for Lumi:
    /// `authorize?provider=google&redirect_to=http%3A%2F%2F127.0.0.1%3A53682&code_challenge=…&code_challenge_method=s256`.
    /// `redirect_to` must match the server allow-list byte for byte, so nothing (no `state`, no path) is appended.
    public func buildGoogleOAuthURL(redirectURI: String, pkce: PKCEParameters) -> URL {
        let authorize = config.authURL.appendingPathComponent("authorize")
        guard var comps = URLComponents(url: authorize, resolvingAgainstBaseURL: false) else {
            return authorize
        }
        let items: [(String, String)] = [
            ("provider", "google"),
            ("redirect_to", redirectURI),
            ("code_challenge", pkce.codeChallenge),
            ("code_challenge_method", pkce.codeChallengeMethod)
        ]
        comps.percentEncodedQuery = items
            .map { "\($0.0)=\(Self.formEncode($0.1))" }
            .joined(separator: "&")
        return comps.url ?? authorize
    }

    /// `encodeURIComponent` equivalent (RFC 3986 unreserved characters only).
    static func formEncode(_ raw: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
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
        recordAuthenticatedSession(session)
        return session
    }

    public func signInWithGoogle(
        timeout: TimeInterval = LoopbackOAuthCallbackServer.defaultTimeout
    ) async throws -> SocialSession {
        let pkce = PKCEParameters.generate()
        let openURL = self.openExternalURL
        let authClient = self
        let provider = oauthProvider

        let payload = try await provider.awaitCallback(timeout: timeout) { redirectURL in
            openURL(authClient.buildGoogleOAuthURL(redirectURI: redirectURL.absoluteString, pkce: pkce))
        }

        do {
            let session = try await finishGoogleSignIn(payload: payload, codeVerifier: pkce.codeVerifier)
            provider.completeCallback(success: true, message: nil)
            return session
        } catch {
            provider.completeCallback(success: false, message: error.localizedDescription)
            throw error
        }
    }

    private func finishGoogleSignIn(payload: OAuthCallbackPayload, codeVerifier: String) async throws -> SocialSession {
        switch payload {
        case .pkceCode(let code):
            return try await exchangePKCECode(authCode: code, codeVerifier: codeVerifier)
        case .implicitTokens:
            throw SocialError.oauthFailed("Implicit OAuth tokens are not accepted. PKCE authorization code exchange is required.")
        }
    }

    // MARK: - Auto-Refresh & Sign Out

    public func validSession(now: Date = Date()) async throws -> SocialSession {
        if let cached = readCachedSession() {
            if !cached.isExpired(now: now, leeway: 60) {
                return cached
            }
            return try await refreshSession(force: false, now: now)
        }
        let epoch = currentSessionEpoch()
        guard let existing = try sessionStore.load() else {
            throw SocialError.unauthorized("You are not signed in to SeeLumi Social.")
        }
        cacheLoadedSession(existing, expectedEpoch: epoch)
        if !existing.isExpired(now: now, leeway: 60) {
            return existing
        }
        return try await refreshSession(force: false, now: now)
    }

    public func refreshSession(force: Bool = true, now: Date = Date()) async throws -> SocialSession {
        let refreshed = try await refreshCoordinator.coalesce { [self] in
            let startEpoch = self.currentSessionEpoch()
            let existing: SocialSession?
            if let cached = self.readCachedSession() {
                existing = cached
            } else {
                existing = try self.sessionStore.load()
            }
            guard let existing, !existing.refreshToken.isEmpty else {
                throw SocialError.unauthorized("Session expired. Please sign in again.")
            }
            // If another caller just refreshed the session right before we entered coalesce,
            // reuse the fresh session instead of re-sending an already rotated refresh token.
            if !force, !existing.isExpired(now: now, leeway: 60) {
                return existing
            }

            let url = Self.appendingQuery(
                to: self.config.authURL.appendingPathComponent("token"),
                items: [URLQueryItem(name: "grant_type", value: "refresh_token")]
            )
            let body = try JSONEncoder().encode(["refresh_token": existing.refreshToken])
            do {
                let data = try await self.sendAuthRequest(url: url, method: "POST", body: body, bearerToken: nil)
                let refreshed = try Self.decodeSession(from: data)
                // Guard against reviving a session that was signed out or replaced while refresh was in flight.
                guard !Task.isCancelled, self.currentSessionEpoch() == startEpoch else {
                    throw SocialError.unauthorized("Session was signed out during refresh.")
                }
                try self.sessionStore.save(refreshed)
                self.cacheLoadedSession(refreshed, expectedEpoch: startEpoch)
                self.onSessionRefreshed?(refreshed)
                return refreshed
            } catch let err as SocialError {
                switch err {
                case .invalidCredentials, .unauthorized:
                    if self.currentSessionEpoch() == startEpoch {
                        self.cacheLoadedSession(nil, expectedEpoch: startEpoch)
                        try? self.sessionStore.delete()
                    }
                default:
                    break
                }
                throw err
            }
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        return refreshed
    }

    /// Per lumi-social-spec.md §2.1: marks `profiles.last_seen = 1970-01-01T00:00:00.000Z` before signing out.
    public func signOut(
        markOfflineHandler: (@Sendable (_ userId: String, _ accessToken: String) async -> Void)? = nil
    ) async {
        let cached = invalidateSessionForSignOut()
        await refreshCoordinator.cancelInFlight()
        let existing = cached ?? (try? sessionStore.load())
        try? sessionStore.delete()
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
        } catch {
            if SocialError.isCancellation(error) {
                throw CancellationError()
            }
            if let urlError = error as? URLError {
                throw SocialError.offline(
                    "Unable to reach SeeLumi server (\(urlError.localizedDescription)). Local Study Tracking remains active."
                )
            }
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
