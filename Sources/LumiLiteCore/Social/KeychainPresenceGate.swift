import Foundation

/// Non-secret `UserDefaults` hints that say whether a Keychain item was ever stored.
/// A signed-out or brand-new user never touches the Keychain at launch, so a re-signed dev
/// build cannot raise a `SecurityAgent` prompt for an item that does not exist.
/// No flag yet (users from before this existed) = unknown: one real read decides it.
public struct KeychainPresenceFlags: @unchecked Sendable {
    public enum State: Equatable, Sendable { case present, absent, unknown }

    public static let socialSessionKey = "hasStoredSocialSession"
    static let e2eePrefix = "hasStoredE2EEKey."
    static let campusPrefix = "hasStoredCampusCredential."

    private final class LockBox: @unchecked Sendable {
        let lock = NSRecursiveLock()
    }

    private let defaults: UserDefaults
    private let lockBox = LockBox()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func state(_ key: String) -> State {
        lockBox.lock.lock()
        defer { lockBox.lock.unlock() }
        guard defaults.object(forKey: key) != nil else { return .unknown }
        return defaults.bool(forKey: key) ? .present : .absent
    }

    public func set(_ key: String, present: Bool) {
        lockBox.lock.lock()
        defer { lockBox.lock.unlock() }
        defaults.set(present, forKey: key)
    }

    public func clear(prefix: String) {
        lockBox.lock.lock()
        defer { lockBox.lock.unlock() }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.set(false, forKey: key)
        }
    }

    /// Reads through `load` only when an item may exist, and records what it found.
    /// Errors (denied prompt, locked keychain) leave the flag untouched.
    public func gatedLoad<T>(_ key: String, _ load: () throws -> T?) rethrows -> T? {
        lockBox.lock.lock()
        defer { lockBox.lock.unlock() }
        if state(key) == .absent { return nil }
        let value = try load()
        set(key, present: value != nil)
        return value
    }

    public static func e2eeKey(userId: String) -> String { e2eePrefix + userId }
    public static func campusKey(_ service: String, _ account: String) -> String { campusPrefix + service + "|" + account }
}

/// `SocialSessionStore` that skips the Keychain when no session was ever saved (or after logout).
public final class GatedSocialSessionStore: SocialSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private let base: any SocialSessionStore
    private let flags: KeychainPresenceFlags

    public init(base: any SocialSessionStore = KeychainSocialSessionStore(), flags: KeychainPresenceFlags = KeychainPresenceFlags()) {
        self.base = base
        self.flags = flags
    }

    public func save(_ session: SocialSession) throws {
        lock.lock()
        defer { lock.unlock() }
        try base.save(session)
        flags.set(KeychainPresenceFlags.socialSessionKey, present: true)
    }

    public func load() throws -> SocialSession? {
        lock.lock()
        defer { lock.unlock() }
        return try flags.gatedLoad(KeychainPresenceFlags.socialSessionKey) { try base.load() }
    }

    public func delete() throws {
        lock.lock()
        defer { lock.unlock() }
        try base.delete()
        flags.set(KeychainPresenceFlags.socialSessionKey, present: false)
    }
}

/// `E2EEKeyStore` with a presence flag per user id.
public final class GatedE2EEKeyStore: E2EEKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private let base: any E2EEKeyStore
    private let flags: KeychainPresenceFlags

    public init(base: any E2EEKeyStore = KeychainE2EEKeyStore(), flags: KeychainPresenceFlags = KeychainPresenceFlags()) {
        self.base = base
        self.flags = flags
    }

    public func load(userId: String) throws -> E2EECrypto.Identity? {
        lock.lock()
        defer { lock.unlock() }
        return try flags.gatedLoad(KeychainPresenceFlags.e2eeKey(userId: userId)) { try base.load(userId: userId) }
    }

    public func save(_ identity: E2EECrypto.Identity, userId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try base.save(identity, userId: userId)
        flags.set(KeychainPresenceFlags.e2eeKey(userId: userId), present: true)
    }

    public func delete(userId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try base.delete(userId: userId)
        flags.set(KeychainPresenceFlags.e2eeKey(userId: userId), present: false)
    }

    public func deleteAll() throws {
        lock.lock()
        defer { lock.unlock() }
        try base.deleteAll()
        flags.clear(prefix: KeychainPresenceFlags.e2eePrefix)
    }
}
