import Foundation
import Observation
import os

// "A feature without its key says so": which provider key a paid action needs, whether Flimmer
// has it, and the words for when it does not. In local mode the app knows exactly which keys
// there are (it keeps them in its Keychain and hands them to its helper), so the check is made
// before anything is sent. Against a Flimmer server the app goes by what the server reports for
// the workspace: the providers it has a key for, counting the workspace's own key or the
// server's as the server itself does (`GET /api/ai/models`, `ModelCatalog.providersWithKey`).
// When that says no provider that would do has a key, the paid action says so, with what this
// user can do about it, instead of offering "Kör (pris okänt)". When the server did not say
// (an older server, a failed request), nothing is judged here, and the server's typed answer
// (`missing_key`) is what the user sees, as before.

/// Which provider key a paid action needs.
public enum ProviderKeyNeed: Sendable, Hashable {
    /// No key of the user's (a sibling's own service, something the server computes itself).
    case none
    /// One of these is enough; the first is the one the user is asked for.
    case anyOf([APIProvider])

    public static func provider(_ provider: APIProvider) -> ProviderKeyNeed { .anyOf([provider]) }

    /// Text by a language model (analyses, rewrites, conversations) when the workspace names no
    /// model of another service: the server uses OpenRouter, or OpenAI when only that key is
    /// there (`server/src/services/llm.ts`, a plain model id). A model of another service needs
    /// that service's key (`text(model:)`).
    public static let text = ProviderKeyNeed.anyOf([.openrouter, .openai])

    /// The key text needs when the workspace's setting names its model. The server reads a
    /// setting `<service>:<id>` as that service's model (videoproducer `services/text/providers.ts`,
    /// `parseModelRef`) and runs it on the workspace's key for that service, else the server's
    /// (`services/workspace-keys.ts`, rule 3); a local model server takes none. A plain id, or
    /// no setting, runs where it always did: `text`.
    public static func text(model ref: String?) -> ProviderKeyNeed {
        guard let ref = ref?.trimmingCharacters(in: .whitespaces), let colon = ref.firstIndex(of: ":"),
              ref.index(after: colon) < ref.endIndex else { return .text }
        let service = ref[..<colon]
        guard !service.isEmpty, service.allSatisfy({ ("a"..."z").contains($0) }) else { return .text }
        switch service {
        case "ollama": return .none
        case "google": return .provider(.googleAI)
        case "openrouter": return .provider(.openrouter)
        case "openai": return .provider(.openai)
        case "anthropic": return .provider(.anthropic)
        case "xai": return .provider(.xai)
        case "berget": return .provider(.berget)
        case "grunden": return .provider(.grunden)
        default: return .text
        }
    }

    /// The service name of a local model server in a text model setting (`ollama:<model>`).
    public static let localTextService = "ollama"

    /// Whether a text model setting names a model on a local model server, which bills nothing.
    public static func isLocalTextModel(_ ref: String?) -> Bool {
        guard let ref = ref?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return ref.hasPrefix(localTextService + ":")
    }

    /// A picture looked at by a vision model: always OpenRouter (`vision-analyze.ts`, `mood-analyze.ts`).
    public static let vision = ProviderKeyNeed.provider(.openrouter)

    /// The key a generation model needs, from the provider the catalogue lists it under, or
    /// else from its id ("fal-ai/…" is fal.ai's). A model whose provider is not one of the
    /// known ones (a custom model, ComfyUI) needs none.
    public static func model(_ id: String?, catalogProvider: String? = nil) -> ProviderKeyNeed {
        if let catalogProvider, let known = ProviderName.keyProvider(for: catalogProvider) {
            // Gemini image models are listed under Google and run through OpenRouter (Google's own
            // key is the Gemini API's, for text only).
            return known == .googleAI ? .provider(.openrouter) : .provider(known)
        }
        guard let id = id?.lowercased(), !id.isEmpty else { return .none }
        if id.hasPrefix("fal-ai/") || id.hasPrefix("fal/") { return .provider(.fal) }
        if id.hasPrefix("gpt-image") || id.hasPrefix("dall-e") { return .provider(.openai) }
        return .none
    }
}

