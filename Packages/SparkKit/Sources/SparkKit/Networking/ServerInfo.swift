import Foundation

/// What a server tells a signed-in client about itself: `server` beside `data` in
/// `GET /api/auth/me`. (Not in `GET /health`, which answers anybody: whether the owner pays for
/// an analysis of every new picture is for the server's own users to know.)
public struct ServerInfo: Decodable, Sendable, Equatable {
    /// The server's owner turned on automatic image analysis (`AUTO_ANALYZE_UPLOADS=true`):
    /// every new picture is described by a vision model, paid with the owner's key. Nil: the
    /// server does not say (one from before the field).
    public var autoAnalyze: Bool?
    /// Where those analyses go and at what price (`server.autoAnalyzeBy`, sent only with
    /// `autoAnalyze: true`). Nil: the server does not say (one from before the field); the
    /// notices then say that the service is not named and the price is unknown.
    public var autoAnalyzeBy: AutoAnalyzeService?
    /// The server puts a deleted story or scene in the project's trash, where it can be restored
    /// (`structureTrash: true`). Nil: the server does not say. That is a server from before the
    /// field, which may or may not have the trash (`ProjectStore.checkStructureTrash` then asks
    /// for the trash itself).
    public var structureTrash: Bool?
    /// The server puts a whole project in the arbetsyta's trash (`projectTrash: true`), where
    /// it can be restored. Nil: a server from before that, which has no way to remove a
    /// project; the app then does not offer it.
    public var projectTrash: Bool?
    /// An audio clip has its own shared mute (`muted` in PATCH …/audio/:id), which a take's
    /// original is muted with. Nil: a server from before that; a take then mutes its original
    /// with volume 0, as before.
    public var audioClipMute: Bool?
    /// `POST …/audio/upload-wav` takes a WAV as the body, streamed, up to 2 GB (Send to Flimmer).
    public var audioWavUpload: Bool?
    /// The server stores a transcript per audio clip (`…/audio/:id/transcript`).
    public var transcripts: Bool?
    /// `DELETE /api/jobs/:id` cancels a running generation, upscale or 3D world. Nil: a server
    /// from before that; only a generation still in the app's own queue can be cancelled.
    public var jobCancel: Bool?
    /// The server's ffmpeg tone-maps an HLG or PQ film to SDR in a render and a thumbnail
    /// (videoproducer `lib/hdr.ts`). False: it cannot (older than ffmpeg 8), so such a film is
    /// rendered flat. Nil: a server from before that, which renders it flat too.
    public var hdrToSdr: Bool?
    /// `POST …/audio/upload-wav` and `POST …/timeline-tracks` take the `id` to give (one not in
    /// use), so a redo puts a clip or a track back with the id it had. Nil: a server from before
    /// that; a redo then makes new ids.
    public var redoIds: Bool?
    /// `DELETE …/audio/:id?keepFile=true` keeps an undone clip's file on the server,
    /// `POST …/audio/:id/restore-kept` puts the clip back from it with its id, and
    /// `DELETE …/audio/:id/kept` lets it go: a redo needs no file of the sibling's. Nil: a
    /// server from before that; a redo then needs the sibling's uploads.
    public var redoKeepsFiles: Bool?
    /// Collapsed takes: the clips' JSON has `takeGroupId` and `takeActive`, `PUT …/take-groups/:id`
    /// writes a whole take group, and PATCH refuses to unmute a take that is not active
    /// (`TakeGroups`). Nil: a server from before that; the app then shows no take groups and a
    /// new take mutes its original as before.
    public var takeGroups: Bool?
    /// Speech made with a cloned voice is marked on its clip (`clonedVoice` in the clips' JSON
    /// and in PATCH …/audio/:id, set only; a take gets its original's; the series' provider rules
    /// rule 9). Nil: a server from before that; the app then marks nothing.
    public var clonedVoice: Bool?
    /// `POST …/audio/:id/relink-takes` links takes to their original again: the undo of an
    /// original's delete gives the takes that were not deleted their link back. Nil: a server
    /// from before that; such a take then stays without its link.
    public var relinkTakes: Bool?
    /// `PUT …/take-groups` writes several take groups in one transaction, each with its own
    /// `ifActiveId`: one refused and none is written. A plan's ⌘Z, ⇧⌘Z and cancel use it.
    /// Nil: a server from before that; the groups are written one at a time, as before.
    public var takeGroupBatch: Bool?
    /// `GET /workspaces/:id/projects` lists the caller's projects in THAT workspace only, and every
    /// read follows the project rule. Nil: a server from before that, which
    /// listed every workspace's projects; `APIClient.projects(in:)` then filters the list itself.
    public var workspaceScopedProjects: Bool?
    /// Invite links: `POST/GET/DELETE /workspaces/:id/invites`, the preview and
    /// the acceptance. Nil: a server from before them; Workspace Settings › Members has no "Invite…".
    public var invites: Bool?
    /// The Copilot's listening (`analyze_audio`) asks the user before every call (block T): the
    /// server stops the turn with an `audio_analysis_request` and runs it only on the app's
    /// `{"decision":"run"}`. Nil: a server from before that, which listens at once; the Copilot
    /// then says so and sends `disableAudioAnalysis: true` (`CopilotListening`).
    public var audioAnalysisAsks: Bool?
    /// The Copilot keeps a turn by the app's id: `POST …/copilot/chat` takes
    /// `clientTurnId` (the same id again runs nothing: the kept turn, or 409 `turn_in_progress`)
    /// and answers the server's ids of both turns, and `GET …/copilot/history?order=newest` gives
    /// the newest first with `nextCursor`. Nil: a server from before that, which refuses the field;
    /// the Copilot then sends no id, reads the old order and finds a lost turn by its text.
    public var copilotClientTurnId: Bool?
    /// The screenplay tools' paid runs are kept on the server by the app's id: each
    /// route takes `clientRunId`, saves the answer before it is sent, and
    /// `GET …/screenplay/tool-runs?ids=` gives it back. Nil: a server from before that, which
    /// refuses the field; a run that was on its way when Flimmer quit then says "Avbröts…".
    public var toolRunIds: Bool?
    /// A radio play saves each line as it is made, a play a stopped helper or server left
    /// `generating` goes back to `draft` with them, and `POST /radio-plays/:id/cancel` stops a run
    /// before its next line. Nil: a server from before that; the sheet then offers
    /// no Avbryt.
    public var radioPlayResume: Bool?
    /// Library characters, locations and props have a name in the screenplay (`scriptName` in
    /// their JSON, POST and PATCH; block scriptname). Nil: a server from before that, which
    /// refuses the field with 400 `unknown_field`; the app then never sends it and does not
    /// offer Namn i manuset.
    public var libraryScriptName: Bool?

