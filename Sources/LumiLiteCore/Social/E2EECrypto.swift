import CommonCrypto
@preconcurrency import CryptoKit
import Foundation

/// Byte-exact port of Lumi's WebCrypto E2EE scheme ("waypoint-e2ee-v1"), so messages round-trip with Lumi.app.
///
/// - Identity: ECDH P-256, public key published as JWK `{kty:"EC",crv:"P-256",x,y}` in `e2ee_keys`.
/// - `kid` = base64url(SHA-256("x.y")[0..<15]).
/// - Pair key: HKDF-SHA256(ECDH x-coordinate, salt "waypoint-e2ee-v1", info) → AES-GCM-256.
/// - Ciphertext: AES-GCM, 12-byte IV, AAD = context string, `ct` = ciphertext‖tag, both base64url without padding.
/// - DM body `wp1.d.<senderKid>.<recipientKid>.<iv>.<ct>`, group body `wp1.g.<epoch>.<iv>.<ct>`.
public enum E2EECrypto {
    public static let hkdfSalt = "waypoint-e2ee-v1"
    public static let mediaAAD = "waypoint-media-v1"
    public static let dmPrefix = "wp1.d."
    public static let groupPrefix = "wp1.g."
    public static let backupIterations = 600_000
    public static let minBackupIterations = 100_000
    public static let maxBackupIterations = 5_000_000

    public enum CryptoError: Error, Equatable {
        case invalidKey
        case invalidCiphertext
        case notAGroupKey
        case wrongPassphrase
        case backupKeyMismatch
        case randomGenerationFailed(OSStatus)
        case keyDerivationFailed(Int32)
        case invalidIterations
    }

    // MARK: - base64url (WebCrypto `Co` / `wo`)

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func fromBase64URL(_ string: String) -> Data? {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let pad = (4 - s.count % 4) % 4
        s += String(repeating: "=", count: pad)
        return Data(base64Encoded: s)
    }

