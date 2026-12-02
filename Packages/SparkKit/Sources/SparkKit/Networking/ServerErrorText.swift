import Foundation

/// What the server said beside its `error` text: the stable `code` and the fields that go with
/// it (videoproducer `server/src/lib/http-errors.ts`). Carried by `APIError.server`.
public struct ServerAnswer: Equatable, Sendable {
    /// The server's `code`, as sent (also one this version of the app does not know).
    public var code: String
    /// Whether the answer is from Flimmer's own helper (local mode), not a server.
    public var isLocal: Bool
    /// With `missing_key` and `provider_error`: which provider.
    public var provider: String?
    /// The `id` an answer names (a server from before 2026-11-17 named the hidden-until-tried entry with `not_available`).
    public var id: String?
    /// With `media_format_refused`: what ffmpeg says the file is.
    public var format: String?
    /// With `film_not_readable`: what is wrong with the file.
    public var reason: String?
    /// With `not_found`, `not_in_trash` and `already_exists`: the kind of thing.
    public var what: String?
    /// With `internal_error`: the failure's own words, when the server had any.
    public var detail: String?
    /// What is missing, by its id in the register of what may need installing (`Requirements`):
    /// with `needs_ffmpeg`, `missing_encoder`, `comfyui_not_connected`, `model_missing`,
    /// `model_unavailable`, and `unknown_model` for a model that has an entry (2026-11-20).
    public var requirement: String?
    /// With `not_found` and `what: "media"`: the request field the file was named in (on a canvas
    /// save, the place in the node: `data.url`).
    public var field: String?
    /// With a canvas save the server refused for a file the user cannot reach: the
    /// first node that names one, and every one (at most 100). `CanvasMediaRefusal`.
    public var nodeId: String?
    public var nodeIds: [String]?

    public init(code: String, isLocal: Bool = false, provider: String? = nil, id: String? = nil, format: String? = nil,
                reason: String? = nil, what: String? = nil, detail: String? = nil, requirement: String? = nil,
                field: String? = nil, nodeId: String? = nil, nodeIds: [String]? = nil) {
        self.requirement = requirement
        self.field = field
        self.nodeId = nodeId
        self.nodeIds = nodeIds
        self.code = code
        self.isLocal = isLocal
        self.provider = provider
        self.id = id
        self.format = format
        self.reason = reason
        self.what = what
        self.detail = detail
    }
}

