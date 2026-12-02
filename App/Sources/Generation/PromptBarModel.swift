import Foundation
import Observation
import SparkKit

/// State behind the prompt bar: model choice, dimensions, style, prompt and mentions.
@MainActor
@Observable
final class PromptBarModel {
    enum Mode: String, CaseIterable, Identifiable {
        case image, video
        var id: String { rawValue }
        var title: String { self == .image ? L("promptBar.mode.image") : L("promptBar.mode.video") }
    }

    var mode: Mode = .image { didSet { clampDimension() } }
    var prompt = "" {
        didSet {
            guard prompt != oldValue else { return }
            mentionIndex = 0
            mentionsDismissedFor = nil
            // An edit after a replacement ends the way back: it would throw away what was typed since.
            if let takeBack, !takeBack.isValid(forCurrent: prompt) { self.takeBack = nil }
        }
    }
    /// The way back after something else replaced what was typed (`offer`): the line under the
    /// bar with Ta tillbaka. Gone when the bar is edited or sent.
    private(set) var takeBack: PromptTakeBack?
    /// What the image should not contain; only sent to models that take a negative prompt.
    var negativePrompt = ""
    var catalog = ModelCatalog()
    var imageModelID: String? { didSet { remember(imageModelID, key: "imageModel"); clampDimension() } }
    var videoModelID: String? { didSet { remember(videoModelID, key: "videoModel"); clampDimension(); snapLength() } }
    var dimension: OutputSize?
    var numImages = 1
    var stylePresetID: String?
    var videoDuration: Double = 5
    /// How many pictures are selected on the canvas (the bar's view keeps it): what decides
    /// whether a model that needs a start picture can send, and the line about pictures a model
    /// does not use.
    var selectedPictures = 0
    /// The web's "Motion" slider, 0–100; sent as `motionAmount` with every video.
    var motionAmount: Double = 50
    /// "Med ljud" / "With Audio": whether a model with the choice (Veo 3, `VideoModel.audioChoice`)
    /// makes sound. On by default, as the server and fal; sent as `generateAudio`, and the price follows it.
    var generateAudio = true

    /// The sound as the request sends it: the choice for a model that has it, nil (nothing sent) for any other.
    func audioAsked(for model: VideoModel?) -> Bool? { model?.audioChoice == true ? generateAudio : nil }

    // MARK: Camera bag and own presets

    /// Off by default: the camera is only added to the prompt when the user asks for it.
    /// (The web client always appends it; here a plain prompt stays a plain prompt.)
    var cameraEnabled = false
    var camera = CameraSettings()
    /// Per-Mac storage, like the web client's localStorage.
    @ObservationIgnored private let presets = PromptPresetStore()
    private(set) var customStyles: [StylePreset] = []
    private(set) var cameraPresets: [CameraPreset] = []
    private(set) var cameraTypes: [String] = CameraSettings.builtInCameraTypes
    private(set) var lenses: [String] = CameraSettings.builtInLenses

    init() { reloadPresets() }

    private func reloadPresets() {
        customStyles = presets.customStyles
        cameraPresets = presets.cameraPresets
        cameraTypes = presets.cameraTypes
        lenses = presets.lenses
    }

    var allStyles: [StylePreset] { StylePreset.all + customStyles }
    var selectedStyle: StylePreset? { allStyles.first { $0.id == stylePresetID } }

    /// Saves a new style and selects it. False when the name or the keywords are blank.
    @discardableResult
    func addStyle(name: String, keywords: String) -> Bool {
        guard let style = presets.addStyle(name: name, keywords: keywords) else { return false }
        reloadPresets()
        stylePresetID = style.id
        return true
    }

    /// One undo step on `undoManager` (the history of the mode in front): ⌘Z puts the style back.
    func removeStyle(_ id: String, undoManager: UndoManager?) {
        presets.removeStyle(id, undoManager: undoManager) { [weak self] in self?.reloadPresets() }
        if stylePresetID == id { stylePresetID = nil }
        reloadPresets()
    }