    public init(autoAnalyze: Bool? = nil, structureTrash: Bool? = nil, projectTrash: Bool? = nil, audioClipMute: Bool? = nil,
                audioWavUpload: Bool? = nil, transcripts: Bool? = nil, jobCancel: Bool? = nil, hdrToSdr: Bool? = nil, redoIds: Bool? = nil,
                redoKeepsFiles: Bool? = nil, takeGroups: Bool? = nil, clonedVoice: Bool? = nil, relinkTakes: Bool? = nil, takeGroupBatch: Bool? = nil,
                workspaceScopedProjects: Bool? = nil, invites: Bool? = nil, autoAnalyzeBy: AutoAnalyzeService? = nil,
                audioAnalysisAsks: Bool? = nil, copilotClientTurnId: Bool? = nil, toolRunIds: Bool? = nil, radioPlayResume: Bool? = nil,
                libraryScriptName: Bool? = nil) {
        self.autoAnalyze = autoAnalyze
        self.autoAnalyzeBy = autoAnalyzeBy
        self.structureTrash = structureTrash
        self.projectTrash = projectTrash
        self.audioClipMute = audioClipMute
        self.audioWavUpload = audioWavUpload
        self.transcripts = transcripts
        self.jobCancel = jobCancel
        self.hdrToSdr = hdrToSdr
        self.redoIds = redoIds
        self.redoKeepsFiles = redoKeepsFiles
        self.takeGroups = takeGroups
        self.clonedVoice = clonedVoice
        self.relinkTakes = relinkTakes
        self.takeGroupBatch = takeGroupBatch
        self.workspaceScopedProjects = workspaceScopedProjects
        self.invites = invites
        self.audioAnalysisAsks = audioAnalysisAsks
        self.copilotClientTurnId = copilotClientTurnId
        self.toolRunIds = toolRunIds
        self.radioPlayResume = radioPlayResume
        self.libraryScriptName = libraryScriptName
    }

