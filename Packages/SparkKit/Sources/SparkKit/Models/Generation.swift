import Foundation

public struct OutputSize: Codable, Sendable, Hashable {
    public var label: String
    public var width: Int
    public var height: Int

    public init(label: String, width: Int, height: Int) {
        self.label = label
        self.width = width
        self.height = height
    }

    public var aspect: Double { Double(width) / Double(max(height, 1)) }
}

/// Where a listed price comes from and how old it is (the series' shared rules:
/// every price in a register has a source and a date; a price from the service's own list
/// counts as known, with the service as its source and the date it was fetched).
public struct PriceOrigin: Sendable, Hashable {
    public var source: String
    public var asOf: String?
    public var fetchedAt: String?
    /// The provider's own words for how it bills, when the price is one of the register's.
    public var rule: String?

    public init(source: String, asOf: String? = nil, fetchedAt: String? = nil, rule: String? = nil) {
        self.source = source
        self.asOf = asOf
        self.fetchedAt = fetchedAt
        self.rule = rule
    }

    /// The price was read on the provider's own page (the register's), not in a list.
    public var pageURL: URL? {
        guard source.hasPrefix("https://"), let url = URL(string: source), url.host != nil else { return nil }
        return url
    }

    /// The server's own table: no source is stated for it.
    public var isTable: Bool { source == "table" }
    /// The operator's own entry in the server's environment.
    public var isOperator: Bool { source == "environment" }

    /// Whether the price says where it is from AND when it was read there: a provider's own list
    /// (with its fetch date), the operator's own entry, or a table row with its date. The
    /// server's fixed table without a date (`priceSource: "table"`, `priceAsOf: null`) does
    /// not: nobody can say where or when that number was true.
    public var isSourced: Bool {
        if isOperator { return true }
        return date != nil
    }

    /// The date to show: when the provider's list was fetched, else the table's own date.
    public var date: Date? {
        if let fetchedAt {
            // The server writes times with fractional seconds and a zone ("2026-11-17T03:00:00.000Z").
            for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = options
                if let date = formatter.date(from: fetchedAt) { return date }
            }
        }
        if let asOf {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withFullDate]
            if let date = formatter.date(from: asOf) { return date }
        }
        return nil
    }
}

/// A price as `GET /api/ai/models` states it, in the series' shape (videoproducer
/// `server/src/lib/model-registry.ts`): `{amount, currency, per, source, asOf}`; the model's
/// `price` is nil when it is unknown (`null`) and from a server from before the register.
///
/// A price of the server's register (read on the provider's own page, 2026-11-19) also says
/// the provider's words for how it bills (`rule`), the price word for word (`quote`), and how it
/// is worked out for one call (`reckon(_:)`, `PriceReckoning.swift`): per started megapixel, a
/// clip's first seconds and then per second, up to a length and then per second, by the sound
/// or the resolution the call sends, and only with or only without reference pictures.
public struct ListedPrice: Codable, Sendable, Hashable {
    public var amount: Double
    public var currency: String
    /// `image`, `megapixel`, `second` (of film), `minute` (of film), `clip`, `request` or `1000 characters`.
    public var per: String
    /// The provider's price page (a price of the register), its own list (`fal-api`,
    /// `openrouter-api`) or the operator's entry (`environment`).
    public var source: String
    /// The day it was read at its source; nil only for the operator's entry.
    public var asOf: String?
    /// The provider's own words for how it bills (a price of the register).
    public var rule: String? = nil
    /// The price word for word from the page.
    public var quote: String? = nil
    /// A price per megapixel counts every started megapixel.
    public var roundUp: Bool? = nil
    /// A clip's price covers its first `includedSeconds`; each second after them costs `extraPerSecond`.
    public var includedSeconds: Double? = nil
    public var extraPerSecond: Double? = nil
    /// A clip up to `upToSeconds` costs `amount`; a longer one `thenPerSecond` for every second of it.
    public var upToSeconds: Double? = nil
    public var thenPerSecond: Double? = nil
    /// The price with the sound off and on (the call's own audio).
    public var byAudio: AudioPrices? = nil
    /// The price at each resolution (`720p`: the call's own resolution).
    public var byResolution: [String: Double]? = nil
    /// What the server's request sends when the app names nothing: `amount` is the price at that.
    public var call: Call? = nil
    /// The call's resolution follows the size asked for (Wan 2.5): the smallest step of
    /// `byResolution` at least the size's shorter side, else the largest; `call.resolution` is
    /// then only for a call without a size (`ListedPrice.resolution(for:width:height:)`).
    public var resolutionFromSize: Bool? = nil
    /// The price is only for a call with (true) or without (false) reference pictures.
    public var referencePictures: Bool? = nil