/// A key that is not there: who it is from, and the words that say so.
public struct MissingProviderKey: Error, Sendable, Hashable, Identifiable {
    /// Where the key that is missing would be added, and so who can add it.
    public enum Place: Sendable, Hashable {
        /// Local mode: in the app's own settings, by the user.
        case thisMac
        /// Against a server: in the workspace's settings. `canManage`: this user may (an owner
        /// or administrator of the workspace); otherwise the owner has to. Text by a language
        /// model too: since the common text interface (2026-11-17) it runs on the workspace's
        /// key, else the server's (videoproducer `services/workspace-keys.ts`, rule 3). There is
        /// no longer anything that only the server's own key will do for.
        case workspace(canManage: Bool)
    }

    /// The providers any one of which would do; the first is the one to ask for.
    public var providers: [APIProvider]
    public var place: Place
    /// Text that goes where it goes because the workspace has chosen no text model of another
    /// service (`ProviderKeyNeed.text`): the words then say so, and that choosing one is a way out.
    public var defaultText: Bool
    public var id: String { providers.map(\.rawValue).joined(separator: ",") + "@\(place)" + (defaultText ? "+text" : "") }
    public var provider: APIProvider { providers[0] }

    public init(_ providers: [APIProvider], place: Place = .thisMac, defaultText: Bool = false) {
        precondition(!providers.isEmpty)
        self.providers = providers
        self.place = place
        self.defaultText = defaultText
    }

    /// The button that goes to where the key is added, or nil when this user cannot add it
    /// (then the dialog has "OK" only). Against a server it is the prompt bar's own button.
    public var actionTitle: String? {
        switch place {
        case .thisMac: Self.buttonTitle
        case .workspace(canManage: true): Self.workspaceButtonTitle
        case .workspace(canManage: false): nil
        }
    }

    /// The prompt bar's button against a server: opens the workspace's settings on API-nycklar.
    public static var workspaceButtonTitle: String { L("keyGate.button.workspace") }
    /// What a member who cannot change the workspace's settings is told to do.
    public static var askOwner: String { L("keyGate.askOwner") }

    /// "Lägg in nyckeln…": opens Inställningar › Arbetssätt at the provider's row.
    public static var buttonTitle: String { L("keyGate.button.local") }
    /// Where the keys are in local mode.
    public static var localPlace: String { L("keyGate.place.local") }
    /// Where they are against a server.
    public static var workspacePlace: String { L("keyGate.place.workspace") }

    /// "Det här behöver en nyckel från fal.ai." / "… från OpenRouter eller OpenAI."
    public var message: String { Self.message(providers) }

    /// What needs the key, when it is not "this": the prompt bar without a model to choose.
    public enum Subject: Sendable { case this, video, images }

    public static func message(_ providers: [APIProvider], for subject: Subject = .this) -> String {
        let from = list(providers.map(\.title))
        switch subject {
        case .this: return L("keyGate.needs.this", from)
        case .video: return L("keyGate.needs.video", from)
        case .images: return L("keyGate.needs.images", from)
        }
    }

    /// The same sentence about something the caller names ("AI-skribenten behöver en nyckel från …").
    public static func message(_ providers: [APIProvider], subject: String) -> String {
        L("keyGate.needs.subject", subject, list(providers.map(\.title)))
    }

    /// Under the message in the dialog: where the key goes and what happens to it.
    public var detail: String {
        let from = Self.list(providers.map(\.title))
        switch place {
        case .thisMac:
            return providers.count == 1 ? L("keyGate.detail.local.one", provider.title) : L("keyGate.detail.local.many")
        case .workspace(canManage: true):
            return defaultText ? L("keyGate.detail.text.canManage", from) : L("keyGate.detail.workspace.canManage", from)
        case .workspace(canManage: false):
            return defaultText ? L("keyGate.detail.text.askOwner", from) : L("keyGate.detail.workspace.askOwner", from)
        }
    }