    @discardableResult
    func saveCameraPreset(name: String) -> Bool {
        guard presets.addCameraPreset(name: name, settings: camera) != nil else { return false }
        reloadPresets()
        return true
    }

    func applyCameraPreset(_ preset: CameraPreset) {
        camera = preset.settings
        cameraEnabled = true
    }

    func removeCameraPreset(_ id: String, undoManager: UndoManager?) {
        presets.removeCameraPreset(id, undoManager: undoManager) { [weak self] in self?.reloadPresets() }
        reloadPresets()
    }

    var cameraTypeIsCustom: Bool { !CameraSettings.builtInCameraTypes.contains(camera.cameraType) }
    var lensIsCustom: Bool { !CameraSettings.builtInLenses.contains(camera.lens) }

    /// Adds the type (if new) and selects it.
    func addCameraType(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets.addCameraType(name)
        reloadPresets()
        if cameraTypes.contains(name) { camera.cameraType = name }
    }

    func removeSelectedCameraType(undoManager: UndoManager?) {
        guard cameraTypeIsCustom else { return }
        presets.removeCameraType(camera.cameraType, undoManager: undoManager) { [weak self] in self?.reloadPresets() }
        camera.cameraType = CameraSettings().cameraType
        reloadPresets()
    }

    func addLens(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets.addLens(name)
        reloadPresets()
        if lenses.contains(name) { camera.lens = name }
    }

    func removeSelectedLens(undoManager: UndoManager?) {
        guard lensIsCustom else { return }
        presets.removeLens(camera.lens, undoManager: undoManager) { [weak self] in self?.reloadPresets() }
        camera.lens = CameraSettings().lens
        reloadPresets()
    }

    var supportsNegativePrompt: Bool { imageModel?.supportsNegativePrompt == true }

    /// How many of the secondary options (the "Fler alternativ" popover) change what is sent.
    var activeOptionCount: Int {
        switch mode {
        case .image:
            (PromptComposer.negativePrompt(negativePrompt, model: imageModel) != nil ? 1 : 0) + (cameraEnabled ? 1 : 0)
        case .video:
            PromptComposer.motionAmount(motionAmount) != 50 ? 1 : 0
        }
    }
    /// The project's active style reference; its fragment is appended to image prompts.
    private(set) var activeStyle: StyleReference?
    /// Lets the user generate one-off without the style.
    var useStyle = true
    /// Source of @mention candidates and their reference images.
    @ObservationIgnored weak var library: LibraryStore?
    var mentionCandidates: [Mentions.Candidate] { library?.mentionCandidates ?? [] }
    private(set) var loadError: String?
    private(set) var isLoaded = false
    var submitError: String?
    /// The workspace's stored keys (provider → masked key); nil until loaded or if the
    /// settings could not be read.
    private(set) var apiKeys: [String: String?]?
    /// Set by "Försök ändå": the server may have its own keys that the workspace settings
    /// don't show, so a missing workspace key must not be a dead end.
    var ignoreMissingKey = false
    /// Bumped to ask the prompt bar to take keyboard focus (⌘L, menu bar, palette).
    private(set) var focusRequest = 0
    /// A request the bar has not taken yet, e.g. made from another view before the canvas
    /// (and so the bar) was on screen.
    @ObservationIgnored private var focusPending = false

    func requestFocus() {
        focusPending = true
        focusRequest += 1
    }

    /// True once for each request: the bar takes focus when it appears or when asked.
    func takeFocusRequest() -> Bool {
        defer { focusPending = false }
        return focusPending
    }

    var imageModel: ImageModel? { catalog.models.first { $0.id == imageModelID } }
    var videoModel: VideoModel? { catalog.videoModels.first { $0.id == videoModelID } }

    var dimensions: [OutputSize] {
        (mode == .image ? imageModel?.dimensions : videoModel?.dimensions) ?? []
    }

