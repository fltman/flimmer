import CryptoKit
import Foundation

/// Where secrets are kept: the Keychain.
public protocol LocalSecretStore: Sendable {
    func get(_ account: String) -> String?
    func set(_ value: String, for account: String) throws
    func remove(_ account: String)
}

extension Keychain: LocalSecretStore {}

/// The user's own AI provider keys in local mode.
///
/// They live in Flimmer's Keychain and nowhere else: one item per provider, all kept the same
/// way (`Keychain`: the build's own service, `kSecAttrAccessibleAfterFirstUnlock`). When the
/// helper is launched they are read and handed to it in its environment, in memory; they are
/// never written to a file, to the settings or to the database, and never logged. (In server
/// mode keys belong to the workspace and are stored on the server, as before.)
public struct LocalAIKeys: Sendable {
    /// The providers whose features work from the helper on this Mac (videoproducer
    /// `docs/STANDALONE.md`, "AI providers"; the register's services, `ServiceRegistry`). A
    /// provider whose feature cannot work there has no case and so no field: Replicate was
    /// removed (2026-11-17); the text services came with the common text interface the same day. A Replicate key stored before stays in
    /// the Keychain (`local-ai-key.replicate`) untouched; nothing reads it or hands it on.
    public enum Provider: String, Sendable, CaseIterable, Identifiable {
        case openRouter, fal, openAI, elevenLabs, anthropic, xai, google, berget, grunden, hedra

        public var id: String { rawValue }

        /// The same provider as the workspace settings and the model catalogue name it.
        public var apiProvider: APIProvider {
            switch self {
            case .openRouter: .openrouter
            case .fal: .fal
            case .openAI: .openai
            case .elevenLabs: .elevenlabs
            case .anthropic: .anthropic
            case .xai: .xai
            case .google: .googleAI
            case .berget: .berget
            case .grunden: .grunden
            case .hedra: .hedra
            }
        }

        public init?(_ provider: APIProvider) {
            guard let match = Self.allCases.first(where: { $0.apiProvider == provider }) else { return nil }
            self = match
        }

        public var title: String { apiProvider.title }

        /// What in Flimmer uses the key, in one line (the settings row).
        public var usage: String {
            switch self {
            case .openRouter: L("localKeys.usedFor.openRouter")
            case .fal: L("localKeys.usedFor.fal.lipsync")
            case .openAI: L("localKeys.usedFor.openAI")
            case .elevenLabs: L("localKeys.usedFor.elevenLabs")
            case .google: L("localKeys.usedFor.google")
            case .hedra: L("localKeys.usedFor.hedra")
            case .anthropic, .xai, .berget, .grunden: L("localKeys.usedFor.text")
            }
        }

        /// The environment variables the server reads the key from. Different parts of the
        /// server read fal's key under different names, so it gets both.
        public var environmentNames: [String] {
            switch self {
            case .openRouter: ["OPENROUTER_API_KEY"]
            case .fal: ["FAL_KEY", "FAL_API_KEY"]
            case .openAI: ["OPENAI_API_KEY"]
            case .elevenLabs: ["ELEVENLABS_API_KEY"]
            case .anthropic: ["ANTHROPIC_API_KEY"]
            case .xai: ["XAI_API_KEY"]
            case .google: ["GOOGLE_AI_API_KEY", "GOOGLE_API_KEY"]
            case .berget: ["BERGET_API_KEY"]
            case .grunden: ["GRUNDEN_API_KEY"]
            case .hedra: ["HEDRA_API_KEY"]
            }
        }

        /// The start every key of the provider has, which says nothing about the key itself.
        var publicPrefix: String? {
            switch self {
            case .openRouter: "sk-or-"
            case .openAI: "sk-"
            case .elevenLabs: "sk_"
            case .fal, .anthropic, .xai, .google, .berget, .grunden, .hedra: nil
            }
        }

        var account: String { "local-ai-key.\(rawValue)" }
    }

