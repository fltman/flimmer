import Foundation

/// The voice models voice-over and radio plays offer (the register's, `GET /api/ai/models`
/// `voiceModels`: Eleven Multilingual v2 and Eleven v4 since 2026-11-17). The first is the
/// default; nil from the server means a server from before the choice, which has one model and
/// takes no `model` (nothing is sent for it then).
public enum VoiceModels {
    /// The models to offer, or nil when the server offers no choice.
    public static func offered(_ catalog: ModelCatalog?) -> [PlainModel]? {
        guard let models = catalog?.voiceModels, models.count > 1 else { return nil }
        return models
    }

    /// The model's name as the confirmation says it ("Eleven v4"), or the id.
    public static func name(_ id: String?, in catalog: ModelCatalog?) -> String? {
        guard let id else { return catalog?.voiceModels?.first?.name }
        return catalog?.voiceModels?.first { $0.id == id }?.name ?? id
    }

    /// The price of the model `id` (nil: the default, the first) as the register states it
    /// (ElevenLabs' page: per 1 000 characters, for Text to Speech); nil when the server states none.
    public static func price(_ id: String?, in catalog: ModelCatalog?) -> ListedPrice? {
        model(id, in: catalog)?.price
    }

    /// Whether the user's own price per 1 000 characters may stand in for the model's: only when
    /// the server says nothing of its price (a server from before the register). Not when the
    /// server states it is unknown (`priceUnknown`: Eleven v4 goes through Text to Dialogue, which
    /// has no listed price): that stays unknown, whatever the user entered.
    public static func ownPriceApplies(_ id: String?, in catalog: ModelCatalog?) -> Bool {
        statedUnknown(id, in: catalog) == nil
    }

    /// The model's name when the server states its price is unknown, for the line that says so; nil otherwise.
    public static func statedUnknown(_ id: String?, in catalog: ModelCatalog?) -> String? {
        guard let model = model(id, in: catalog), model.price == nil, model.priceUnknown != nil else { return nil }
        return model.name
    }

    /// The id of the model a request with `id` is made in (nil: the default, the first), or nil
    /// when the server lists no voice models (one from before the choice).
    public static func usedId(_ id: String?, in catalog: ModelCatalog?) -> String? {
        model(id, in: catalog)?.id
    }

    /// The model `id` (nil: the default, the first).
    static func model(_ id: String?, in catalog: ModelCatalog?) -> PlainModel? {
        guard let models = catalog?.voiceModels else { return nil }
        return id.flatMap { id in models.first { $0.id == id } } ?? models.first
    }
}