    /// The text for the server's own answer (`code: "missing_key"`), when the app's check was
    /// not there: the same first sentence, and where the key is added in this way of working.
    public static func serverAnswer(provider: String?, isLocal: Bool) -> String {
        let name = provider.flatMap { ProviderName.keyProvider(for: $0)?.title ?? ($0.isEmpty ? nil : $0) }
        // Two whole sentences, one after the other.
        return (name.map { L("keyGate.needs.this", $0) } ?? L("keyGate.needs.apiKey")) + " " + L("keyGate.addUnder", isLocal ? localPlace : workspacePlace)
    }

    /// The server's error code for a paid request whose provider has no key.
    public static let serverCode = "missing_key"

    private static func list(_ names: [String]) -> String {
        return Localization.list(names, type: .or)
    }
}

/// What Flimmer knows about its keys right now.
///
/// In local mode: the providers that have a key in the Keychain (names only; the keys
/// themselves are never here). `AppSession` fills it in when local mode starts and after every
/// change in the settings, off the main thread. Otherwise nil: against a server the keys are
/// the workspace's and the server's, and nothing is judged here.
@MainActor
@Observable
public final class ProviderKeyGate {
    /// The app's one gate; tests make their own.
    public static let shared = ProviderKeyGate()

    public private(set) var stored: Set<LocalAIKeys.Provider>?

    /// What a server said about one workspace's keys.
    public struct ServerReport: Sendable, Equatable {
        /// The providers with a key for the workspace: its own, or the server's.
        public var providers: Set<APIProvider>
        /// Whether this user may change the workspace's keys (owner or administrator).
        public var canManageKeys: Bool

        public init(providers: Set<APIProvider>, canManageKeys: Bool) {
            self.providers = providers
            self.canManageKeys = canManageKeys
        }
    }

    /// Against a server: the last report per workspace id. A workspace that is not here is
    /// one the server has not reported on, and nothing is judged for it.
    public private(set) var serverReports: [String: ServerReport] = [:]

    /// Whether this user may change each workspace's keys (`WorkspaceAccess`), kept apart from
    /// the reports: a report that comes without it, or is forgotten, does not turn an owner
    /// into a member.
    @ObservationIgnored private var keyManagers: [String: Bool] = [:]

    /// Whether the gate has been told who may change the workspace's keys.
    public func knowsKeyManager(workspaceId: String) -> Bool { keyManagers[workspaceId] != nil }

    /// The providers a server's report can speak for: the ones it lists models of. A need for
    /// any other provider (ElevenLabs, Google AI) is never judged from a report.
    public static let reportable: Set<APIProvider> = [.fal, .openai, .openrouter]

    public init(stored: Set<LocalAIKeys.Provider>? = nil) { self.stored = stored }

    /// `stored`: the providers with a key in local mode; nil when Flimmer works against a server.
    public func update(stored: Set<LocalAIKeys.Provider>?) {
        if self.stored != stored { self.stored = stored }
        // Another way of working: what a server said before is not about this one.
        if stored != nil, !serverReports.isEmpty { serverReports = [:] }
        if stored != nil { keyManagers = [:] }
    }

    /// What the server reports for `workspaceId` (`ModelCatalog.providersWithKey`); nil when it
    /// did not say, which forgets the workspace: unknown is not "none". `canManageKeys` nil
    /// keeps what was known (false for a workspace nobody has said it for).
    public func recordServerReport(workspaceId: String, providers: Set<APIProvider>?, canManageKeys: Bool? = nil) {
        guard let providers else {
            if let canManageKeys { keyManagers[workspaceId] = canManageKeys }
            if serverReports[workspaceId] != nil { serverReports[workspaceId] = nil }
            return
        }
        if let canManageKeys { keyManagers[workspaceId] = canManageKeys }
        let report = ServerReport(providers: providers, canManageKeys: keyManagers[workspaceId] ?? false)
        if serverReports[workspaceId] != report { serverReports[workspaceId] = report }
    }