/// Every code the server can answer an error with: its list, `server/src/lib/error-codes.json`
/// in videoproducer, case for case. `ServerErrorTextTests` reads that file and fails a code
/// that is missing here; the compiler fails a case without a text (`ServerErrorText.text`).
public enum ServerErrorCode: String, CaseIterable, Sendable {
    case internalError = "internal_error"
    case providerError = "provider_error"
    /// The provider says the account has no credits or quota left; `error` is its own words.
    case providerOutOfCredits = "provider_out_of_credits"
    /// The provider does not take the API key; `error` is its own words.
    case providerKeyRejected = "provider_key_rejected"
    case validationFailed = "validation_failed"
    case invalidRequest = "invalid_request"
    case unknownField = "unknown_field"
    case unauthenticated
    case invalidCredentials = "invalid_credentials"
    case tooManyAttempts = "too_many_attempts"
    case wrongCurrentPassword = "wrong_current_password"
    case invalidResetToken = "invalid_reset_token"
    case emailTaken = "email_taken"
    /// The server makes no accounts through the API (`REGISTRATION=closed`, the default in production).
    case registrationClosed = "registration_closed"
    /// The address is the server administrator's (`SERVER_ADMIN_EMAILS`): made on the server only.
    case emailReserved = "email_reserved"
    /// An invite link: not known, or revoked (the same answer).
    case inviteNotFound = "invite_not_found"
    case inviteExpired = "invite_expired"
    case inviteUsed = "invite_used"
    /// An invite gives editor or viewer, never admin or owner.
    case inviteRoleNotAllowed = "invite_role_not_allowed"
    /// The link is locked to another address than the account's.
    case inviteEmailMismatch = "invite_email_mismatch"
    case forbidden
    case readOnly = "read_only"
    case notAMember = "not_a_member"
    case adminRequired = "admin_required"
    case ownerRequired = "owner_required"
    case serverAdminRequired = "server_admin_required"
    case ownCommentsOnly = "own_comments_only"
    case builtinPreset = "builtin_preset"
    case cannotRemoveSelf = "cannot_remove_self"
    case ownerRoleFixed = "owner_role_fixed"
    case notFound = "not_found"
    case noSuchUser = "no_such_user"
    case notInTrash = "not_in_trash"
    case storyInTrash = "story_in_trash"
    case sceneInTrash = "scene_in_trash"
    case alreadyExists = "already_exists"
    /// A redo: the file of a clip an undo took away is no longer kept on the server.
    case keptFileGone = "kept_file_gone"
    case alreadyMember = "already_member"
    case assetInUse = "asset_in_use"
    case trackLocked = "track_locked"
    case trackHasClips = "track_has_clips"
    /// Collapsed takes (`PUT …/take-groups/:id`, `server.takeGroups`): a clip of another group,
    /// a group of one, a member heard that is not active, a member left out of the body; a PATCH
    /// that unmutes a take that is not active; a write after someone else's change (`ifActiveId`).
    case inOtherGroup = "in_other_group"
    case groupTooSmall = "group_too_small"
    case takeInvariant = "take_invariant"
    case unlistedMember = "unlisted_member"
    case takeNotActive = "take_not_active"
    case stale = "stale"
    /// The Copilot turn with this `clientTurnId` is still waiting for the model.
    case turnInProgress = "turn_in_progress"
    /// The screenplay tool run with this `clientRunId` is still on its way.
    case runInProgress = "run_in_progress"
    /// The screenplay tool run has no answer: the server stopped in the middle of it.
    case runInterrupted = "run_interrupted"
    /// The radio play is being generated: nothing was started again.
    case generationInProgress = "generation_in_progress"
    /// The radio play is not being generated: there is nothing to stop.
    case notGenerating = "not_generating"
    /// The app's X-Flimmer-Track-Name was not a pattern the server takes (`TimelineTrack.nameHeaderValue`).
    case invalidTrackName = "invalid_track_name"
    /// The server does not offer the provider at all (ElevenLabs: local mode only).
    case providerNotOffered = "provider_not_offered"
    /// The job to cancel had already finished, or was storing its result (`DELETE /api/jobs/:id`).
    case jobFinished = "job_finished"
    // A transcript the server would not store (videoproducer `lib/transcript.ts`).
    case transcriptTimeBase = "transcript_time_base"
    case transcriptDurationMismatch = "transcript_duration_mismatch"
    case transcriptWordsOutOfRange = "transcript_words_out_of_range"
    case transcriptWordsNotOrdered = "transcript_words_not_ordered"
    case transcriptSourceProvider = "transcript_source_provider"
    case transcriptTooLarge = "transcript_too_large"
    case transcriptEditedExists = "transcript_edited_exists"
    case lastClip = "last_clip"
    case shareLinkExpired = "share_link_expired"
    case passwordRequired = "password_required"
    case wrongPassword = "wrong_password"
    case noFile = "no_file"
    case fileTooLarge = "file_too_large"
    case packageTooLarge = "package_too_large"
    case packageInvalid = "package_invalid"
    case packageNewerFormat = "package_newer_format"
    case packageMediaMismatch = "package_media_mismatch"
    case notEnoughSpace = "not_enough_space"
    case unsupportedFileType = "unsupported_file_type"
    case uploadRefused = "upload_refused"
    case attachmentUnreadable = "attachment_unreadable"
    case pdfUnreadable = "pdf_unreadable"
    case pdfNoText = "pdf_no_text"
    case modelFormat = "model_format"
    case modelTooLarge = "model_too_large"
    case modelNotGLB = "model_not_glb"
    case modelNotGLTF = "model_not_gltf"
    case modelNotPLY = "model_not_ply"
    case modelNotUSDZ = "model_not_usdz"
    case modelTruncated = "model_truncated"
    case modelVersion = "model_version"
    case gltfExternalFiles = "gltf_external_files"
    case mediaFormatRefused = "media_format_refused"
    case filmNotReadable = "film_not_readable"
    case mediaReferenceRefused = "media_reference_refused"
    case needsFfmpeg = "needs_ffmpeg"
    /// The old name of `needs_ffmpeg` in a render's failure, an alias while servers change (2026-11-20).
    case ffmpegMissing = "ffmpeg_missing"
    case missingEncoder = "missing_encoder"
    case missingKey = "missing_key"
    case unknownModel = "unknown_model"
    /// A local model is not installed (Ollama has no model by that name): 422, `requirement` names it.
    case modelMissing = "model_missing"
    /// The local model server does not answer (Ollama): 503, `requirement` "ollama".
    case modelUnavailable = "model_unavailable"
    case unknownLipsyncModel = "unknown_lipsync_model"
    case referenceNotSupported = "reference_not_supported"
    case referenceRequired = "reference_required"
    case endpointNotAllowed = "endpoint_not_allowed"
    case providerHostRefused = "provider_host_refused"
    case falUploadRefused = "fal_upload_refused"
    case invalidFalUploadAccess = "invalid_fal_upload_access"
    case invalidAutoAnalyzeOwnKey = "invalid_auto_analyze_own_key"
    case resultNotStored = "result_not_stored"
    /// `GET /health/ready`: the server's database does not answer.
    case dbUnavailable = "db_unavailable"
    case secretUnreadable = "secret_unreadable"
    case comfyUINotConnected = "comfyui_not_connected"
    case comfyUIHostNotAllowed = "comfyui_host_not_allowed"
    case aiResponseUnreadable = "ai_response_unreadable"
    case aiTimeout = "ai_timeout"
    case proposalSettled = "proposal_settled"
    case nothingToRender = "nothing_to_render"
    case noScenes = "no_scenes"
    case noImages = "no_images"
    case noVisualDescription = "no_visual_description"
    case noDialogue = "no_dialogue"
    case noVoicesAssigned = "no_voices_assigned"
    case emptyScript = "empty_script"
    /// PATCH /scripts/:id with `content` alone for a screenplay that has a document (content follows the document).
    case contentFollowsDocument = "content_follows_document"
    case notReady = "not_ready"
    case localMode = "local_mode"
    case shuttingDown = "shutting_down"
    case badHost = "bad_host"
    case webOrigin = "web_origin"
    case badSecret = "bad_secret"
    case recoveryNeeded = "recovery_needed"
    case restoreFailed = "restore_failed"
    case resetFailed = "reset_failed"
}