    enum CodingKeys: String, CodingKey { case autoAnalyze, autoAnalyzeBy, structureTrash, projectTrash, audioClipMute, audioWavUpload, transcripts, jobCancel, hdrToSdr, redoIds, redoKeepsFiles, takeGroups, clonedVoice, relinkTakes, takeGroupBatch, workspaceScopedProjects, invites, audioAnalysisAsks, copilotClientTurnId, toolRunIds, radioPlayResume, libraryScriptName }

    /// Anything but a JSON boolean counts as not said.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        autoAnalyze = try? c?.decodeIfPresent(Bool.self, forKey: .autoAnalyze)
        autoAnalyzeBy = try? c?.decodeIfPresent(AutoAnalyzeService.self, forKey: .autoAnalyzeBy)
        structureTrash = try? c?.decodeIfPresent(Bool.self, forKey: .structureTrash)
        projectTrash = try? c?.decodeIfPresent(Bool.self, forKey: .projectTrash)
        audioClipMute = try? c?.decodeIfPresent(Bool.self, forKey: .audioClipMute)
        audioWavUpload = try? c?.decodeIfPresent(Bool.self, forKey: .audioWavUpload)
        transcripts = try? c?.decodeIfPresent(Bool.self, forKey: .transcripts)
        jobCancel = try? c?.decodeIfPresent(Bool.self, forKey: .jobCancel)
        hdrToSdr = try? c?.decodeIfPresent(Bool.self, forKey: .hdrToSdr)
        redoIds = try? c?.decodeIfPresent(Bool.self, forKey: .redoIds)
        redoKeepsFiles = try? c?.decodeIfPresent(Bool.self, forKey: .redoKeepsFiles)
        takeGroups = try? c?.decodeIfPresent(Bool.self, forKey: .takeGroups)
        clonedVoice = try? c?.decodeIfPresent(Bool.self, forKey: .clonedVoice)
        relinkTakes = try? c?.decodeIfPresent(Bool.self, forKey: .relinkTakes)
        takeGroupBatch = try? c?.decodeIfPresent(Bool.self, forKey: .takeGroupBatch)
        workspaceScopedProjects = try? c?.decodeIfPresent(Bool.self, forKey: .workspaceScopedProjects)
        invites = try? c?.decodeIfPresent(Bool.self, forKey: .invites)
        audioAnalysisAsks = try? c?.decodeIfPresent(Bool.self, forKey: .audioAnalysisAsks)
        copilotClientTurnId = try? c?.decodeIfPresent(Bool.self, forKey: .copilotClientTurnId)
        toolRunIds = try? c?.decodeIfPresent(Bool.self, forKey: .toolRunIds)
        radioPlayResume = try? c?.decodeIfPresent(Bool.self, forKey: .radioPlayResume)
        libraryScriptName = try? c?.decodeIfPresent(Bool.self, forKey: .libraryScriptName)
    }
}