    /// The key that is missing for a paid action, exactly as the paid question judges it when
    /// the user sends: for a notice shown BEFORE they send (the AI-skribent panel said nothing
    /// until then). `book`: the workspace's settings, which name its text models
    /// (`PaidAction.needs(book:)`). Nil when nothing is known to be missing.
    public func missing(forAction action: PaidAction, book: ModelPriceBook? = nil) -> MissingProviderKey? {
        missing(for: action.needs(book: book), workspaceId: action.workspaceId)
    }

    /// The key that is missing for `need` in `workspaceId`, in either way of working.
    ///
    /// - Local mode: as `missing(for:)`, from the keys on this Mac.
    /// - Against a server: from the server's report for the workspace. Missing only when it is
    ///   certain: every provider that would do is one the report speaks for, and none of them
    ///   has a key (the workspace's own or the server's: the report counts both, as the server
    ///   does for every call, text included).
    /// - No report for the workspace (an older server, a failed request): nil, as before.
    public func missing(for need: ProviderKeyNeed, workspaceId: String?) -> MissingProviderKey? {
        if stored != nil { return missing(for: need) }
        guard case .anyOf(let providers) = need, !providers.isEmpty,
              let workspaceId, let report = serverReports[workspaceId] else { return nil }
        guard Set(providers).isSubset(of: Self.reportable) else { return nil }
        if providers.contains(where: report.providers.contains) { return nil }
        return MissingProviderKey(providers, place: .workspace(canManage: report.canManageKeys), defaultText: need == .text)
    }

    public var isLocal: Bool { stored != nil }

    public func hasKey(_ provider: APIProvider) -> Bool {
        guard let stored, let local = LocalAIKeys.Provider(provider) else { return false }
        return stored.contains(local)
    }

    /// The key that is missing for `need` ON THIS MAC, or nil when it is there, when none is
    /// needed, or when Flimmer is not in local mode (see `missing(for:workspaceId:serverOwnKey:)`
    /// for what is known against a server).
    public func missing(for need: ProviderKeyNeed) -> MissingProviderKey? {
        guard stored != nil, case .anyOf(let providers) = need, !providers.isEmpty else { return nil }
        if providers.contains(where: hasKey) { return nil }
        // Ask only for keys that can be added on this Mac.
        let addable = providers.filter { LocalAIKeys.Provider($0) != nil }
        return MissingProviderKey(addable.isEmpty ? providers : addable)
    }

    /// The keys in the shape of the workspace settings' `apiKeys` (provider → something, or
    /// nil), so `GenerationAvailability` judges local mode with the same rule. Nil outside
    /// local mode.
    public var workspaceShapedKeys: [String: String?]? {
        guard stored != nil else { return nil }
        return Dictionary(uniqueKeysWithValues: APIProvider.allCases.map { ($0.rawValue, hasKey($0) ? "•" : nil) })
    }

    /// The providers the agent API's `providerKeys` names: every provider a key can be added
    /// for, so an agent can tell whether a text or a Hedra key is there too (until
    /// then only openrouter, fal, openai and elevenlabs were named, and google_ai only against a
    /// server).
    nonisolated static let agentStatusProviders: [APIProvider] = APIProvider.allCases

    /// For the agent API's status: `{"openrouter":true,"fal":false,…}`, every provider a key can
    /// be added for on this Mac (the ten rows of Inställningar › Arbetssätt › AI-nycklar). Names
    /// and booleans only. Null outside local mode.
    public var statusJSON: JSONValue {
        guard let stored else { return .null }
        return .object(Dictionary(uniqueKeysWithValues: LocalAIKeys.Provider.allCases
            .filter { Self.agentStatusProviders.contains($0.apiProvider) }
            .map { ($0.apiProvider.rawValue, .bool(stored.contains($0))) }))
    }
}