    public struct AudioPrices: Codable, Sendable, Hashable {
        public var off: Double
        public var on: Double
        public init(off: Double, on: Double) { self.off = off; self.on = on }
    }

    public struct Call: Codable, Sendable, Hashable {
        public var audio: Bool?
        public var resolution: String?
        public init(audio: Bool? = nil, resolution: String? = nil) { self.audio = audio; self.resolution = resolution }
    }

    public init(amount: Double, currency: String = "USD", per: String, source: String, asOf: String?) {
        self.amount = amount; self.currency = currency; self.per = per; self.source = source; self.asOf = asOf
    }

    /// Where it is from and when, with the provider's rule.
    public var origin: PriceOrigin { PriceOrigin(source: source, asOf: asOf, rule: rule) }
}

public struct ImageModel: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var provider: String
    public var description: String?
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var supportsSeed: Bool?
    public var supportsNegativePrompt: Bool?
    public var costPerImage: Double?
    public var dimensions: [OutputSize]
    /// Where the price comes from, as the server says it: `table` (the server's own table, which
    /// states no source), `environment` (the operator's own entry), or the provider whose own
    /// price list said it. Nil for a model without a price, and from a server from before the field.
    public var priceSource: String? = nil
    /// The day a table price was read at its source (YYYY-MM-DD); nil when the table does not say.
    public var priceAsOf: String? = nil
    /// When a price from the provider's own list was fetched (ISO 8601).
    public var priceFetchedAt: String? = nil
    /// The price in the series' shape (the register's); the fields above say the same price.
    public var price: ListedPrice? = nil
    /// How many reference pictures the model takes (the register's `referenceImages`): 0 for
    /// none, when the prompt bar offers none and the server refuses one
    /// (`reference_not_supported`). Nil from a server from before the field, and for a model
    /// the register does not have (a custom or discovered one): then nothing is known.
    public var referenceImages: Int? = nil
    /// It cannot run without a reference picture.
    public var referenceRequired: Bool? = nil

    /// The price's source and date, when the model has a price and the server says where it is from.
    public var priceOrigin: PriceOrigin? {
        if let price { return PriceOrigin(source: price.source, asOf: price.asOf, fetchedAt: priceFetchedAt, rule: price.rule) }
        return priceSource.map { PriceOrigin(source: $0, asOf: priceAsOf, fetchedAt: priceFetchedAt) }
    }

    /// Whether a reference picture may go with a request: unless the register says it takes none.
    public var takesReferences: Bool { (referenceImages ?? 1) > 0 }
}

