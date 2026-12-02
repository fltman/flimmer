import Foundation

// What the settings and the menus say about models and lip sync. (Until 2026-11-17 these went
// through the "hidden until tried" list; every built service is shown now, by the
// series' provider rules, and a service that has never answered a real call says so at its key
// field: `ServiceRegistry.untriedNote`.)

/// Texts of the workspace's settings.
public enum WorkspaceSettingsText {
    /// Under the workspace's key rows: where the keys are, and what they do NOT cover today
    /// (`APIProvider.workspaceKeyUses`).
    public static var keysFooter: String { L("workspaceSettings.keysFooter") }

    /// Under "Standardmodeller".
    public static var defaultModelsFooter: String { L("workspaceSettings.defaultModelsFooter.lipsync") }

    /// A stored default model that is not in the picker's list.
    public static func storedModelLabel(_ id: String) -> String { L("model.stored.unknown", id) }
}

/// The shot's "Läppsynka med…" in the timeline's context menu, as the menu shows it.
public enum LipsyncMenu: Sendable, Hashable {
    /// "Läppsynk kräver en video-take på shoten" (disabled).
    case needsVideoTake
    /// "Läppsynka med…" and one item per sound.
    case sounds([String])

    public static var title: String { L("lipsync.menu.title") }
    public static var needsVideoTakeTitle: String { L("lipsync.menu.needsVideoTake") }

    public static func state(hasVideoTake: Bool, soundNames: [String]) -> LipsyncMenu {
        hasVideoTake ? .sounds(soundNames) : .needsVideoTake
    }
}

public extension ShotGenerationPrefill {
    /// What "Generera från shoten…" does with the model that made the shot's media: selects it
    /// when the workspace offers it, and otherwise says why not, before anything can be sent.
    enum ModelChoice: Sendable, Hashable {
        /// The model is offered: select it.
        case select(String)
        /// It is not (removed, or no key): the bar keeps its own model.
        case keep(note: String)
        /// The shot's media has no known model.
        case none
    }

    func modelChoice(in catalog: ModelCatalog) -> ModelChoice {
        Self.modelChoice(modelId: modelId, mode: mode, in: catalog)
    }

    static func modelChoice(modelId: String?, mode: Mode, in catalog: ModelCatalog) -> ModelChoice {
        guard let id = modelId, !id.isEmpty else { return .none }
        let found = mode == .image ? catalog.models.contains { $0.id == id } : catalog.videoModels.contains { $0.id == id }
        return found ? .select(id) : .keep(note: L("model.prefill.notOffered", id))
    }
}