public extension ProviderKeyGate {
    /// The same answer for workspace keys as the server reports them (provider → masked key or
    /// nil): which providers the open project's workspace has a key for. The server may have
    /// keys of its own that are not in it.
    nonisolated static func statusJSON(workspaceKeys: [String: String?]?) -> JSONValue {
        guard let workspaceKeys else { return .null }
        // Against a server: no ElevenLabs at all (it is offered only in local mode).
        return .object(Dictionary(uniqueKeysWithValues: agentStatusProviders.filter { !ServiceRegistry.localOnlyProviders.contains($0) }.map { provider in
            (provider.rawValue, .bool(!((workspaceKeys[provider.rawValue] ?? nil) ?? "").isEmpty))
        }))
    }
}

public extension AgentAPIError {
    /// 422 `unprocessable`, reason `missing_key`: a paid operation whose provider has no key.
    /// `provider` (beside `error`) is the provider to add a key for; `providers` every one that
    /// would do. Nothing was sent and nothing was charged.
    static func missingKey(_ missing: MissingProviderKey, operation: String) -> AgentAPIError {
        let names = missing.providers.map(\.title)
        let which = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
        return AgentAPIError(.unprocessable,
            "\(operation) needs an API key from \(which), and Flimmer has none. Only the user can add one, in Flimmer (\(KeyPlace.agentText)). Nothing was sent.",
            reason: MissingProviderKey.serverCode,
            extra: ["provider": .string(missing.provider.rawValue), "providers": .array(missing.providers.map { .string($0.rawValue) })])
            .requiring("providerKey")
    }
}

/// Where a missing key is added, for texts made far from the session (`UserFacingError`):
/// the app's settings in local mode, the workspace's against a server. Set by `AppSession`.
public enum KeyPlace {
    private static let local = OSAllocatedUnfairLock(initialState: false)

    public static var isLocal: Bool {
        get { local.withLock { $0 } }
        set { local.withLock { $0 = newValue } }
    }

    /// "Inställningar › Arbetssätt › AI-nycklar", or "Inställningar för arbetsytan → API-nycklar".
    public static var text: String { isLocal ? MissingProviderKey.localPlace : MissingProviderKey.workspacePlace }

    /// The same place for an agent (the local agent API): English whatever language the app runs in.
    public static var agentText: String { isLocal ? "Settings › Way of Working › AI Keys" : "Workspace Settings → API Keys" }
}

public extension GenerationAvailability {
    /// Local mode: the key to ask for when the prompt bar cannot generate, or nil when it can,
    /// when the reason is not a key, or when Flimmer is not in local mode.
    ///
    /// - With a model selected: the key of that model's provider.
    /// - With no model of the wanted kind on offer (the server only offers models whose provider
    ///   has a key): any of the providers that have such models, when none of them has a key.
    @MainActor
    static func localMissingKey(video: Bool, modelId: String?, modelProvider: String?, hasModels: Bool,
                                gate: ProviderKeyGate) -> MissingProviderKey? {
        guard gate.isLocal else { return nil }
        if !hasModels || modelId == nil {
            return gate.missing(for: .anyOf(video ? videoProviders : imageProviders))
        }
        return gate.missing(for: .model(modelId, catalogProvider: modelProvider))
    }

    /// The providers with image models (the register's, `server/src/lib/model-registry.json`).
    static let imageProviders: [APIProvider] = [.openrouter, .fal]
    /// The providers with video models: fal.ai's (OpenAI's Sora was removed, 2026-11-17).
    static let videoProviders: [APIProvider] = [.fal]

    /// The prompt bar's words for it: "Video behöver en nyckel från fal.ai eller OpenAI." when
    /// there is no model to choose, "Det här behöver en nyckel från fal.ai." for a chosen one.
    static func localMessage(_ missing: MissingProviderKey, video: Bool, hasModel: Bool) -> String {
        hasModel ? missing.message + " " + L("keyGate.chooseOther")
                 : MissingProviderKey.message(missing.providers, for: video ? .video : .images)
    }
}