public struct VideoModel: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var provider: String
    public var description: String?
    public var maxDuration: Double?
    public var defaultDuration: Double?
    public var supportsImageToVideo: Bool?
    /// The price of one clip whatever its length, in US$; nil when the server states none.
    public var costPerGeneration: Double?
    /// The price per second of film, in US$ (a model the provider bills by length); nil when
    /// the server states none, and from a server from before the field.
    public var costPerSecond: Double? = nil
    /// The lengths the model takes (seconds), when it takes only some (the register's
    /// `durations`): the server asks for the nearest of them, so the price is reckoned for it.
    public var durations: [Double]? = nil
    public var dimensions: [OutputSize]
    /// Where the price comes from, as the server says it: `table` (the server's own table, which
    /// states no source), `environment` (the operator's own entry), or the provider whose own
    /// price list said it. Nil for a model without a price, and from a server from before the field.
    public var priceSource: String? = nil
    /// The day a table price was read at its source (YYYY-MM-DD); nil when the table does not say.
    public var priceAsOf: String? = nil
    /// When a price from the provider's own list was fetched (ISO 8601).
    public var priceFetchedAt: String? = nil
    /// The price in the series' shape (the register's); the fields above say the same price.
    public var price: ListedPrice? = nil
    /// The shortest length it takes (Gemini Omni: 3 s); nil when 1 s is.
    public var minDuration: Double? = nil
    /// It cannot run without a start picture (an image-to-video endpoint): the server refuses
    /// it without one (`reference_required`).
    public var imageRequired: Bool? = nil
    /// Its length cannot be chosen (no length field: fal's Ovi). No length is sent.
    public var fixedDuration: Bool? = nil
    /// The sound can be turned off (Veo 3): the prompt bar offers "Med ljud" / "With Audio" and
    /// sends `generateAudio`; the price follows it (`ListedPrice.byAudio`).
    public var audioChoice: Bool? = nil

    /// The price's source and date, when the model has a price and the server says where it is from.
    public var priceOrigin: PriceOrigin? {
        if let price { return PriceOrigin(source: price.source, asOf: price.asOf, fetchedAt: priceFetchedAt, rule: price.rule) }
        return priceSource.map { PriceOrigin(source: $0, asOf: priceAsOf, fetchedAt: priceFetchedAt) }
    }

    /// The length that is asked for when `seconds` is chosen: at most the model's longest, at
    /// least its shortest, and one it takes (the nearest of `durations`, the shorter on a tie),
    /// as the server does.
    public func length(for seconds: Double) -> Double {
        let capped = max(maxDuration.map { min(seconds, $0) } ?? seconds, minDuration ?? 0)
        guard let durations, !durations.isEmpty else { return capped }
        return durations.sorted { abs($0 - capped) == abs($1 - capped) ? $0 < $1 : abs($0 - capped) < abs($1 - capped) }[0]
    }

    /// The lengths the length picker offers: the model's own (`durations`), else every whole
    /// second from its shortest to its longest; empty when the length cannot be chosen.
    public var offeredLengths: [Double] {
        if fixedDuration == true { return [] }
        if let durations, !durations.isEmpty { return durations.sorted() }
        let low = Int((minDuration ?? 1).rounded(.up)), high = Int((maxDuration ?? 10).rounded(.down))
        return high >= low ? (low...high).map(Double.init) : []
    }

    /// Whether a start picture may go with a request: unless the register says it has no picture input.
    public var takesStartPicture: Bool { supportsImageToVideo != false }
}

/// A model of the register that is not chosen by provider in the prompt bar (`GET
/// /api/ai/models` `voiceModels`, `portraitModels`): ElevenLabs' voice models and Hedra's
/// talking-portrait model, with the price as the register states it (nil: unknown) and whether
/// it has answered a real call.
public struct PlainModel: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var provider: String
    public var description: String?
    public var tried: Bool?
    public var price: ListedPrice?
    /// Why the server's register says the price is unknown (`priceUnknown.why`, in the server's
    /// English): set by a server that states it, so the user's own price never stands in for it
    /// (Eleven v4: "billed through Text to Dialogue, which has no listed price").
    public var priceUnknown: PriceUnknown? = nil
    public var maxDuration: Double?

    public struct PriceUnknown: Codable, Sendable, Hashable {
        public var why: String
        public init(why: String) { self.why = why }
    }

    public init(id: String, name: String, provider: String, description: String? = nil, tried: Bool? = false, price: ListedPrice? = nil,
                priceUnknown: PriceUnknown? = nil, maxDuration: Double? = nil) {
        self.id = id; self.name = name; self.provider = provider; self.description = description
        self.tried = tried; self.price = price; self.priceUnknown = priceUnknown; self.maxDuration = maxDuration
    }
}