    var mentionSuggestions: [Mentions.Candidate] {
        guard mentionsDismissedFor != prompt, let q = Mentions.activeQuery(in: prompt, candidates: mentionCandidates) else { return [] }
        return Mentions.suggestions(for: q, in: mentionCandidates)
    }

    /// The highlighted row in the suggestion list; back to the first whenever the text changes.
    private(set) var mentionIndex = 0
    /// Set by Esc: the list stays away until the prompt changes.
    private var mentionsDismissedFor: String?

    /// The suggestion ⏎ or Tab would insert.
    var selectedMention: Mentions.Candidate? {
        let list = mentionSuggestions
        return list.isEmpty ? nil : list[Mentions.move(mentionIndex, by: 0, count: list.count)]
    }

    /// ↑/↓ in the suggestion list. False when there is no list, so the key moves the cursor.
    func moveMentionSelection(by delta: Int) -> Bool {
        let count = mentionSuggestions.count
        guard count > 0 else { return false }
        mentionIndex = Mentions.move(mentionIndex, by: delta, count: count)
        return true
    }

    /// ⏎/Tab: inserts the highlighted suggestion. False when there is no list.
    func acceptMention() -> Bool {
        guard let candidate = selectedMention else { return false }
        completeMention(candidate)
        return true
    }

    /// Esc: hides the list. False when there is no list.
    func dismissMentions() -> Bool {
        guard !mentionSuggestions.isEmpty else { return false }
        mentionsDismissedFor = prompt
        return true
    }

    /// What pressing send would cost with the current choices. (Per-token "image" prices
    /// of catalog-discovered models count as unknown; see `CostEstimate.image`.)
    var costEstimate: CostEstimate {
        switch mode {
        // At the size asked for (a price per megapixel) and with the reference pictures that go
        // with it (a price only for the call with, or without, them).
        case .image: .image(imageModel, count: numImages, width: dimension?.width, height: dimension?.height, references: references(for: imageModel))
        // A model billed by length: its price per second times the length that will be asked for.
        // At the size asked for too: Wan 2.5's resolution follows it (720p at 1280 × 720).
        case .video: .video(videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height, audio: audioAsked(for: videoModel))
        }
    }

    /// How many reference pictures pressing send would send with `model`: the selected pictures
    /// and the ones named with @, at most as many as the model takes (none for one that takes none).
    func references(for model: ImageModel?) -> Int {
        guard let model else { return 0 }
        let wanted = selectedPictures + Mentions.referencedAssetIds(in: prompt, candidates: mentionCandidates).count
        return min(wanted, model.referenceImages ?? wanted)
    }

    /// One picture on `model` as the model menu shows it (the window's price): at the bar's size
    /// in the model's own sizes (the same label, else its first) and with the pictures that would go.
    func menuEstimate(_ model: ImageModel) -> CostEstimate {
        let size = model.dimensions.first { $0.label == dimension?.label } ?? model.dimensions.first ?? dimension
        return .shownImage(model, width: size?.width, height: size?.height, references: references(for: model))
    }

    /// A video model as the model menu shows it: its price per second at what the server sends,
    /// else one clip at the bar's length.
    /// At the bar's size in the model's own sizes (the same label, else its first): a resolution can follow it (Wan 2.5).
    func menuEstimate(_ model: VideoModel) -> (CostEstimate, perSecond: Bool) {
        let size = model.dimensions.first { $0.label == dimension?.label } ?? model.dimensions.first ?? dimension
        if let perSecond = model.price?.perSecond(width: size?.width, height: size?.height, audio: audioAsked(for: model)) ?? (model.price == nil ? model.costPerSecond : nil) {
            return (.shown(.usd(perSecond), origin: model.priceOrigin), true)
        }
        return (.shownVideo(model, seconds: model.length(for: videoDuration), width: size?.width, height: size?.height, audio: audioAsked(for: model)), false)
    }

    /// The length that will be asked for: one the model takes (`VideoModel.length(for:)`), as the server does.
    var askedLength: Double { videoModel?.length(for: videoDuration) ?? videoDuration }