/// The answer to `GET /api/auth/me`: the signed-in user, and what the server says about itself.
public struct SignedInAccount: Decodable, Sendable, Equatable {
    public var user: User
    /// Nil from a server that sends no `server` (or one this version cannot read).
    public var server: ServerInfo?

    enum CodingKeys: String, CodingKey { case user = "data", server }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        user = try c.decode(User.self, forKey: .user)
        // A `server` that is not an object must not stop the sign-in.
        server = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .server)) != nil
            ? try? c.decodeIfPresent(ServerInfo.self, forKey: .server) : nil
    }
}

public extension APIClient {
    /// `GET /api/auth/me` with what the server says about itself beside the user.
    func account() async throws -> SignedInAccount { try await getEnvelope("/api/auth/me") }
}

/// Where a server with automatic image analysis sends each new picture (`server.autoAnalyzeBy`):
/// the service and the model by name, and the price of one call in the shape of
/// `GET /api/ai/models`, nil when it is unknown (OpenRouter bills Gemini 2.5 Flash per token).
public struct AutoAnalyzeService: Decodable, Sendable, Equatable {
    public var service: String
    public var modelName: String
    public var price: ListedPrice?
    /// Whose key it runs on by default: `server` (the server has its own key for the service) or
    /// `none` (it has none: nothing is analysed, unless a workspace chose its own). Nil: the
    /// server does not say (one from before 2026-11-20).
    public var key: AutoAnalyzeKey?

    public init(service: String, modelName: String, price: ListedPrice? = nil, key: AutoAnalyzeKey? = nil) {
        self.service = service; self.modelName = modelName; self.price = price; self.key = key
    }

    enum CodingKeys: String, CodingKey { case service, modelName, price, key }

    /// A service or model without a name is not one the notice can say: nil for the whole.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        service = try c.decode(String.self, forKey: .service).trimmingCharacters(in: .whitespacesAndNewlines)
        modelName = try c.decode(String.self, forKey: .modelName).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty, !modelName.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .service, in: c, debugDescription: "no name")
        }
        // A price that cannot be read is an unknown price, never a reason to drop the service.
        price = (try? c.decodeIfPresent(ListedPrice.self, forKey: .price)) ?? nil
        key = ((try? c.decodeIfPresent(String.self, forKey: .key)) ?? nil).flatMap(AutoAnalyzeKey.init(rawValue:))
    }
}

/// Whose key an automatic analysis runs on (videoproducer services/workspace-keys.ts rule 4):
/// the server's own; the workspace's own, only when its owner or an administrator chose it
/// ("Använd vår nyckel för automatisk bildanalys", off by default); or none, and then nothing is
/// analysed and nothing is charged.
public enum AutoAnalyzeKey: String, Sendable, Equatable, Codable {
    case workspace, server
    /// `none`: no key for it (named so that it is never read as a missing value).
    case noKey = "none"
}

/// One workspace's automatic image analysis (`autoAnalysis` in `GET /workspaces/:id/settings`).
/// Every field nil when the server sent something this version cannot read.
public struct WorkspaceAutoAnalysis: Codable, Sendable, Hashable {
    /// The server has automatic analysis on.
    public var on: Bool?
    /// The owner or an administrator chose the workspace's own key for it.
    public var ownKey: Bool?
    /// Whose key it runs on now.
    public var key: AutoAnalyzeKey?

    public init(on: Bool? = nil, ownKey: Bool? = nil, key: AutoAnalyzeKey? = nil) { self.on = on; self.ownKey = ownKey; self.key = key }

    enum CodingKeys: String, CodingKey { case on, ownKey, key }

    /// Never fails: an odd value is not said.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        on = (try? c?.decodeIfPresent(Bool.self, forKey: .on)) ?? nil
        ownKey = (try? c?.decodeIfPresent(Bool.self, forKey: .ownKey)) ?? nil
        key = ((try? c?.decodeIfPresent(String.self, forKey: .key)) ?? nil).flatMap(AutoAnalyzeKey.init(rawValue:))
    }
}