public struct ModelCatalog: Codable, Sendable, Hashable {
    public var models: [ImageModel]
    public var videoModels: [VideoModel]
    /// The image providers THIS workspace has a key for, as the server counts it: the
    /// workspace's own key, else the server's (`GET /api/ai/models`, videoproducer
    /// `services/workspace-keys.ts`). Nil from a server that does not say.
    public var providers: [String]?
    /// The same for the video providers: "fal" (from a server from before 2026-11-17 "fal-video",
    /// fal.ai's, and "sora", OpenAI's).
    public var videoProviders: [String]?
    /// The register's voice models (ElevenLabs), the first being the default; nil from a server
    /// from before 2026-11-17 (which has one, Eleven Multilingual v2).
    public var voiceModels: [PlainModel]?
    /// The register's talking-portrait models (Hedra); nil from a server without them.
    public var portraitModels: [PlainModel]?
    /// The register's lip-sync models (fal), with their prices; nil from a server from before 2026-11-19.
    public var lipsyncModels: [PlainModel]? = nil

    public init(models: [ImageModel] = [], videoModels: [VideoModel] = [], providers: [String]? = nil, videoProviders: [String]? = nil,
                voiceModels: [PlainModel]? = nil, portraitModels: [PlainModel]? = nil, lipsyncModels: [PlainModel]? = nil) {
        self.models = models
        self.videoModels = videoModels
        self.providers = providers
        self.videoProviders = videoProviders
        self.voiceModels = voiceModels
        self.portraitModels = portraitModels
        self.lipsyncModels = lipsyncModels
    }

    /// The providers the server says this workspace has a key for, or nil when the server did
    /// not say (an older server): then nothing is known, and nothing is judged from it.
    public var providersWithKey: Set<APIProvider>? {
        guard providers != nil || videoProviders != nil else { return nil }
        // The server's own names for its video providers ("fal-video", "sora") are not ids a
        // model is listed under, so they are read here and not in `ProviderName`.
        let videoKeys: [APIProvider] = (videoProviders ?? []).compactMap { name in
            switch name.lowercased() {
            case "fal-video": .fal
            case "sora": .openai
            default: ProviderName.keyProvider(for: name)
            }
        }
        return Set((providers ?? []).compactMap(ProviderName.keyProvider(for:)) + videoKeys)
    }
}

