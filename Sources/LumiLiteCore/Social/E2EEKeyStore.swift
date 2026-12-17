@preconcurrency import CryptoKit
import Foundation
import Security

/// Where this device keeps its E2EE identity (Lumi: IndexedDB `waypoint-e2ee/identity`, keyed by user id).
/// Lumi Lite keeps the private key only in the macOS Keychain, never in UserDefaults or plain files.
public protocol E2EEKeyStore: Sendable {
    func load(userId: String) throws -> E2EECrypto.Identity?
    func save(_ identity: E2EECrypto.Identity, userId: String) throws
    func delete(userId: String) throws
    func deleteAll() throws
}

public final class KeychainE2EEKeyStore: E2EEKeyStore, @unchecked Sendable {
    public static let defaultService = "com.lumilite.e2ee"
    private let service: String

    public init(service: String = KeychainE2EEKeyStore.defaultService) {
        self.service = service
    }

    private func baseQuery(_ userId: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        if let userId { q[kSecAttrAccount as String] = userId }
        return q
    }

    public func load(userId: String) throws -> E2EECrypto.Identity? {
        var q = baseQuery(userId)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw SocialError.keychainError(status) }
        guard let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: data) else { return nil }
        return E2EECrypto.Identity(privateKey: key)
    }

    public func save(_ identity: E2EECrypto.Identity, userId: String) throws {
        let data = identity.privateKey.rawRepresentation
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(baseQuery(userId) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(userId)
            add.merge(update) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SocialError.keychainError(status) }
    }

    public func delete(userId: String) throws {
        let status = SecItemDelete(baseQuery(userId) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SocialError.keychainError(status) }
    }

    public func deleteAll() throws {
        var q = baseQuery(nil)
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SocialError.keychainError(status) }
    }
}

/// Test double.
public final class InMemoryE2EEKeyStore: E2EEKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]

    public init() {}

    public func load(userId: String) throws -> E2EECrypto.Identity? {
        lock.withLock { keys[userId] }.flatMap { try? P256.KeyAgreement.PrivateKey(rawRepresentation: $0) }.map(E2EECrypto.Identity.init)
    }

    public func save(_ identity: E2EECrypto.Identity, userId: String) throws {
        lock.withLock { keys[userId] = identity.privateKey.rawRepresentation }
    }

    public func delete(userId: String) throws {
        _ = lock.withLock { keys.removeValue(forKey: userId) }
    }

    public func deleteAll() throws {
        lock.withLock { keys.removeAll() }
    }

    public var count: Int { lock.withLock { keys.count } }
}