/// The app's own text for a server error, looked up ON ITS CODE, in the app's language.
///
/// The server's `error` text is English and written for logs and agents; it is shown to the
/// user only where the words themselves are the message: a provider's own error
/// (`provider_error`, word for word), the failure's own words in an `internal_error`, and
/// what a hand-checked request or a refused upload was told. A code this version of the app
/// does not know has no text here, and the server's text is shown as it is.
public enum ServerErrorText {
    /// The provider of an answer by the name the user knows ("fal.ai"), or as the server wrote it.
    static func providerName(_ answer: ServerAnswer) -> String? {
        guard let provider = answer.provider, !provider.isEmpty else { return nil }
        return ProviderName.keyProvider(for: provider)?.title ?? provider
    }

    /// What a FAILED JOB says: an error that is not an HTTP answer (a generation's saved error,
    /// the `generation:failed` event) has the same `code` beside its words since 2026-11-17
    /// (`metadata.errorCode` on the row, `code` in the event). With a code the app knows, the
    /// app's own text for it; else the server's words as they are.
    public static func jobFailure(error: String, code: String?, provider: String?) -> String {
        guard let code, !code.isEmpty else { return error }
        return text(for: ServerAnswer(code: code, provider: provider), error: error) ?? error
    }

    /// The text for `answer`, or nil for a code the app does not know. `error`: the server's own text.
    public static func text(for answer: ServerAnswer, error: String) -> String? {
        ServerErrorCode(rawValue: answer.code).map { text(for: $0, answer: answer, error: error) }
    }