/// Subset of `GET /api/workspaces/:id/settings` the generation UI needs.
public struct WorkspaceSettings: Codable, Sendable, Hashable {
    public struct Member: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var userId: String
        public var role: String
        public var userName: String?
        /// Nil for other members unless the reader is the workspace's owner or an administrator
        /// (videoproducer `lib/member-email.ts`); one's own address is always there.
        public var userEmail: String?
        public var userAvatar: String?
        /// The name, else the address, else "Okänd".
        public var displayName: String { MemberName.display(name: userName, email: userEmail) }
    }
    public var name: String?
    public var ownerId: String?
    /// Provider → masked key (`nil` when not set; the server may still have an env fallback).
    public var apiKeys: [String: String?]?
    /// How the server keeps the workspace's stored keys (videoproducer `docs/SECRETS.md`):
    /// only in the answer to the workspace's owner and administrators, and nil from a server
    /// from before 17 November 2026. Names and states, never a key. See `KeyStorageNotice`.
    public var keyStorage: KeyStorage?

    public struct KeyStorage: Codable, Sendable, Hashable {
        public struct Unreadable: Codable, Sendable, Hashable {
            /// The stored key's row: `api_key:<provider>` or `custom_model:<id>`.
            public var row: String
            /// `wrong_key` (sealed with another encryption key) or `no_key` (the server has none).
            public var reason: String
        }
        /// Whether the server encrypts what it stores (it has `SETTINGS_ENCRYPTION_KEY`).
        public var encrypted: Bool
        /// Stored keys still in plain text, by row.
        public var plaintext: [String]
        /// Stored keys the server cannot read, by row.
        public var unreadable: [Unreadable]

        public init(encrypted: Bool, plaintext: [String] = [], unreadable: [Unreadable] = []) {
            self.encrypted = encrypted
            self.plaintext = plaintext
            self.unreadable = unreadable
        }
    }
    public var defaultModel: String?
    public var defaultVideoModel: String?
    public var defaultChatModel: String?
    public var defaultScriptModel: String?
    public var defaultVisionModel: String?
    public var defaultContinuityModel: String?
    public var defaultLipsyncModel: String?
    public var creditBalance: Double?
    public var members: [Member]?
    /// Whether the Copilot may send a clip's sound to a cloud model. Nil from a server that
    /// does not ask for consent yet.
    public var audioCloudConsent: AudioCloudConsent?
    /// How lip sync uploads the video and the sound to fal: `restricted` or `public_expiring`
    /// (`FalUploadAccess`, read through `uploadAccess`). Nil from a server from before
    /// 2026-11-16, which uploads them publicly and never removes them.
    public var falUploadAccess: String?
    /// The automatic image analysis in this workspace: whether the owner or an administrator
    /// chose the workspace's own key for it, and whose key it runs on now. Nil from a server from
    /// before 2026-11-20.
    public var autoAnalysis: WorkspaceAutoAnalysis?
}

/// One of the web client's quick styles (`client/src/stores/generationStore.ts`).
public struct StylePreset: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let promptSuffix: String

    public init(id: String, name: String, promptSuffix: String) {
        self.id = id
        self.name = name
        self.promptSuffix = promptSuffix
    }

    public static let all: [StylePreset] = [
        .init(id: "cinematic", name: "Cinematic", promptSuffix: ", cinematic lighting, dramatic shadows, anamorphic lens flare, movie still, 35mm film grain"),
        .init(id: "pastel", name: "Pastel Symmetry", promptSuffix: ", pastel color palette, soft symmetric composition, gentle gradients, muted tones"),
        .init(id: "technicolor", name: "Technicolor 1950s", promptSuffix: ", technicolor film process, vibrant saturated colors, 1950s Hollywood aesthetic, golden age cinema"),
        .init(id: "noir", name: "Film Noir", promptSuffix: ", film noir style, high contrast black and white, dramatic shadows, venetian blind lighting"),
        .init(id: "anime", name: "Anime", promptSuffix: ", anime art style, cel shaded, vibrant colors, detailed character design, studio ghibli inspired"),
        .init(id: "photorealistic", name: "Photorealistic", promptSuffix: ", ultra photorealistic, 8k, hyperdetailed, sharp focus, studio quality"),
        .init(id: "watercolor", name: "Watercolor", promptSuffix: ", watercolor painting style, soft washes, paper texture, artistic brush strokes"),
        .init(id: "neon", name: "Neon Cyberpunk", promptSuffix: ", neon-lit cyberpunk cityscape, rain reflections, holographic signs, blade runner atmosphere"),
    ]
}

public struct ImageGenerationRequest: Encodable, Sendable {
    public var prompt: String
    public var negativePrompt: String?
    public var model: String
    public var width: Int
    public var height: Int
    public var seed: Int?
    public var numImages: Int
    public var stylePreset: String?
    public var referenceImageUrls: [String]?
    public var workspaceId: String
    public var projectId: String?
    public var sceneId: String?
    /// The project's active style reference (its prompt fragment is already in `prompt`).
    public var styleReferenceId: String?
    public var styleReferenceName: String?