/// What the app says about a server's automatic image analysis: in Inställningar → Server, and
/// in a line above every project for the members of its workspaces (`AutoAnalyzeProjectNotice`).
/// The app shows no paid dialog for these analyses (the operator chose them for the server, off
/// by default), so these are where a user learns that every image uploaded or generated is sent
/// to a service and costs money, with the price per image or "okänt pris".
public enum AutoAnalyzeNotice {
    /// "OpenRouter (Gemini 2.5 Flash)", or that the server does not name it.
    public static func serviceName(_ by: AutoAnalyzeService?) -> String {
        guard let by else { return L("autoAnalyze.service.unnamed") }
        return L("autoAnalyze.serviceModel", by.service, by.modelName)
    }

    /// The price of one image: "ca $0,42" for a known price per image or call, else "okänt pris".
    public static func priceText(_ by: AutoAnalyzeService?, locale: Locale = Localization.locale) -> String {
        if let price = by?.price, ["image", "request"].contains(price.per), price.currency.uppercased() == "USD",
           let amount = PaidPriceText.amount(.usd(price.amount), locale: locale) {
            return amount
        }
        return L("autoAnalyze.price.unknown")
    }

    /// "Den här servern analyserar nya bilder automatiskt: varje bild som laddas upp eller genereras skickas till … och kostar pengar."
    public static func title(_ server: ServerInfo?) -> String { L("autoAnalyze.title.sent", serviceName(server?.autoAnalyzeBy)) }
    /// "Pris per bild: …." with the price or "okänt pris".
    public static func price(_ server: ServerInfo?) -> String { L("autoAnalyze.pricePerImage", priceText(server?.autoAnalyzeBy)) }
    /// Whose key pays (the server's; a workspace's own only by its owner's or administrator's
    /// choice), how many analyses, and what is not analysed.
    public static var detail: String { L("autoAnalyze.detail.serverKey") }
    public static func accessibilityLabel(_ server: ServerInfo?) -> String { "\(title(server)) \(price(server)) \(detail)" }

    /// The server has no key of its own for the service: nothing is analysed and nothing is
    /// charged, except in a workspace that chose its own key. Nil when it has one or does not say.
    public static func noServerKeyLine(_ server: ServerInfo?) -> String? {
        guard let by = server?.autoAnalyzeBy, by.key == .noKey else { return nil }
        return L("autoAnalyze.noServerKey", by.service)
    }

    /// The line above a project: the same facts in one sentence, with whose key when the
    /// workspace's settings say it (`WorkspaceAutoAnalysis.key`).
    public static func projectLine(_ server: ServerInfo?, workspace: WorkspaceAutoAnalysis? = nil) -> String {
        let by = server?.autoAnalyzeBy
        switch workspace?.key {
        case .server: return L("autoAnalyze.projectLine.server", serviceName(by), priceText(by))
        case .workspace: return L("autoAnalyze.projectLine.workspace", serviceName(by), priceText(by))
        case .noKey: return L("autoAnalyze.projectLine.none", by?.service ?? serviceName(nil))
        case nil: return L("autoAnalyze.projectLine", serviceName(by), priceText(by))
        }
    }

    /// The project line is a warning (nothing is analysed) rather than a fact.
    public static func projectLineWarns(_ workspace: WorkspaceAutoAnalysis?) -> Bool { workspace?.key == .noKey }

    /// Shown only when a server said so itself: signed in to a server (never in local mode,
    /// where the app's own helper has the setting forced off) whose answer had
    /// `server.autoAnalyze: true`. An older server, which does not send the field, shows
    /// nothing, and so does a server that does not say it (the default: off).
    public static func isShown(server: ServerInfo?, isLocal: Bool, signedIn: Bool) -> Bool {
        signedIn && !isLocal && server?.autoAnalyze == true
    }
}
