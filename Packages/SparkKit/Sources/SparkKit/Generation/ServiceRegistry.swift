import Foundation

// THE REGISTER'S SERVICES, as the app shows them where a key is entered (the series' provider rules,
// rule 2: one list governs everything; rule 3: every BUILT service is shown, with its name and
// no marking in the list, and one that has never answered a real call says so under its key
// field; rule 8: the terms are shown there).
//
// The register is the server's `server/src/lib/model-registry.json` (videoproducer): its
// services and their models, with prices in the series' shape. The app carries the services
// part here, because the key fields are shown before (and without) a server, and the prices
// come with each model in `GET /api/ai/models`. `ServiceRegistryTests` compares this with the
// server's file when a server checkout is at hand (`VP`), and fails when the two part.

/// What a service is used for, as the register names it (`uses[].kind`).
public enum ServiceUse: String, Sendable, Hashable, CaseIterable {
    case image, video, upscale, lipsync, voice, text, portrait

    /// The use as the line under a key field names it, in a list ("bild, uppskalning och läppsynk").
    public var name: String {
        switch self {
        case .image: L("serviceUse.image")
        case .video: L("serviceUse.video")
        case .upscale: L("serviceUse.upscale")
        case .lipsync: L("serviceUse.lipsync")
        case .voice: L("serviceUse.voice")
        case .text: L("serviceUse.text")
        case .portrait: L("serviceUse.portrait")
        }
    }

    /// Whether the name is a plural ("röster", "talande porträtt"; "voices", "talking
    /// portraits"): a sentence about it alone then agrees with a plural.
    public var isPlural: Bool { self == .voice || self == .portrait }
}

/// One service of the register.
public struct RegisteredService: Sendable, Hashable {
    public struct Use: Sendable, Hashable {
        public var kind: ServiceUse
        /// True when a workspace's stored key is used for it (else only the server's own key is).
        public var workspaceKey: Bool
        /// Whether it has answered a real call from Flimmer (the register's evidence).
        public var tried: Bool
        public init(_ kind: ServiceUse, workspaceKey: Bool, tried: Bool) {
            self.kind = kind; self.workspaceKey = workspaceKey; self.tried = tried
        }
    }

    public var provider: APIProvider
    public var uses: [Use]
    /// Whether the service has answered a real call from Flimmer at all.
    public var tried: Bool { uses.contains(where: \.tried) }
    /// The links of its terms (rule 8), as the register has them.
    public var termsLinks: [URL]

    /// The service's id in the server's register (`google` for the Gemini API's key, which the
    /// workspace settings call `google_ai`).
    public var registerId: String { provider == .googleAI ? "google" : provider.rawValue }

    /// Whether a workspace's own key is used for anything: only then is it shown in the
    /// workspace's key tab (in local mode every key goes to the helper and is shown).
    public var hasWorkspaceUse: Bool { uses.contains(where: \.workspaceKey) }
}