    /// The length picker jumps to the lengths the model takes (the register's fixed parameters).
    private func snapLength() {
        guard let model = videoModel else { return }
        videoDuration = model.length(for: videoDuration)
    }

    /// One step of the length picker: to the next length the model takes, up or down.
    func stepLength(up: Bool) {
        guard let lengths = videoModel?.offeredLengths, !lengths.isEmpty else { return }
        let current = askedLength
        if up { videoDuration = lengths.first { $0 > current } ?? lengths.last! } else { videoDuration = lengths.last { $0 < current } ?? lengths.first! }
    }

    /// A video model that cannot run without a start picture, and none is selected.
    var needsStartPicture: Bool { mode == .video && videoModel?.imageRequired == true && selectedPictures == 0 }

    /// The selected pictures the model will not take, said in the bar (nil: every one is used).
    /// They are not sent: a reference a model has no field for did nothing, and the server
    /// refuses it now (`reference_not_supported`).
    var pictureNote: String? {
        guard selectedPictures > 0 else { return nil }
        switch mode {
        case .image:
            guard let model = imageModel, let max = model.referenceImages else { return nil }
            if max == 0 { return L("promptBar.references.none", model.name) }
            return selectedPictures > max ? L("promptBar.references.max", count: max, model.name) : nil
        case .video:
            guard let model = videoModel, !model.takesStartPicture else { return nil }
            return L("promptBar.startImage.none", model.name)
        }
    }

    /// The same price AS THE WINDOW SHOWS IT: a price without a real source and a date (the
    /// server's fixed table, `priceSource: "table"` with no `priceAsOf`) is unknown here, on the
    /// send button, in the model menu and in the dialog, until the table has a real source
    /// (`CostEstimate.shown`). `costEstimate` above is what the agent API states.
    var shownCostEstimate: CostEstimate {
        switch mode {
        case .image: .shownImage(imageModel, count: numImages, width: dimension?.width, height: dimension?.height, references: references(for: imageModel))
        case .video: .shownVideo(videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height, audio: audioAsked(for: videoModel))
        }
    }

    /// What pressing send asks before anything is sent: the paid dialog with the price the send
    /// button shows (`shownCostEstimate`), how it was worked out, the provider's rule and where
    /// it is from, or that the price is unknown. A price on the button is not a confirmation.
    func paidAction(workspaceId: String) -> PaidAction {
        switch mode {
        case .image:
            .imageGeneration(model: imageModel, count: numImages, width: dimension?.width, height: dimension?.height,
                             references: references(for: imageModel), workspaceId: workspaceId)
        case .video:
            .videoGeneration(model: videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height,
                             audio: audioAsked(for: videoModel), workspaceId: workspaceId)
        }
    }

    /// A line for the price field's help: for a video model whose resolution follows the size
    /// (Wan 2.5), Flimmer's rule, which fal does not state; nil otherwise.
    var priceNote: String? {
        guard mode == .video, let price = videoModel?.price, price.resolutionFromSize == true,
              price.reckon(PriceCall(width: dimension?.width, height: dimension?.height, seconds: askedLength))?.resolutionFromSize == true
        else { return nil }
        return PaidPriceText.resolutionNote
    }