    public static func text(for code: ServerErrorCode, answer: ServerAnswer, error: String) -> String {
        switch code {
        // The words are the message.
        case .providerError: error
        // The app's own sentence for what it is, with the provider's words under it, word for word.
        case .providerOutOfCredits:
            providerName(answer).map { L("serverError.providerOutOfCredits", $0, error) } ?? L("serverError.providerOutOfCredits.unnamed", error)
        case .providerKeyRejected:
            providerName(answer).map { L("serverError.providerKeyRejected", $0, error) } ?? L("serverError.providerKeyRejected.unnamed", error)
        case .internalError: answer.detail.flatMap { $0.isEmpty ? nil : $0 } ?? L("serverError.internal")
        case .invalidRequest: L("serverError.invalidRequest", error)
        case .uploadRefused: L("serverError.uploadRefused", error)
        case .restoreFailed: L("serverError.restoreFailed", error)
        case .resetFailed: L("serverError.resetFailed", error)

        case .validationFailed: L("serverError.validationFailed")
        case .unknownField: L("serverError.unknownField")
        case .unauthenticated: L("error.api.unauthorized")
        case .invalidCredentials: L("error.api.invalidCredentials")
        case .tooManyAttempts: L("serverError.tooManyAttempts")
        case .wrongCurrentPassword: L("serverError.wrongCurrentPassword")
        case .invalidResetToken: L("serverError.invalidResetToken")
        case .emailTaken: L("serverError.emailTaken")
        case .registrationClosed: L("serverError.registrationClosed")
        case .emailReserved: L("serverError.emailReserved")
        case .inviteNotFound: L("serverError.inviteNotFound")
        case .inviteExpired: L("serverError.inviteExpired")
        case .inviteUsed: L("serverError.inviteUsed")
        case .inviteRoleNotAllowed: L("serverError.inviteRoleNotAllowed")
        case .inviteEmailMismatch: L("serverError.inviteEmailMismatch")

        case .forbidden: L("serverError.forbidden")
        case .readOnly: PermissionText.readOnly
        case .notAMember: PermissionText.notMember
        case .adminRequired: PermissionText.adminOnly
        case .ownerRequired: PermissionText.ownerOnly
        case .serverAdminRequired: L("serverError.serverAdminRequired")
        case .ownCommentsOnly: L("serverError.ownCommentsOnly")
        case .builtinPreset: L("serverError.builtinPreset")
        case .cannotRemoveSelf: L("serverError.cannotRemoveSelf")
        case .ownerRoleFixed: L("serverError.ownerRoleFixed")

        case .notFound: L("serverError.notFound")
        case .noSuchUser: L("serverError.noSuchUser")
        case .notInTrash: L("serverError.notInTrash")
        case .storyInTrash: L("serverError.storyInTrash")
        case .sceneInTrash: L("serverError.sceneInTrash")
        case .alreadyExists: L("serverError.alreadyExists")
        case .keptFileGone: L("serverError.keptFileGone")
        case .alreadyMember: L("serverError.alreadyMember")
        case .assetInUse: L("serverError.assetInUse")
        case .trackLocked: L("serverError.trackLocked")
        case .trackHasClips: L("serverError.trackHasClips")
        case .inOtherGroup: L("serverError.inOtherGroup")
        case .groupTooSmall: L("serverError.groupTooSmall")
        case .takeInvariant: L("serverError.takeInvariant")
        case .unlistedMember: L("serverError.unlistedMember")
        case .takeNotActive: L("serverError.takeNotActive")
        case .stale: L("serverError.stale")
        case .turnInProgress: L("serverError.turnInProgress")
        case .runInProgress: L("serverError.runInProgress")
        case .runInterrupted: L("serverError.runInterrupted")
        case .generationInProgress: L("serverError.generationInProgress")
        case .notGenerating: L("serverError.notGenerating")
        case .invalidTrackName: L("serverError.invalidTrackName")
        case .providerNotOffered: L("serverError.providerNotOffered")
        case .jobFinished: L("serverError.jobFinished")
        case .transcriptTimeBase: L("serverError.transcriptTimeBase")
        case .transcriptDurationMismatch: L("serverError.transcriptDurationMismatch")
        case .transcriptWordsOutOfRange: L("serverError.transcriptWordsOutOfRange")
        case .transcriptWordsNotOrdered: L("serverError.transcriptWordsNotOrdered")
        case .transcriptSourceProvider: L("serverError.transcriptSourceProvider")
        case .transcriptTooLarge: L("serverError.transcriptTooLarge")
        case .transcriptEditedExists: L("serverError.transcriptEditedExists")
        case .lastClip: L("serverError.lastClip")
        case .shareLinkExpired: L("serverError.shareLinkExpired")
        case .passwordRequired: L("serverError.passwordRequired")
        case .wrongPassword: L("serverError.wrongPassword")

        case .noFile: L("serverError.noFile")
        case .fileTooLarge: L("serverError.fileTooLarge")
        case .packageTooLarge: L("serverError.packageTooLarge")
        case .packageInvalid: L("serverError.packageInvalid")
        case .packageNewerFormat: L("serverError.packageNewerFormat")
        case .packageMediaMismatch: L("serverError.packageMediaMismatch")
        case .notEnoughSpace: answer.isLocal ? L("serverError.notEnoughSpace.local") : L("serverError.notEnoughSpace")
        case .unsupportedFileType: L("serverError.unsupportedFileType")
        case .attachmentUnreadable: L("serverError.attachmentUnreadable")
        case .pdfUnreadable: L("serverError.pdfUnreadable")
        case .pdfNoText: L("serverError.pdfNoText")
        case .modelFormat: L("serverError.modelFormat")
        case .modelTooLarge: L("serverError.modelTooLarge")
        case .modelNotGLB: L("serverError.modelNotFormat", "GLB") // i18n:ok a file format's name
        case .modelNotGLTF: L("serverError.modelNotFormat", "glTF") // i18n:ok a file format's name
        case .modelNotPLY: L("serverError.modelNotFormat", "PLY") // i18n:ok a file format's name
        case .modelNotUSDZ: L("serverError.modelNotFormat", "USDZ") // i18n:ok a file format's name
        case .modelTruncated: L("serverError.modelTruncated")
        case .modelVersion: L("serverError.modelVersion")
        case .gltfExternalFiles: L("serverError.gltfExternalFiles")
        case .mediaFormatRefused: MediaFormatText.refused(format: answer.format, isLocal: answer.isLocal)
        case .filmNotReadable: FilmNotReadableText.refused(reason: answer.reason)
        case .mediaReferenceRefused: MediaReferenceText.refused
        case .needsFfmpeg: LocalModeText.needsFfmpeg
        case .ffmpegMissing: L("render.failed.ffmpegMissing")
        case .missingEncoder: L("serverError.missingEncoder")

        case .missingKey: MissingProviderKey.serverAnswer(provider: answer.provider, isLocal: answer.isLocal)
        case .unknownModel: L("serverError.unknownModel")
        case .modelMissing: L("serverError.modelMissing")
        case .modelUnavailable: L("serverError.modelUnavailable")
        case .unknownLipsyncModel: L("serverError.unknownLipsyncModel")
        case .referenceNotSupported: L("serverError.referenceNotSupported")
        case .referenceRequired: L("serverError.referenceRequired")
        case .endpointNotAllowed: L("serverError.endpointNotAllowed")
        case .providerHostRefused: L("serverError.providerHostRefused")
        case .falUploadRefused: L("serverError.falUploadRefused")
        case .invalidFalUploadAccess: L("serverError.invalidFalUploadAccess")
        case .invalidAutoAnalyzeOwnKey: L("serverError.invalidAutoAnalyzeOwnKey")
        case .resultNotStored: L("serverError.resultNotStored")
        case .dbUnavailable: L("serverError.dbUnavailable")
        case .secretUnreadable: L("serverError.secretUnreadable")
        case .comfyUINotConnected: L("serverError.comfyUINotConnected")
        case .comfyUIHostNotAllowed: L("serverError.comfyUIHostNotAllowed")
        case .aiResponseUnreadable: L("serverError.aiResponseUnreadable")
        case .aiTimeout: L("serverError.aiTimeout")
        case .proposalSettled: L("serverError.proposalSettled")

        case .nothingToRender: L("serverError.nothingToRender")
        case .noScenes: L("serverError.noScenes")
        case .noImages: L("serverError.noImages")
        case .noVisualDescription: L("serverError.noVisualDescription")
        case .noDialogue: L("serverError.noDialogue")
        case .noVoicesAssigned: L("serverError.noVoicesAssigned")
        case .emptyScript: L("serverError.emptyScript")
        case .contentFollowsDocument: L("serverError.contentFollowsDocument")
        case .notReady: L("serverError.notReady")

        case .localMode: LocalKeyText.needsServer
        case .shuttingDown: L("serverError.shuttingDown")
        case .badHost, .webOrigin, .badSecret: L("serverError.helperRefused")
        case .recoveryNeeded: L("serverError.recoveryNeeded")
        }
    }
}