    private let keychain: any LocalSecretStore

    /// `store`: Flimmer's Keychain by default (a test passes its own).
    public init(store: any LocalSecretStore = Keychain()) { self.keychain = store }

    public func key(for provider: Provider) -> String? {
        guard let value = keychain.get(provider.account)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    public func hasKey(for provider: Provider) -> Bool { key(for: provider) != nil }

    /// Stores the key, or removes it when `value` is nil or blank.
    public func set(_ value: String?, for provider: Provider) throws {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { keychain.remove(provider.account) } else { try keychain.set(trimmed, for: provider.account) }
    }

    /// Several keys at once (the settings pane saves every field that was filled in): each is
    /// stored or, when nil or blank, removed. The running helper is then handed all of them
    /// (`LocalServer.handKeys`); nothing is restarted.
    public func set(_ changes: [Provider: String?]) throws {
        for provider in Provider.allCases {
            guard let change = changes[provider] else { continue }
            try set(change, for: provider)
        }
    }

    /// Which providers have a key: names only, for the settings, the missing-key check and the
    /// agent API's status. Never a key.
    public func stored() -> Set<Provider> { Set(Provider.allCases.filter(hasKey)) }

    /// What the helper gets at launch: the variables of each stored key. Every provider variable
    /// the server knows is set, to an empty string when there is no key, so nothing from the
    /// surrounding environment can reach the helper.
    public func environment() -> [String: String] {
        var env = Dictionary(uniqueKeysWithValues: Self.clearedVariables.map { ($0, "") })
        for provider in Provider.allCases {
            guard let key = key(for: provider) else { continue }
            for name in provider.environmentNames { env[name] = key }
        }
        return env
    }

    /// What the RUNNING helper is handed when a key was added, changed or removed (`PUT
    /// /local/keys`): every provider by the name the server knows it under, with its key or nil
    /// (the helper then forgets the one it had). In memory only, like `environment()`.
    public func handover() -> [String: String?] {
        Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0.apiProvider.rawValue, key(for: $0)) })
    }

    /// Every provider key variable the server reads or once read (a removed provider's too, so
    /// that nothing from the surrounding environment reaches the helper).
    public static let clearedVariables = [
        "OPENROUTER_API_KEY", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "FAL_KEY", "FAL_API_KEY", "REPLICATE_API_TOKEN",
        "GOOGLE_API_KEY", "GOOGLE_AI_API_KEY", "ELEVENLABS_API_KEY", "XAI_API_KEY", "BERGET_API_KEY", "GRUNDEN_API_KEY", "HEDRA_API_KEY",
    ]

    /// A fingerprint of a helper environment's key variables, to tell whether the keys the
    /// running helper holds are still the stored ones. A SHA-256, kept in memory only: a key
    /// cannot be read back from it.
    public static func fingerprint(_ environment: [String: String]) -> String {
        var hash = SHA256()
        for name in clearedVariables.sorted() {
            hash.update(data: Data(name.utf8))
            hash.update(data: Data([0]))
            hash.update(data: Data((environment[name] ?? "").utf8))
            hash.update(data: Data([0]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// "sk-or-…1a2b" for the settings row: that a key is stored and how it ends, never the key.
    /// Shown are the provider's own public prefix, when the key has it, and the last four
    /// characters; a short value is all dots.
    public static func masked(_ key: String, for provider: Provider = .openRouter) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: 8) }
        let prefix = provider.publicPrefix.flatMap { key.hasPrefix($0) ? $0 : nil } ?? ""
        return "\(prefix)…\(key.suffix(4))"
    }

    /// For VoiceOver and scripts: "Nyckel sparad, slutar på 1a2b" or "Ingen nyckel sparad".
    public static func storedDescription(_ key: String?) -> String {
        guard let key else { return L("localKeys.stored.none") }
        return key.count > 10 ? L("localKeys.stored.endingIn", String(key.suffix(4))) : L("localKeys.stored")
    }
}