    var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Whether the workspace can generate with the selected model at all (models offered,
    /// API key present). Judged from the catalogue and the workspace's keys.
    var availability: GenerationAvailability {
        guard isLoaded else { return .ready }
        switch mode {
        case .image:
            return .evaluate(modelProvider: imageModel?.provider, hasModels: !catalog.models.isEmpty, apiKeys: knownKeys,
                             catalogInjected: GenerationAvailability.catalogIsInjected)
        case .video:
            return .evaluate(modelProvider: videoModel?.provider, hasModels: !catalog.videoModels.isEmpty, apiKeys: knownKeys,
                             catalogInjected: GenerationAvailability.catalogIsInjected)
        }
    }

    /// The keys the availability is judged from: in local mode the ones in this Mac's Keychain
    /// (`ProviderKeyGate`, which follows the settings), otherwise the workspace's.
    var knownKeys: [String: String?]? { ProviderKeyGate.shared.workspaceShapedKeys ?? apiKeys }

    /// Local mode: the key that is missing for the selected model (or, when no model of the
    /// wanted kind is on offer, for the kind). The app knows its own keys, so this is certain:
    /// sending is blocked, and the notice says which key and opens the settings at its row.
    var localMissingKey: MissingProviderKey? {
        guard isLoaded else { return nil }
        let video = mode == .video
        return GenerationAvailability.localMissingKey(
            video: video, modelId: video ? videoModel?.id : imageModel?.id, modelProvider: video ? videoModel?.provider : imageModel?.provider,
            hasModels: video ? !catalog.videoModels.isEmpty : !catalog.models.isEmpty, gate: .shared)
    }

    /// For the agent API: the key whose absence blocks sending, on this Mac or (as far as the
    /// workspace's settings say) against a server. Nil when something else blocks it.
    var missingKeyForAgent: MissingProviderKey? {
        if let local = localMissingKey { return local }
        guard isBlocked else { return nil }
        switch availability {
        case .missingKey(let provider): return MissingProviderKey([provider])
        case .noKeys:
            let provider = (mode == .video ? videoModel?.provider : imageModel?.provider).flatMap(ProviderName.keyProvider(for:))
            return provider.map { MissingProviderKey([$0]) }
        case .ready, .noModels: return nil
        }
    }

    /// What the notice says when sending is blocked.
    var blockedMessage: String? {
        if let missing = localMissingKey {
            let video = mode == .video
            let offered = video ? !catalog.videoModels.isEmpty : !catalog.models.isEmpty
            let selected = video ? videoModel != nil : imageModel != nil
            return GenerationAvailability.localMessage(missing, video: video, hasModel: offered && selected)
        }
        return availability.message
    }

    /// True when sending is blocked because of missing models or keys.
    var isBlocked: Bool {
        if localMissingKey != nil { return true }
        return switch availability {
        case .ready: false
        case .noModels: true
        case .noKeys, .missingKey: !ignoreMissingKey
        }
    }

    var canSubmit: Bool {
        hasPrompt && !isBlocked
            && (mode == .image ? imageModel != nil : videoModel != nil) && dimension != nil && !needsStartPicture
    }

    /// Why send is disabled, for its tooltip and VoiceOver; nil when it is enabled.
    var disabledReason: String? {
        if canSubmit { return nil }
        if isBlocked { return blockedMessage }
        if (mode == .image ? imageModel == nil : videoModel == nil) { return L("promptBar.chooseModelFirst") }
        if dimension == nil { return L("promptBar.chooseFormatFirst") }
        if needsStartPicture, let model = videoModel { return L("promptBar.startImage.needed", model.name) }
        return L("promptBar.writePromptFirst")
    }

    /// The same for an agent (`generate.queue` of the local agent API): English, and the same
    /// whatever language the app runs in. Never a text from the catalog.
    var agentDisabledReason: String? {
        if canSubmit { return nil }
        if isBlocked { return "The prompt bar cannot send: no model, or no provider key, is available for this kind of generation in the workspace (see status.get)." }
        if (mode == .image ? imageModel == nil : videoModel == nil) { return "No model is chosen in the prompt bar." }
        if dimension == nil { return "No format is chosen in the prompt bar." }
        if needsStartPicture { return "The chosen video model needs a start picture: select an image on the canvas." }
        return "The prompt is empty."
    }

    // MARK: Loading

    func load(api: APIClient, workspaceId: String, projectId: String) async {
        do {
            async let catalog = api.modelCatalog(workspaceId: workspaceId)
            async let settings = try? api.workspaceSettings(workspaceId)
            let (c, s) = try await (catalog, settings)
            self.catalog = c
            apiKeys = s?.apiKeys
            // What the server says this workspace has keys for, and whether this user may add
            // one: the paid actions' check goes by it (`ProviderKeyGate`). A server that does
            // not say leaves nothing recorded.
            // Who may add one is `WorkspaceAccess`'s answer, the one the settings sheet uses:
            // nil (not known) keeps what was known, and never turns an owner into a member.
            let canManage = await api.canManageWorkspace(workspaceId, settings: s, userId: AppSession.current?.user?.id)
            ProviderKeyGate.shared.recordServerReport(workspaceId: workspaceId, providers: c.providersWithKey, canManageKeys: canManage)
            imageModelID = pick(stored: "imageModel", workspaceDefault: s?.defaultModel, from: c.models.map(\.id))
            videoModelID = pick(stored: "videoModel", workspaceDefault: s?.defaultVideoModel, from: c.videoModels.map(\.id))
            isLoaded = true
            loadError = nil
            await refreshStyle(api: api, projectId: projectId)
        } catch {
            loadError = UserFacingError.message(for: error)
        }
    }

    /// Last used → workspace default → first offered. The workspace default may name a
    /// model the server no longer offers (e.g. `fal-ai/flux/schnell` without a Fal key).
    private func pick(stored key: String, workspaceDefault: String?, from ids: [String]) -> String? {
        if let s = UserDefaults.standard.string(forKey: key), ids.contains(s) { return s }
        if let d = workspaceDefault, ids.contains(d) { return d }
        return ids.first
    }

    private func remember(_ id: String?, key: String) {
        if let id { UserDefaults.standard.set(id, forKey: key) }
    }

    func clampDimension() {
        let options = dimensions
        if let d = dimension, options.contains(d) { return }
        dimension = options.first { $0.label == "16:9" } ?? options.first
    }

    // MARK: Filling the bar

    /// The one way into the bar from anything but the keyboard: the Copilot's prompt, the
    /// history, a picture's prompt, the moodboard, a shot, a failed job. An
    /// empty bar is filled; one with text is replaced and the line under it offers Ta tillbaka.
    /// The bar takes focus (`focus: false` for a refill nobody asked for). Nothing is sent: the
    /// bar asks before every paid generation as always.
    func offer(_ text: String, mode: Mode? = nil, from source: PromptSource, focus: Bool = true) {
        let placed = PromptPlacement.offer(text, into: prompt, from: source)
        if let mode { self.mode = mode }
        prompt = placed.text
        takeBack = placed.takeBack
        if focus { requestFocus() }
    }

    /// Ta tillbaka: what was typed before the replacement, and focus.
    func takeBackPrompt() {
        guard let back = takeBack, back.isValid(forCurrent: prompt) else { takeBack = nil; return }
        takeBack = nil
        prompt = back.previous
        requestFocus()
    }

    /// The job card's "Lägg tillbaka prompten": only fills the bar (with the way back when it
    /// has text); sending is the user's, and asks as always.
    func putPromptBack(_ job: GenerationCoordinator.Job) {
        guard let typed = job.typedPrompt else { return }
        offer(typed, mode: job.kind == .video ? .video : .image, from: .failedJob)
    }

    // MARK: Submitting

    /// A choice from the list: the name goes in, and the list stays closed, so the next ⏎ sends.
    /// Typing on opens it again.
    func completeMention(_ candidate: Mentions.Candidate) {
        prompt = Mentions.complete(prompt, with: candidate)
        mentionsDismissedFor = prompt
    }

    /// The library's double click: `@name ` is added at the end (nothing is replaced), the list
    /// stays closed as after a choice, and the bar takes focus.
    func insertMention(_ name: String) {
        let p = prompt
        prompt = p + (p.isEmpty || p.hasSuffix(" ") ? "" : " ") + "@\(name) "
        mentionsDismissedFor = prompt
        requestFocus()
    }

    /// Builds and submits the request. References = selected canvas images + @mentions.
    func refreshStyle(api: APIClient, projectId: String) async {
        guard let list = try? await api.styleReferences(projectId: projectId) else { return }
        activeStyle = list.first(where: \.isActive)
    }

    /// Returns the generation's job id in `coordinator.jobs`, or nil when nothing was submitted.
    @discardableResult
    func submit(api: APIClient, coordinator: GenerationCoordinator, canvas: CanvasModel,
                workspaceId: String, projectId: String) async -> GenerationCoordinator.Job.ID? {
        guard canSubmit, let dimension else { return nil }
        submitError = nil
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        // A selected 3D model is no reference picture for an image or video model.
        let selectedURLs = canvas.selectedImages.compactMap(\.url).filter { !GLTFFile.isModel($0) }
        // action: prompt.placeringVarResultatetLandar
        let anchor = canvas.visibleCenter

        switch mode {
        case .image:
            guard let model = imageModel else { return nil }
            let mentionURLs = await library?.urls(for: Mentions.referencedAssetIds(in: text, candidates: mentionCandidates)) ?? []
            var refs: [String] = []
            for url in selectedURLs + mentionURLs where !refs.contains(url) { refs.append(url) }
            // Only as many as the model takes (none for a text-to-image model): the bar says so.
            if let max = model.referenceImages { refs = Array(refs.prefix(max)) }
            let preset = selectedStyle
            let style = useStyle ? activeStyle : nil
            let negative = PromptComposer.negativePrompt(negativePrompt, model: model)
            let request = ImageGenerationRequest(
                prompt: PromptComposer.imagePrompt(text, styleFragment: style?.promptFragment, preset: preset,
                                                   camera: cameraEnabled ? camera : nil),
                negativePrompt: negative, model: model.id,
                width: dimension.width, height: dimension.height, numImages: numImages,
                stylePreset: preset?.id, referenceImageUrls: refs.isEmpty ? nil : refs,
                workspaceId: workspaceId, projectId: projectId,
                styleReferenceId: style?.id, styleReferenceName: style?.name)
            // Emptied for the next prompt (the queue is there for that): a job that fails gives
            // back what was typed (`PromptPlacement.refill`, the card's Lägg tillbaka prompten).
            prompt = ""
            takeBack = nil
            recordHistory(api: api, text: text, negativePrompt: negative, model: model.id, provider: model.provider,
                          workspaceId: workspaceId, projectId: projectId)
            return await coordinator.generateImage(request, anchor: anchor, typed: text)
        case .video:
            guard let model = videoModel else { return nil }
            // No start picture for a model without a picture input (Wan 2.5): the bar says so.
            let source = model.takesStartPicture ? selectedURLs.first.flatMap { api.resolveMediaURL($0)?.absoluteString } : nil
            let request = VideoGenerationRequest(
                prompt: text, model: model.id, sourceImageUrl: source,
                width: dimension.width, height: dimension.height,
                duration: model.fixedDuration == true ? nil : model.length(for: videoDuration),
                motionAmount: PromptComposer.motionAmount(motionAmount),
                generateAudio: audioAsked(for: model),
                workspaceId: workspaceId, projectId: projectId)
            prompt = ""
            takeBack = nil
            recordHistory(api: api, text: text, model: model.id, provider: model.provider,
                          workspaceId: workspaceId, projectId: projectId)
            return await coordinator.generateVideo(request, anchor: anchor, typed: text)
        }
    }

    /// Saves the prompt to the workspace prompt history, like the web prompt bar (best effort).
    private func recordHistory(api: APIClient, text: String, negativePrompt: String? = nil, model: String, provider: String,
                               workspaceId: String, projectId: String) {
        guard let dimension else { return }
        let entry = PromptEntryInput(workspaceId: workspaceId, projectId: projectId, prompt: text,
                                     negativePrompt: negativePrompt, model: model,
                                     provider: provider, width: Double(dimension.width), height: Double(dimension.height))
        Task { _ = try? await api.savePrompt(entry) }
    }

}
