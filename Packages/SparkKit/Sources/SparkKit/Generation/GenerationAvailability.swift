import Foundation

/// Display names for the provider ids the model catalogue uses ("openai", "fal-ai", …).
public enum ProviderName {
    /// The workspace key a catalogue provider id needs, if it is one of the known providers.
    /// ("replicate" is none since it was removed.)
    public static func keyProvider(for provider: String) -> APIProvider? {
        // A price's source names the provider's list ("fal-api", "openrouter-api"), and a
        // generation from before 2026-11-17 its video provider ("fal-video", "sora").
        switch provider.lowercased().replacingOccurrences(of: "-", with: "_") {
        case "fal", "fal_ai", "falai", "fal_api", "fal_video": .fal
        case "openai", "sora": .openai
        case "openrouter", "openrouter_api": .openrouter
        case "elevenlabs": .elevenlabs
        case "google", "google_ai", "googleai", "gemini": .googleAI
        case "hedra": .hedra
        default: nil
        }
    }

    /// "OpenAI" for "openai", "fal.ai" for "fal-ai"; unknown ids are shown capitalised.
    public static func display(_ provider: String) -> String {
        if let known = keyProvider(for: provider) { return known.title }
        switch provider.lowercased() {
        case "custom": return L("provider.display.custom")
        case "comfyui": return "ComfyUI"
        case "": return L("provider.display.other")
        default: return provider.prefix(1).uppercased() + provider.dropFirst()
        }
    }
}

/// Whether the workspace can generate with a model, judged from data the app already has:
/// the model catalogue and the workspace's stored API keys.
public enum GenerationAvailability: Sendable, Hashable {
    case ready
    /// The catalogue offers no model of the wanted kind.
    case noModels
    /// The workspace has no key for the selected model's provider.
    case missingKey(APIProvider)
    /// The workspace has no API key at all.
    case noKeys

    public var isReady: Bool { self == .ready }

    /// Short text for the prompt bar; nil when ready.
    public var message: String? {
        switch self {
        case .ready: nil
        case .noModels: L("generation.blocked.noModels")
        case .noKeys: L("generation.blocked.noKeys")
        case .missingKey(let provider): L("generation.blocked.missingKey", provider.title)
        }
    }

    /// Whether this run's model catalog was put in by `-debugModelCatalog` (Debug builds only;
    /// always false in a Release build, which has neither the switch nor the catalog).
    public static var catalogIsInjected: Bool {
        #if DEBUG
        DebugModelCatalog.injected != nil
        #else
        false
        #endif
    }

    /// - Parameters:
    ///   - modelProvider: provider id of the selected model; nil when none is selected.
    ///   - hasModels: whether the catalogue offers any model of the wanted kind.
    ///   - apiKeys: the workspace's keys (provider → masked key); nil when they could not be
    ///     loaded, which is treated as ready so a failed settings request never blocks work.
    ///   - catalogInjected: DEBUG ONLY (`-debugModelCatalog`): the models come from a catalog put in
    ///     by a launch argument, not from the server, so the workspace's keys say nothing about
    ///     them. They count as available, so that a pass reaches the paid dialog with the
    ///     ordinary send button; nothing can be sent all the same (every request that starts
    ///     paid work is stopped in the app before it is built, `DebugModelCatalog.stops`).
    public static func evaluate(modelProvider: String?, hasModels: Bool, apiKeys: [String: String?]?,
                                catalogInjected: Bool = false) -> GenerationAvailability {
        guard hasModels else { return .noModels }
        if catalogInjected { return .ready }
        guard let apiKeys else { return .ready }
        func hasKey(_ provider: APIProvider) -> Bool {
            if let key = apiKeys[provider.rawValue] ?? nil { return !key.isEmpty }
            return false
        }
        guard let modelProvider else { return .ready }
        // Custom, ComfyUI and other providers without a workspace key are never blocked.
        guard let needed = ProviderName.keyProvider(for: modelProvider) else { return .ready }
        if hasKey(needed) { return .ready }
        // Gemini models are reachable through either a Google AI key or OpenRouter.
        if needed == .googleAI, hasKey(.openrouter) { return .ready }
        return APIProvider.allCases.contains(where: hasKey) ? .missingKey(needed) : .noKeys
    }
}