    public init(prompt: String, negativePrompt: String? = nil, model: String, width: Int, height: Int,
                seed: Int? = nil, numImages: Int = 1, stylePreset: String? = nil,
                referenceImageUrls: [String]? = nil, workspaceId: String, projectId: String? = nil, sceneId: String? = nil,
                styleReferenceId: String? = nil, styleReferenceName: String? = nil) {
        self.styleReferenceId = styleReferenceId
        self.styleReferenceName = styleReferenceName
        self.prompt = prompt
        self.negativePrompt = negativePrompt
        self.model = model
        self.width = width
        self.height = height
        self.seed = seed
        self.numImages = numImages
        self.stylePreset = stylePreset
        self.referenceImageUrls = referenceImageUrls
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.sceneId = sceneId
    }
}

public struct VideoGenerationRequest: Encodable, Sendable {
    public var prompt: String
    public var model: String
    /// Must be absolute — the server validates it with `z.string().url()`.
    public var sourceImageUrl: String?
    public var width: Int
    public var height: Int
    public var duration: Double?
    /// 0–100, how much the clip should move (the web's "Motion" slider). Omitted when nil.
    public var motionAmount: Int?
    /// Sound on or off, for a model with the choice (`VideoModel.audioChoice`: Veo 3). Omitted
    /// when nil: the server then makes sound (fal's default).
    public var generateAudio: Bool?
    public var workspaceId: String
    public var projectId: String?
    public var sceneId: String?

    public init(prompt: String, model: String, sourceImageUrl: String?, width: Int, height: Int,
                duration: Double?, motionAmount: Int? = nil, generateAudio: Bool? = nil, workspaceId: String, projectId: String? = nil,
                sceneId: String? = nil) {
        self.motionAmount = motionAmount
        self.generateAudio = generateAudio
        self.prompt = prompt
        self.model = model
        self.sourceImageUrl = sourceImageUrl
        self.width = width
        self.height = height
        self.duration = duration
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.sceneId = sceneId
    }
}

/// `POST /api/ai/generate-lipsync`: syncs a shot's video to an audio clip; the server adds
/// the result as a new take on the shot.
public struct LipsyncRequest: Encodable, Sendable {
    public var videoUrl: String
    public var audioTrackId: String
    public var audioSource = "track"
    public var shotStartTime: Double
    public var shotDuration: Double
    public var audioTimelineOffset: Double
    public var audioTrimStart: Double
    public var model: String
    public var workspaceId: String
    public var projectId: String?
    public var shotId: String?

    public init(videoUrl: String, audioTrackId: String, shotStartTime: Double, shotDuration: Double,
                audioTimelineOffset: Double, audioTrimStart: Double, model: String, workspaceId: String,
                projectId: String?, shotId: String?) {
        self.videoUrl = videoUrl
        self.audioTrackId = audioTrackId
        self.shotStartTime = shotStartTime
        self.shotDuration = shotDuration
        self.audioTimelineOffset = audioTimelineOffset
        self.audioTrimStart = audioTrimStart
        self.model = model
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.shotId = shotId
    }
}

/// Body of the **paid** `POST /api/ai/generate-talking-portrait` (Hedra, 2026-11-17): the
/// shot's still picture and the sound under it become a film of the person speaking, the shot's
/// new take. The picture and the sound are uploaded to Hedra as bytes.
public struct TalkingPortraitRequest: Encodable, Sendable {
    public var imageUrl: String
    public var audioTrackId: String
    public var shotStartTime: Double
    public var shotDuration: Double
    public var audioTimelineOffset: Double
    public var audioTrimStart: Double
    /// One of `ModelCatalog.portraitModels`.
    public var model: String
    public var prompt: String?
    public var workspaceId: String
    public var projectId: String?
    public var shotId: String?

