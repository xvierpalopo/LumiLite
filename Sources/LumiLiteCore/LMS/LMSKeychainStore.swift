import Foundation
import Security

public struct LMSStoredCredentials: Codable, Equatable, Sendable {
    public let token: String
    public let accountLabel: String
    public let userId: Int?
    public let fullName: String?

    public init(
        token: String,
        accountLabel: String,
        userId: Int? = nil,
        fullName: String? = nil
    ) {
        self.token = token
        self.accountLabel = accountLabel
        self.userId = userId
        self.fullName = fullName
    }
}

public enum LMSTokenStoreError: LocalizedError, Equatable, Sendable {
    case encodingFailed
    case keychainStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Unable to encode LMS credentials for Keychain storage."
        case .keychainStatus(let status):
            return "macOS Keychain operation failed (status \(status))."
        }
    }
}

public protocol LMSTokenStore: Sendable {
    func save(_ credentials: LMSStoredCredentials, for campus: CampusProfile) throws
    func load(for campus: CampusProfile) throws -> LMSStoredCredentials?
    func delete(for campus: CampusProfile) throws
}

/// Stores Moodle Web Services tokens securely in the macOS Keychain,
/// strictly isolated per CampusProfile (`.ui` vs `.ugm`).
public final class KeychainLMSTokenStore: LMSTokenStore {
    private let servicePrefix: String
    private let accountKey = "moodle_token"

    public init(servicePrefix: String = "com.lumilite.lms") {
        self.servicePrefix = servicePrefix
    }

    private func serviceName(for campus: CampusProfile) -> String {
        "\(servicePrefix).\(campus.rawValue)"
    }

    public func save(_ credentials: LMSStoredCredentials, for campus: CampusProfile) throws {
        guard let data = try? JSONEncoder().encode(credentials) else {
            throw LMSTokenStoreError.encodingFailed
        }

        let service = serviceName(for: campus)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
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
                throw LMSTokenStoreError.keychainStatus(addStatus)
            }
            return
        }

        throw LMSTokenStoreError.keychainStatus(updateStatus)
    }

    public func load(for campus: CampusProfile) throws -> LMSStoredCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(for: campus),
            kSecAttrAccount as String: accountKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw LMSTokenStoreError.keychainStatus(status)
        }
        guard let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(LMSStoredCredentials.self, from: data)
    }

    public func delete(for campus: CampusProfile) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(for: campus),
            kSecAttrAccount as String: accountKey
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LMSTokenStoreError.keychainStatus(status)
        }
    }
}

/// Thread-safe in-memory token store for deterministic unit testing without touching macOS Keychain.
public final class InMemoryLMSTokenStore: LMSTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CampusProfile: LMSStoredCredentials] = [:]

    public init() {}

    public func save(_ credentials: LMSStoredCredentials, for campus: CampusProfile) throws {
        lock.lock()
        storage[campus] = credentials
        lock.unlock()
    }

    public func load(for campus: CampusProfile) throws -> LMSStoredCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return storage[campus]
    }

    public func delete(for campus: CampusProfile) throws {
        lock.lock()
        storage.removeValue(forKey: campus)
        lock.unlock()
    }
}