public enum ServiceRegistry {
    /// The register's services, in the order the key fields show them. Kept like the server's
    /// `model-registry.json` (`ServiceRegistryTests`).
    public static let services: [RegisteredService] = [
        RegisteredService(provider: .openrouter,
                          uses: [.init(.image, workspaceKey: true, tried: true), .init(.text, workspaceKey: true, tried: true)],
                          termsLinks: []),
        RegisteredService(provider: .fal,
                          uses: [.init(.image, workspaceKey: true, tried: false), .init(.video, workspaceKey: true, tried: true),
                                 .init(.upscale, workspaceKey: true, tried: false), .init(.lipsync, workspaceKey: true, tried: false)],
                          termsLinks: [FalPrivacyText.termsURL, FalPrivacyText.privacyURL]),
        RegisteredService(provider: .openai,
                          uses: [.init(.image, workspaceKey: true, tried: false), .init(.text, workspaceKey: true, tried: false)],
                          termsLinks: []),
        RegisteredService(provider: .elevenlabs,
                          uses: [.init(.voice, workspaceKey: true, tried: false)],
                          termsLinks: [ElevenLabsTermsText.termsURL]),
        // The text services of the common text interface (2026-11-17), built from the
        // documentation and never tried from Flimmer. Ollama, a local server, is in the server's
        // register but shown nowhere until a model has passed the evaluation (the series' provider rules).
        RegisteredService(provider: .anthropic, uses: [.init(.text, workspaceKey: true, tried: false)], termsLinks: []),
        RegisteredService(provider: .xai, uses: [.init(.text, workspaceKey: true, tried: false)], termsLinks: []),
        RegisteredService(provider: .googleAI, uses: [.init(.image, workspaceKey: true, tried: false), .init(.video, workspaceKey: true, tried: false),
                                                      .init(.text, workspaceKey: true, tried: false)],
                          termsLinks: [TextServiceTermsText.termsURL(.googleAI)!]),
        RegisteredService(provider: .berget, uses: [.init(.text, workspaceKey: true, tried: false)],
                          termsLinks: [TextServiceTermsText.termsURL(.berget)!]),
        RegisteredService(provider: .grunden, uses: [.init(.text, workspaceKey: true, tried: false)],
                          termsLinks: [TextServiceTermsText.termsURL(.grunden)!]),
        // Hedra's v3 API (2026-11-17): talking portraits, built from its documentation and never
        // tried. Its picture model (GPT Image 2 run by Hedra) is gone: the same models are at
        // OpenAI and OpenRouter, and OpenAI closes GPT Image 2 on 2027-02-10.
        RegisteredService(provider: .hedra, uses: [.init(.portrait, workspaceKey: true, tried: false)],
                          termsLinks: [HedraTermsText.termsURL, HedraTermsText.acceptableUseURL]),
    ]

    public static func service(_ provider: APIProvider) -> RegisteredService? {
        services.first { $0.provider == provider }
    }

    /// The providers the workspace's key tab shows: the register's services a workspace key is
    /// used for (Replicate, removed, is not one; a key a workspace stored for it stays on the
    /// server untouched and is not used).
    /// ElevenLabs is never one (the series' provider rules, 2026-11-17): its terms make a key
    /// personal, so a server, where a workspace's key is shared by its members, offers no
    /// ElevenLabs at all; it is only in local mode, with the user's own key (`LocalAIKeys`).
    public static var workspaceProviders: [APIProvider] {
        services.filter(\.hasWorkspaceUse).map(\.provider).filter { !localOnlyProviders.contains($0) }
    }

    /// Offered only in local mode (the server refuses them: `provider_not_offered`).
    public static let localOnlyProviders: Set<APIProvider> = [.elevenlabs]

    /// The line for something built that has never answered a real call (rule 3): "Byggd efter
    /// dokumentationen, inte provad med ett riktigt anrop."
    public static var untriedLine: String { L("provider.untried") }

    /// The line under a key field when the service, or a part of it, has never answered a real
    /// call (rule 3); nil when everything shown has. `workspace`: only the uses a workspace's
    /// key is for (the workspace's key tab); else every use (this Mac's keys).
    public static func untriedNote(_ provider: APIProvider, workspace: Bool) -> String? {
        guard let service = service(provider) else { return nil }
        let shown = service.uses.filter { !workspace || $0.workspaceKey }
        let untried = shown.filter { !$0.tried }
        if untried.isEmpty { return nil }
        if untried.count == shown.count { return untriedLine }
        // The uses are the sentence's subject, so it agrees with them: "Bild, uppskalning och
        // läppsynk är byggda …", "Uppskalning är byggd …" (it said "Byggt … provat", pass 7).
        let list = Localization.list(untried.map(\.kind.name))
        let subject = list.prefix(1).uppercased(with: Localization.locale) + list.dropFirst()
        return untried.count > 1 || untried[0].kind.isPlural ? L("provider.untriedUses.plural", subject) : L("provider.untriedUses.one", subject)
    }
}

/// The words about ElevenLabs where its key is entered (rule 8, from the series' provider rules; the link
/// is the one ElevenLabs' own billing documentation gives for the licence).
public enum ElevenLabsTermsText {
    public static let termsURL = URL(string: "https://elevenlabs.io/terms-of-use")!

    public static var note: ProviderTermsNote {
        ProviderTermsNote(text: L("elevenlabs.keyNote"), accessibilityLabel: L("elevenlabs.keyNote.spoken", L("elevenlabs.keyNote")),
                          links: [.init(title: L("elevenlabs.termsLink"), url: termsURL)])
    }
}