    public init(imageUrl: String, audioTrackId: String, shotStartTime: Double, shotDuration: Double,
                audioTimelineOffset: Double, audioTrimStart: Double, model: String, prompt: String? = nil,
                workspaceId: String, projectId: String?, shotId: String?) {
        self.imageUrl = imageUrl
        self.audioTrackId = audioTrackId
        self.shotStartTime = shotStartTime
        self.shotDuration = shotDuration
        self.audioTimelineOffset = audioTimelineOffset
        self.audioTrimStart = audioTrimStart
        self.model = model
        self.prompt = prompt
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.shotId = shotId
    }
}

public struct GenerationStarted: Decodable, Sendable {
    public var generationId: String
    public var status: String
    public var estimatedCost: Double?
}

public struct Asset: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var type: String
    public var url: String
    public var thumbnailUrl: String?
    public var filename: String?
    public var mimeType: String?
    public var width: Int?
    public var height: Int?
    /// The server's notes on the asset. `animated: true`: an animated GIF or PNG.
    public var metadata: [String: JSONValue]?
    /// True when the server knows that the original file is not on its disk any more
    /// (`MediaAvailability`). Nil from a server that does not say: nothing is known.
    public var fileMissing: Bool? = nil
    /// With `fileMissing`: true when the thumbnail is gone too.
    public var thumbnailMissing: Bool? = nil
}

/// What the timeline says about a shot whose picture is an animated GIF or PNG.
public enum AnimatedStillText {
    /// The shot's help text.
    public static var help: String { L("animatedStill.help") }
    /// For VoiceOver, after the shot's name and length.
    public static var spoken: String { L("animatedStill.spoken") }
}

/// `GET /api/generations/:id`, used as a fallback when push events are missed.
public struct GenerationLog: Decodable, Sendable {
    public var id: String
    public var status: String
    public var resultAssetIds: [String]?
    public var error: String?
    public var model: String?
    public var provider: String?
    public var prompt: String?
    /// The row's metadata; for a failed generation it has `errorCode` (and `errorProvider`)
    /// since 2026-11-17: the code an HTTP error would have had.
    public var metadata: JSONValue?

    /// What a failed generation says: the app's text for its code, else the server's words.
    public var failureText: String? {
        error.map { ServerErrorText.jobFailure(error: $0, code: metadata?["errorCode"]?.stringValue, provider: metadata?["errorProvider"]?.stringValue) }
    }
}

public extension APIClient {
    /// The models the workspace offers (the register's, with their prices): every picker and
    /// every default is chosen from this.
    func modelCatalog(workspaceId: String) async throws -> ModelCatalog {
        #if DEBUG
        // A Debug run with `-debugModelCatalog`: the injected catalog, and nothing is asked of the server.
        if let injected = DebugModelCatalog.injected { return injected }
        #endif
        return try await get("/api/ai/models", query: ["workspaceId": workspaceId])
    }

    func workspaceSettings(_ workspaceId: String) async throws -> WorkspaceSettings {
        try await get("/api/workspaces/\(workspaceId)/settings")
    }

    func generateImage(_ request: ImageGenerationRequest) async throws -> GenerationStarted {
        try await post("/api/ai/generate", request)
    }

    func generateVideo(_ request: VideoGenerationRequest) async throws -> GenerationStarted {
        try await post("/api/ai/generate-video", request)
    }

    func generateLipsync(_ request: LipsyncRequest) async throws -> GenerationStarted {
        try await post("/api/ai/generate-lipsync", request)
    }

    /// **PAID** (Hedra). Only after the confirmation.
    func generateTalkingPortrait(_ request: TalkingPortraitRequest) async throws -> GenerationStarted {
        try await post("/api/ai/generate-talking-portrait", request)
    }

    func generation(_ id: String, timeout: TimeInterval? = nil) async throws -> GenerationLog {
        try await get("/api/generations/\(id)", timeout: timeout)
    }

    func asset(_ id: String) async throws -> Asset { try await get("/api/assets/\(id)") }
}