    public static func secureRandomBytes(_ count: Int) throws -> Data {
        guard count >= 0 else { throw CryptoError.randomGenerationFailed(errSecParam) }
        if count == 0 { return Data() }
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw CryptoError.randomGenerationFailed(status)
        }
        return Data(bytes)
    }

    public static func randomBytes(_ count: Int) -> Data {
        do {
            return try secureRandomBytes(count)
        } catch {
            preconditionFailure("SecRandomCopyBytes failed: \(error)")
        }
    }

    // MARK: - Keys

    public struct PublicJWK: Codable, Equatable, Hashable, Sendable {
        public let kty: String
        public let crv: String
        public let x: String
        public let y: String

        public init(x: String, y: String) {
            self.kty = "EC"
            self.crv = "P-256"
            self.x = x
            self.y = y
        }

        private enum CodingKeys: String, CodingKey { case kty, crv, x, y }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.kty = (try? c.decode(String.self, forKey: .kty)) ?? "EC"
            self.crv = (try? c.decode(String.self, forKey: .crv)) ?? "P-256"
            self.x = try c.decode(String.self, forKey: .x)
            self.y = try c.decode(String.self, forKey: .y)
        }

        public var asJSONValue: SocialJSONValue {
            .object(["kty": .string(kty), "crv": .string(crv), "x": .string(x), "y": .string(y)])
        }

        public func publicKey() throws -> P256.KeyAgreement.PublicKey {
            guard let xd = E2EECrypto.fromBase64URL(x), let yd = E2EECrypto.fromBase64URL(y),
                  xd.count == 32, yd.count == 32 else { throw CryptoError.invalidKey }
            do {
                return try P256.KeyAgreement.PublicKey(x963Representation: Data([0x04]) + xd + yd)
            } catch {
                throw CryptoError.invalidKey
            }
        }
    }

    public struct Identity: Sendable {
        public let kid: String
        public let publicJwk: PublicJWK
        public let privateKey: P256.KeyAgreement.PrivateKey

        public init(privateKey: P256.KeyAgreement.PrivateKey) {
            self.privateKey = privateKey
            self.publicJwk = E2EECrypto.jwk(for: privateKey.publicKey)
            self.kid = E2EECrypto.kid(for: publicJwk)
        }

        /// Private JWK as WebCrypto `exportKey("jwk")` writes it (used by passphrase backups).
        public var privateJWK: [String: SocialJSONValue] {
            let raw = privateKey.rawRepresentation
            return [
                "kty": .string("EC"), "crv": .string("P-256"),
                "x": .string(publicJwk.x), "y": .string(publicJwk.y),
                "d": .string(E2EECrypto.base64URL(raw)),
                "ext": .bool(true), "key_ops": .array([.string("deriveBits")])
            ]
        }
    }

    public static func generateIdentity() -> Identity {
        Identity(privateKey: P256.KeyAgreement.PrivateKey())
    }

    public static func jwk(for publicKey: P256.KeyAgreement.PublicKey) -> PublicJWK {
        let x963 = publicKey.x963Representation // 0x04 ‖ X(32) ‖ Y(32)
        let x = x963.subdata(in: 1..<33)
        let y = x963.subdata(in: 33..<65)
        return PublicJWK(x: base64URL(x), y: base64URL(y))
    }

    /// Lumi `Oo`: base64url(SHA-256("x.y").slice(0, 15)).
    public static func kid(for jwk: PublicJWK) -> String {
        let digest = SHA256.hash(data: Data("\(jwk.x).\(jwk.y)".utf8))
        return base64URL(Data(digest.prefix(15)))
    }

    /// Lumi `jo`: ECDH(256 bits) → HKDF-SHA256(salt "waypoint-e2ee-v1", info) → AES-GCM-256.
    public static func deriveKey(
        privateKey: P256.KeyAgreement.PrivateKey,
        peer: PublicJWK,
        info: String
    ) throws -> SymmetricKey {
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: try peer.publicKey())
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(hkdfSalt.utf8),
            sharedInfo: Data(info.utf8),
            outputByteCount: 32
        )
    }

    /// Lumi `No`: info `dm|<ids sorted joined by |>|<kids sorted joined by |>`.
    public static func dmInfo(userA: String, kidA: String, userB: String, kidB: String) -> String {
        let ids = [userA, userB].sorted().joined(separator: "|")
        let kids = [kidA, kidB].sorted().joined(separator: "|")
        return "dm|\(ids)|\(kids)"
    }

    /// AAD for DM ciphertexts (`Ds`).
    public static func dmAAD(sender: String, recipient: String, kind: String) -> String {
        "dm|\(sender)|\(recipient)|\(kind)"
    }

    /// AAD for group ciphertexts (`Os`).
    public static func groupAAD(groupId: String, sender: String, kind: String, epoch: Int) -> String {
        "grp|\(groupId)|\(sender)|\(kind)|\(epoch)"
    }

    // MARK: - AES-GCM (Lumi `Fo` / `Io`)

    public static func seal(_ plaintext: Data, key: SymmetricKey, aad: String, iv: Data? = nil) throws -> (iv: String, ct: String) {
        let nonceData: Data
        if let iv {
            nonceData = iv
        } else {
            nonceData = try secureRandomBytes(12)
        }
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: Data(aad.utf8))
        return (base64URL(nonceData), base64URL(box.ciphertext + box.tag))
    }

    public static func open(iv: String, ct: String, key: SymmetricKey, aad: String) throws -> Data {
        guard let ivData = fromBase64URL(iv), ivData.count == 12,
              let ctData = fromBase64URL(ct), ctData.count >= 16 else { throw CryptoError.invalidCiphertext }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: try AES.GCM.Nonce(data: ivData),
                ciphertext: ctData.dropLast(16),
                tag: ctData.suffix(16)
            )
            return try AES.GCM.open(box, using: key, authenticating: Data(aad.utf8))
        } catch {
            throw CryptoError.invalidCiphertext
        }
    }

    // MARK: - Direct messages

    public struct PeerKey: Equatable, Sendable {
        public let userId: String
        public let kid: String
        public let jwk: PublicJWK

        public init(userId: String, kid: String, jwk: PublicJWK) {
            self.userId = userId
            self.kid = kid
            self.jwk = jwk
        }
    }

    public static func encryptDM(
        plaintext: String,
        senderId: String,
        identity: Identity,
        recipient: PeerKey,
        kind: String
    ) throws -> String {
        let key = try deriveKey(
            privateKey: identity.privateKey,
            peer: recipient.jwk,
            info: dmInfo(userA: senderId, kidA: identity.kid, userB: recipient.userId, kidB: recipient.kid)
        )
        let sealed = try seal(Data(plaintext.utf8), key: key, aad: dmAAD(sender: senderId, recipient: recipient.userId, kind: kind))
        return "\(dmPrefix)\(identity.kid).\(recipient.kid).\(sealed.iv).\(sealed.ct)"
    }

    public struct DMEnvelope: Equatable, Sendable {
        public let senderKid: String
        public let recipientKid: String
        public let iv: String
        public let ct: String
    }

    public static func parseDM(_ body: String) -> DMEnvelope? {
        guard body.hasPrefix(dmPrefix) else { return nil }
        let parts = body.dropFirst(dmPrefix.count).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return nil }
        return DMEnvelope(senderKid: parts[0], recipientKid: parts[1], iv: parts[2], ct: parts[3])
    }

    /// Decrypts a DM for `myId` (sender or recipient). `peer` must carry the other side's key for the matching kid.
    public static func decryptDM(
        body: String,
        senderId: String,
        recipientId: String,
        kind: String,
        myId: String,
        identity: Identity,
        peer: PeerKey
    ) throws -> String {
        guard let env = parseDM(body) else { throw CryptoError.invalidCiphertext }
        let iAmSender = senderId == myId
        guard identity.kid == (iAmSender ? env.senderKid : env.recipientKid) else { throw CryptoError.invalidKey }
        let key = try deriveKey(
            privateKey: identity.privateKey,
            peer: peer.jwk,
            info: dmInfo(userA: myId, kidA: identity.kid, userB: peer.userId, kidB: peer.kid)
        )
        let plain = try open(iv: env.iv, ct: env.ct, key: key, aad: dmAAD(sender: senderId, recipient: recipientId, kind: kind))
        guard let text = String(data: plain, encoding: .utf8) else { throw CryptoError.invalidCiphertext }
        return text
    }

    // MARK: - Group keys (Lumi `Po`, `Bo`, `Vo`)

    public static func groupWrapInfo(groupId: String, epoch: Int, recipientId: String, wrapperKid: String, recipientKid: String) -> String {
        "gk|\(groupId)|\(epoch)|\(recipientId)|\(wrapperKid)|\(recipientKid)"
    }

    public static func wrapGroupKey(
        raw: Data,
        wrapper: Identity,
        recipient: PeerKey,
        groupId: String,
        epoch: Int
    ) throws -> String {
        let key = try deriveKey(
            privateKey: wrapper.privateKey,
            peer: recipient.jwk,
            info: groupWrapInfo(groupId: groupId, epoch: epoch, recipientId: recipient.userId, wrapperKid: wrapper.kid, recipientKid: recipient.kid)
        )
        let sealed = try seal(raw, key: key, aad: "gk|\(groupId)|\(epoch)|\(recipient.userId)")
        return "\(sealed.iv).\(sealed.ct)"
    }

    public static func unwrapGroupKey(
        wrapped: String,
        myId: String,
        identity: Identity,
        wrapperKid: String,
        wrapperJwk: PublicJWK,
        groupId: String,
        epoch: Int
    ) throws -> Data {
        let parts = wrapped.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { throw CryptoError.invalidCiphertext }
        let key = try deriveKey(
            privateKey: identity.privateKey,
            peer: wrapperJwk,
            info: groupWrapInfo(groupId: groupId, epoch: epoch, recipientId: myId, wrapperKid: wrapperKid, recipientKid: identity.kid)
        )
        let raw = try open(iv: parts[0], ct: parts[1], key: key, aad: "gk|\(groupId)|\(epoch)|\(myId)")
        guard raw.count == 32 else { throw CryptoError.notAGroupKey }
        return raw
    }

    public static func encryptGroup(plaintext: String, groupKey: Data, groupId: String, senderId: String, kind: String, epoch: Int) throws -> String {
        let sealed = try seal(
            Data(plaintext.utf8),
            key: SymmetricKey(data: groupKey),
            aad: groupAAD(groupId: groupId, sender: senderId, kind: kind, epoch: epoch)
        )
        return "\(groupPrefix)\(epoch).\(sealed.iv).\(sealed.ct)"
    }

    public static func parseGroupEpoch(_ body: String) -> Int? {
        guard body.hasPrefix(groupPrefix) else { return nil }
        let parts = body.dropFirst(groupPrefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return Int(parts[0])
    }

    public static func decryptGroup(body: String, groupKey: Data, groupId: String, senderId: String, kind: String) throws -> String {
        guard body.hasPrefix(groupPrefix) else { throw CryptoError.invalidCiphertext }
        let parts = body.dropFirst(groupPrefix.count).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let epoch = Int(parts[0]) else { throw CryptoError.invalidCiphertext }
        let plain = try open(
            iv: parts[1], ct: parts[2],
            key: SymmetricKey(data: groupKey),
            aad: groupAAD(groupId: groupId, sender: senderId, kind: kind, epoch: epoch)
        )
        guard let text = String(data: plain, encoding: .utf8) else { throw CryptoError.invalidCiphertext }
        return text
    }

    // MARK: - Media (photos in `chat-media`, AAD "waypoint-media-v1")

    public static func encryptMedia(_ bytes: Data) throws -> (key: String, iv: String, ciphertext: Data) {
        let raw = try secureRandomBytes(32)
        let sealed = try seal(bytes, key: SymmetricKey(data: raw), aad: mediaAAD)
        guard let ct = fromBase64URL(sealed.ct) else { throw CryptoError.invalidCiphertext }
        return (base64URL(raw), sealed.iv, ct)
    }

    public static func decryptMedia(_ ciphertext: Data, key: String, iv: String) throws -> Data {
        guard let raw = fromBase64URL(key), raw.count == 32 else { throw CryptoError.invalidKey }
        return try open(iv: iv, ct: base64URL(ciphertext), key: SymmetricKey(data: raw), aad: mediaAAD)
    }

    // MARK: - Passphrase backup (Lumi `Uo`/`Wo`/`Go`: PBKDF2-SHA256 600k, NFKC)

    public struct Backup: Codable, Equatable, Sendable {
        public let kid: String
        public let salt: String
        public let iterations: Int
        public let iv: String
        public let blob: String

        public init(kid: String, salt: String, iterations: Int, iv: String, blob: String) {
            self.kid = kid
            self.salt = salt
            self.iterations = iterations
            self.iv = iv
            self.blob = blob
        }
    }

    public static func pbkdf2Key(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        guard iterations >= minBackupIterations,
              iterations <= maxBackupIterations,
              !salt.isEmpty else {
            throw CryptoError.invalidIterations
        }
        let password = Array(passphrase.precomposedStringWithCompatibilityMapping.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let saltBytes = [UInt8](salt)
        let status: Int32 = password.withUnsafeBufferPointer { pw in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pw.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: Int8.self) },
                password.count,
                saltBytes,
                saltBytes.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(iterations),
                &derived,
                derived.count
            )
        }
        guard status == Int32(kCCSuccess) else {
            throw CryptoError.keyDerivationFailed(status)
        }
        return SymmetricKey(data: Data(derived))
    }

    public static func makeBackup(identity: Identity, passphrase: String, iterations: Int = backupIterations) throws -> Backup {
        let salt = try secureRandomBytes(16)
        let key = try pbkdf2Key(passphrase: passphrase, salt: salt, iterations: iterations)
        let json = try JSONEncoder().encode(identity.privateJWK)
        let sealed = try seal(json, key: key, aad: "backup|\(identity.kid)")
        return Backup(kid: identity.kid, salt: base64URL(salt), iterations: iterations, iv: sealed.iv, blob: sealed.ct)
    }

    public static func restoreBackup(_ backup: Backup, passphrase: String) throws -> Identity {
        guard backup.iterations >= minBackupIterations,
              backup.iterations <= maxBackupIterations else {
            throw CryptoError.invalidIterations
        }
        guard let salt = fromBase64URL(backup.salt), !salt.isEmpty else { throw CryptoError.invalidCiphertext }
        let key = try pbkdf2Key(passphrase: passphrase, salt: salt, iterations: backup.iterations)
        let plain: Data
        do {
            plain = try open(iv: backup.iv, ct: backup.blob, key: key, aad: "backup|\(backup.kid)")
        } catch {
            throw CryptoError.wrongPassphrase
        }
        guard let jwk = try? JSONDecoder().decode([String: SocialJSONValue].self, from: plain),
              let d = jwk["d"]?.stringValue, let raw = fromBase64URL(d),
              let priv = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) else {
            throw CryptoError.invalidKey
        }
        let identity = Identity(privateKey: priv)
        guard identity.kid == backup.kid else { throw CryptoError.backupKeyMismatch }
        return identity
    }

    // MARK: - Safety number (Lumi `Ko`): 1024× SHA-512, 12 groups of 5 digits

    public static func safetyNumber(userA: String, jwkA: PublicJWK, userB: String, jwkB: PublicJWK) -> [String] {
        let pair = [(userA, jwkA), (userB, jwkB)].sorted { $0.0 < $1.0 }
        var digest = Data("waypoint-safety|\(pair[0].0)|\(pair[0].1.x)|\(pair[0].1.y)|\(pair[1].0)|\(pair[1].1.x)|\(pair[1].1.y)".utf8)
        for _ in 0..<1024 {
            digest = Data(SHA512.hash(data: digest))
        }
        let b = [UInt8](digest)
        return (0..<12).map { i in
            let t = UInt64(UInt32(b[i * 5]) << 24 | UInt32(b[i * 5 + 1]) << 16 | UInt32(b[i * 5 + 2]) << 8 | UInt32(b[i * 5 + 3]))
            let value = (t * 256 + UInt64(b[i * 5 + 4])) % 100_000
            return String(format: "%05llu", value)
        }
    }
}
