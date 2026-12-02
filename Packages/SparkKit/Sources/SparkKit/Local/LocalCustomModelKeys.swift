import Foundation

/// The keys of the user's own (custom, BYOK) models in local mode.
///
/// They live in Flimmer's Keychain like the provider keys (`LocalAIKeys`), one item per model,
/// and NEVER in the local database: the helper's `custom_models.api_key` is empty, and the app
/// hands the running helper each key (`LocalServer.handKeys`). A key an older version left in
/// the database is moved here when the helper starts and the column is emptied (the scrub,
/// `LocalServer.syncKeys`). In server mode a custom model's key belongs to the workspace and is
/// stored, sealed, on the server.
///
/// The item's account is `custom-model.<the model's id>`, in the build's own Keychain service
/// (the app's bundle id), next to `local-ai-key.<provider>`.
public struct LocalCustomModelKeys: Sendable {
    private let keychain: any LocalSecretStore
    /// False in a run that keeps its secrets in memory (`-ai.noKeychain`): nothing stored here
    /// outlives the run, so a key must not be taken out of the database for it.
    public let durable: Bool

    /// `store`: Flimmer's Keychain by default (a test passes its own).
    public init(store: any LocalSecretStore = Keychain(), durable: Bool = !KeychainSwitch.memoryOnly) {
        self.keychain = store
        self.durable = durable
    }

    /// Keeps nothing and moves nothing (the default of a `LocalServer.Configuration` made
    /// without one, as in tests that are not about keys).
    public static var none: LocalCustomModelKeys { LocalCustomModelKeys(store: NoSecrets(), durable: false) }

    static func account(_ modelId: String) -> String { "custom-model.\(modelId.lowercased())" }

    public func key(for modelId: String) -> String? {
        guard let value = keychain.get(Self.account(modelId))?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// Stores the key, or removes it when `value` is nil or blank.
    public func set(_ value: String?, for modelId: String) throws {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { keychain.remove(Self.account(modelId)) } else { try keychain.set(trimmed, for: Self.account(modelId)) }
    }

    public func remove(_ modelId: String) { keychain.remove(Self.account(modelId)) }

    /// THE SCRUB's first half: the keys the helper found in its database go into the Keychain.
    /// Returns the ids whose key is now SAFELY here (stored and read back the same): only
    /// those may be emptied from the database. Nothing is returned in a run that keeps its
    /// secrets in memory, so nothing is emptied then. A model that already has a key here
    /// keeps it (the Keychain's is the newer) and counts as safe.
    public func adopt(_ found: [String: String]) -> [String] {
        guard durable else { return [] }
        var safe: [String] = []
        for (modelId, value) in found.sorted(by: { $0.key < $1.key }) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if key(for: modelId) == nil { try? set(trimmed, for: modelId) }
            if key(for: modelId) != nil { safe.append(modelId) }
        }
        return safe
    }

    /// What the running helper is handed: the key of each of these models that has one here.
    public func handover(for modelIds: [String]) -> [String: String?] {
        var keys: [String: String?] = [:]
        for id in modelIds { if let key = key(for: id) { keys[id] = key } }
        return keys
    }
}

/// The helper's settings encryption key in local mode (`SETTINGS_ENCRYPTION_KEY`).
///
/// A server seals the keys it stores with a key from its environment (videoproducer
/// `docs/SECRETS.md`). The app's helper stores no key at all, but it is given one all the
/// same, so that nothing a later version stores is ever in plain text: 32 random bytes, made
/// the first time local mode starts, kept in the Keychain (account `settings-encryption-key`)
/// and handed to the helper in its environment. Never logged, never written to a file.
public struct LocalEncryptionKey: Sendable {
    public static let account = "settings-encryption-key"
    public static let environmentName = "SETTINGS_ENCRYPTION_KEY"
    private let keychain: any LocalSecretStore

    public init(store: any LocalSecretStore = Keychain()) { self.keychain = store }

    /// True for 32 bytes as base64.
    static func isValid(_ value: String) -> Bool { Data(base64Encoded: value)?.count == 32 }

    /// The stored key, or a new one (stored before it is returned). Nil when the Keychain
    /// refuses to keep one: the helper is then started without it, as a server without the
    /// variable (it stores nothing that would need it).
    public func loadOrCreate() -> String? {
        if let stored = keychain.get(Self.account), Self.isValid(stored) { return stored }
        var bytes = [UInt8](repeating: 0, count: 32)
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max, using: &generator) }
        let made = Data(bytes).base64EncodedString()
        guard (try? keychain.set(made, for: Self.account)) != nil, keychain.get(Self.account) == made else { return nil }
        return made
    }

    /// The helper's environment for it: the variable, or nothing.
    public func environment() -> [String: String] {
        loadOrCreate().map { [Self.environmentName: $0] } ?? [:]
    }
}
