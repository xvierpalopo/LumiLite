import Foundation

/// Campus token stores that skip the Keychain when nothing was ever saved for that service.
/// Campus providers restore their tokens after `init` (`CampusCredentialRestore`); with these, a user who never connected
/// (or disconnected) triggers no Keychain query at launch.
public final class GatedLMSTokenStore: LMSTokenStore, @unchecked Sendable {
    private let base: any LMSTokenStore
    private let flags: KeychainPresenceFlags

    public init(base: any LMSTokenStore = KeychainLMSTokenStore(), flags: KeychainPresenceFlags = KeychainPresenceFlags()) {
        self.base = base
        self.flags = flags
    }

    private func key(_ campus: CampusProfile) -> String {
        KeychainPresenceFlags.campusKey("com.lumilite.lms." + campus.rawValue, "moodle_token")
    }

    public func save(_ credentials: LMSStoredCredentials, for campus: CampusProfile) throws {
        try base.save(credentials, for: campus)
        flags.set(key(campus), present: true)
    }

    public func load(for campus: CampusProfile) throws -> LMSStoredCredentials? {
        try flags.gatedLoad(key(campus)) { try base.load(for: campus) }
    }

    public func delete(for campus: CampusProfile) throws {
        try base.delete(for: campus)
        flags.set(key(campus), present: false)
    }
}

public final class GatedScheduleCredentialStore: ScheduleCredentialStore, @unchecked Sendable {
    private let base: any ScheduleCredentialStore
    private let flags: KeychainPresenceFlags

    public init(base: any ScheduleCredentialStore = KeychainScheduleCredentialStore(), flags: KeychainPresenceFlags = KeychainPresenceFlags()) {
        self.base = base
        self.flags = flags
    }

    public func save(_ data: Data, service: String, account: String) throws {
        try base.save(data, service: service, account: account)
        flags.set(KeychainPresenceFlags.campusKey(service, account), present: true)
    }

    public func load(service: String, account: String) throws -> Data? {
        try flags.gatedLoad(KeychainPresenceFlags.campusKey(service, account)) { try base.load(service: service, account: account) }
    }

    public func delete(service: String, account: String) throws {
        try base.delete(service: service, account: account)
        flags.set(KeychainPresenceFlags.campusKey(service, account), present: false)
    }
}

/// The app builds every campus provider here so all of them share the gated stores.
@MainActor
public enum CampusProviderFactory {
    public static func uiLMS(facultyMode: UIFacultyMode) -> UIAggregatedLMSProvider {
        UIAggregatedLMSProvider(
            scele: SceleUIProvider(tokenStore: GatedLMSTokenStore(), credentialRestore: .background),
            emas3: Emas3UIProvider(credentialStore: GatedScheduleCredentialStore(), credentialRestore: .background),
            defaultFacultyMode: facultyMode
        )
    }

    public static func ugmLMS() -> MoodleLMSProvider {
        ElokUGMProvider(tokenStore: GatedLMSTokenStore(), credentialRestore: .background)
    }

    public static func itbLMS() -> ITBAggregatedLMSProvider {
        ITBAggregatedLMSProvider(campus: .itb, edunex: EdunexITBProvider(campus: .itb, credentialStore: GatedScheduleCredentialStore(), credentialRestore: .background))
    }

    public static func schedule(for campus: CampusProfile) -> any ScheduleProvider {
        switch campus {
        case .ui: return SlcmUIProvider(credentialStore: GatedScheduleCredentialStore(), credentialRestore: .background)
        case .ugm: return SimasterUGMProvider(credentialStore: GatedScheduleCredentialStore(), credentialRestore: .background)
        case .itb: return SixITBScheduleProvider(campus: .itb, credentialStore: GatedScheduleCredentialStore(), credentialRestore: .background)
        }
    }
}

/// How a campus provider reads its stored token at `init`.
/// `.background` (the app): the offline cache is restored synchronously, the Keychain is read
/// on a detached utility task and applied on the main actor, so `init` never blocks on
/// `SecItemCopyMatching` (or a `SecurityAgent` prompt). `.immediate`: tests / in-memory stores.
public enum CampusCredentialRestore: Sendable {
    case immediate
    case background
}

enum CampusKeychainRead {
    static func offMain<T: Sendable>(_ read: @escaping @Sendable () -> T?) async -> T? {
        await Task.detached(priority: .utility) { read() }.value
    }

    static func offMainThrowing<T: Sendable>(_ read: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .utility) { try read() }.value
    }
}
