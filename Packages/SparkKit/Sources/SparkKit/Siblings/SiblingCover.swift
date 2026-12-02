import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// "Det här avsnittet": the story selected in the timeline or the storyboard (the story of the
/// selected scene), or the project when there is none. Its title goes on the cover.
public struct CoverEpisode: Sendable, Hashable {
    /// The story's name, or the project's.
    public var title: String
    public var storyId: String?
    /// The story's scenes (empty for the project).
    public var sceneIds: [String]

    public init(title: String, storyId: String? = nil, sceneIds: [String] = []) {
        self.title = title
        self.storyId = storyId
        self.sceneIds = sceneIds
    }

    public static func resolve(projectName: String, scenes: [ProjectStore.SceneRef], selectedSceneId: String?) -> CoverEpisode {
        let project = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = selectedSceneId, let story = scenes.first(where: { $0.id == id })?.story else {
            return CoverEpisode(title: project.isEmpty ? L("siblingCover.defaultTitle") : project)
        }
        let name = story.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return CoverEpisode(title: name.isEmpty ? (project.isEmpty ? L("siblingCover.defaultTitle") : project) : name, storyId: story.id,
                            sceneIds: scenes.filter { $0.story.id == story.id }.map(\.id))
    }

    /// "Flimmer – Avsnitt 3": the name of the sibling documents (Jämmer's audio, Glimmer's cover).
    public var documentName: String { "\(Sibling.me.displayName) – \(title)" }

    /// "Avsnitt 3 (Glimmer).jpg": the cover's file name in Flimmer.
    public func fileName(_ image: CoverImage) -> String {
        APIClient.safeFileName(SiblingRoundTrip.marked(title, from: .glimmer)) + "." + image.fileExtension
    }
}

/// The cover as it came back from Glimmer.
public struct CoverImage: Sendable, Equatable {
    public var data: Data
    /// `jpeg` or `png`.
    public var format: String
    public var width: Int
    public var height: Int
    /// Glimmer answered `over_byte_limit` and the cover was exported again at 1400 px.
    public var retried: Bool

    public init(data: Data, format: String, width: Int, height: Int, retried: Bool = false) {
        self.data = data
        self.format = format
        self.width = width
        self.height = height
        self.retried = retried
    }

    public var fileExtension: String { format == "png" ? "png" : "jpg" }

    /// The format and pixel size of image bytes; nil when they are not a JPEG or PNG.
    public static func inspect(_ data: Data) -> (format: String, width: Int, height: Int)? {
        let head = [UInt8](data.prefix(8))
        let format: String
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { format = "jpeg" }
        else if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { format = "png" }
        else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (format, w, h)
    }

    /// The JSON the Copilot and the agent API get about it.
    public var json: JSONValue {
        .object(["format": .string(format), "width": .number(Double(width)), "height": .number(Double(height)),
                 "bytes": .number(Double(data.count)), "retriedAt1400": .bool(retried)])
    }
}

/// The cover in Flimmer: a project asset, placed on the canvas.
public struct SiblingCover: Sendable {
    public var image: CoverImage
    public var episode: CoverEpisode
    public var fileName: String
    /// The asset's URL on the server (`/uploads/user/…`).
    public var url: String
    public var assetId: String?
    /// The canvas node that shows it.
    public var nodeId: String
    /// Glimmer's document, left open.
    public var glimmerDocument: SiblingDocument
    /// Jämmer's document with the episode's audio, when the cover has its waveform.
    public var jammerDocument: SiblingDocument?

    public init(image: CoverImage, episode: CoverEpisode, fileName: String, url: String, assetId: String?, nodeId: String,
                glimmerDocument: SiblingDocument, jammerDocument: SiblingDocument?) {
        self.image = image
        self.episode = episode
        self.fileName = fileName
        self.url = url
        self.assetId = assetId
        self.nodeId = nodeId
        self.glimmerDocument = glimmerDocument
        self.jammerDocument = jammerDocument
    }
}

/// "Flimmer, gör ett omslag till det här avsnittet": a turn's Glimmer calls run on a new cover
/// document, and the cover comes back to the canvas (the series' shared rules–4).
///
/// 1. **The waveform (optional).** For an `add_waveform` call without a document of its own,
///    Flimmer sends the episode's audio to Jämmer, if Jämmer runs, as a new document
///    "Flimmer – <title>" (the timeline's mix, `episodeAudio`), and fills in its id. Without
///    Jämmer or without audio the call is skipped, and the cover gets its title only.
///    Before Glimmer's waveform step, Jämmer's waveform is asked until it has sound
///    (`WaveformWait`, at most 10 s): still silent, the step is skipped and no flat line is drawn.
/// 2. **At Glimmer.** A new blank 3000 × 3000 black document "Flimmer – <title>"; the still
///    (`still`, `CoverStillChoice`) as a layer of its own on it (`add_image`, `fit=cover`), at
///    `stillOpacity` so the black darkens it (`set_layer`), or nothing when there is none; the
///    project's title graphic (`title`, `CoverTitleChoice`) in the lower third, 75 % of the
///    width (`add_image` at its own size, then `transform_layer`'s scale: `CoverLayout`), which
///    then replaces any `add_text` of the episode's title; then the turn's calls in the model's
///    order (consecutive steps as one `/steps` request: one undo step in Glimmer; a paid step
///    makes it a job, which is followed to the end). Flimmer's own calls (`defaultCalls`) get
///    the cover's colours (`CoverPalette`): the waveform the title graphic's colour, at
///    `CoverLayout.waveformOpacity` (a `set_layer` right after it), and a title written as text
///    a contrast taken from the still, right above the waveform.
/// 3. **The export.** `{"preset": "podcast-cover", "maxBytes": 512000}`; when Glimmer answers
///    422 `over_byte_limit`, once more with `"size": 1400`.
/// 4. **Back in Flimmer.** `importCover` uploads it as a project asset and puts it on the canvas
///    next to the story's scenes: one undo step in Flimmer (`CoverHistory`).
/// 5. Glimmer's and Jämmer's documents stay open.
///
/// Paid steps (`generate_layer`) only run with `allowPaid`, which the caller sends after the
/// user confirmed the cost in Flimmer; `SiblingRoundTrip` stops them before any request otherwise.
public struct SiblingCoverFlow: Sendable {
    /// Uploads the cover and places it; returns the asset's URL and id and the node's id.
    public typealias Import = @Sendable (CoverImage, _ fileName: String, CoverEpisode) async throws -> (url: String, assetId: String?, nodeId: String)

    public let directory: SiblingDirectory
    public var episode: CoverEpisode
    /// Where Jämmer is looked for (tests use a fake).
    public var jammer: Sibling = .jammer
    /// The episode's audio as a WAV for Jämmer; nil when it has none.
    public var episodeAudio: @Sendable () async throws -> Data?
    public var importCover: Import
    public var side = 3000
    public var background = "black"
    public var maxBytes = 512_000
    /// The size tried when Glimmer can't get the cover under `maxBytes`.
    public var smallSide = 1400
    public var uploadPolicy = SiblingUploadPolicy()
    /// The picture behind the cover, from the project's own server; nil: black.
    public var still: CoverStillSource?
    /// The project's title graphic, from the project's own server; nil: the title is text.
    public var title: CoverStillSource?
    /// How much of the still shows over the black: the rest darkens it, so the white waveform
    /// and title stand out.
    public static let stillOpacity = 0.55
    /// How long Jämmer's waveform may stay silent before the waveform step is skipped.
    public var waveformWait = WaveformWait()

    public init(directory: SiblingDirectory, episode: CoverEpisode, episodeAudio: @escaping @Sendable () async throws -> Data?,
                importCover: @escaping Import) {
        self.directory = directory
        self.episode = episode
        self.episodeAudio = episodeAudio
        self.importCover = importCover
    }

    public static let waveformOperation = "add_waveform"
    /// Flimmer's own calls (`defaultCalls`): these, and only these, are dressed in the cover's
    /// colours and places; a model's calls go as it wrote them.
    public static let waveformCallId = "cover-waveform"
    public static let titleCallId = "cover-title"

    /// Values of `document` that mean "the episode": Flimmer fills in its Jämmer document.
    public static func meansEpisode(_ value: JSONValue?) -> Bool {
        guard let value else { return true }
        guard let s = value.stringValue?.trimmingCharacters(in: .whitespaces).lowercased() else { return value == .null }
        return ["", "episode", "selected-clip", "this-episode", "avsnittet"].contains(s)
    }

    /// The cover without a model: the episode's waveform (from Jämmer) as a narrow band at the
    /// bottom, and its title, bold and as large as fits (`titleSize`), above it. Their colours
    /// (and the title's place above the waveform) are given in `run`, from the pictures; the
    /// project's title graphic, when there is one, takes the text's place. Nothing in them is
    /// paid. A generated background goes first, under them, and only when asked for (it is
    /// paid, and needs the user's confirmation).
    public static func defaultCalls(episode: CoverEpisode, background prompt: String? = nil) -> [SiblingCall] {
        let glimmer = Sibling.glimmer.slug
        var calls: [SiblingCall] = []
        if let prompt, !prompt.trimmingCharacters(in: .whitespaces).isEmpty {
            calls.append(SiblingCall(id: "cover-background", tool: "\(glimmer)_generate_layer", args: ["prompt": .string(prompt)]))
        }
        calls.append(SiblingCall(id: waveformCallId, tool: "\(glimmer)_add_waveform",
                                 args: ["height": .number(CoverLayout.waveformHeight), "width": .number(CoverLayout.waveformWidth),
                                        "position": "bottom", "style": "bars"]))
        calls.append(SiblingCall(id: titleCallId, tool: "\(glimmer)_add_text",
                                 args: ["text": .string(episode.title), "position": "bottom", "bold": true,
                                        "size": .number(Double(titleSize(episode.title)))]))
        return calls
    }

    /// The title's size in pixels on a `side` cover: 11 % of the side (330 px on 3000, where
    /// Glimmer's default of about 8 % read small), smaller for a long title so that it stays
    /// within 84 % of the width in bold Helvetica Neue (Glimmer's text does not wrap), and never
    /// under 4 %.
    public static func titleSize(_ title: String, side: Int = 3000) -> Int {
        let largest = Double(side) * 0.11, smallest = Double(side) * 0.04, room = Double(side) * 0.84
        let width = textWidth(title, size: 100)
        guard width > 0 else { return Int(largest) }
        return Int(min(largest, max(smallest, (room * 100 / width).rounded(.down))))
    }

    /// A one-line title's width in bold Helvetica Neue, Glimmer's typeface for `add_text` (Flimmer
    /// knows no typeface of the project's own, and invents none).
    public static func textWidth(_ title: String, size: Double) -> Double {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
        let attributed = CFAttributedStringCreate(nil, title as CFString, [kCTFontAttributeName: font] as CFDictionary)
        return attributed.map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString($0), nil, nil, nil) } ?? 0
    }

    /// The two stages after the calls: the cover out of Glimmer, and into Flimmer.
    enum CoverStage: String {
        case export, importing = "import"

        /// The line in the card: which stage fell. (What is left in Glimmer follows it: the
        /// run's last line names the document that is still open there.)
        func userText(name: String, error: Error) -> String {
            switch self {
            case .export: L("siblingCover.exportFailed", name, error.localizedDescription)
            case .importing: L("siblingCover.importFailed", name, error.localizedDescription)
            }
        }

        /// For the model.
        func english(name: String, document: SiblingDocument, error: Error) -> String {
            let what = switch self {
            case .export: "the step ran in \(name), but exporting the cover from \(name) failed"
            case .importing: "the step ran in \(name) and the cover was exported, but importing it into Flimmer failed"
            }
            return "\(what): \(error.localizedDescription). The document \"\(document.name)\" is still open in \(name) with the result; nothing was placed on the canvas."
        }
    }

    /// What one Glimmer plan did.
    public struct Run: Sendable {
        public var results: [String: SiblingToolResult] = [:]
        public var cover: SiblingCover?
        public var glimmerDocument: SiblingDocument?
        public var jammerDocument: SiblingDocument?
        /// What became of the still behind the cover; nil when there was none.
        public var background: CoverBackgroundReport?
        /// What became of the title: the title graphic, or the text of Flimmer's own call.
        public var title: CoverTitleReport?
        /// The run's lines, each in the app's language and in English (`SaidText`).
        public var lines: [SaidText] = []
        public var summary: [String] { lines.map(\.shown) }
        /// Why a step was skipped, in the app's language, by call id: what the card says on that step's row
        /// (the result's own `reason` is English, for the model).
        public var skipReasons: [String: String] = [:]
        public var stopped = false
        public var cancelled = false
    }

    static func skipped(_ call: SiblingCall, reason: String) -> SiblingToolResult {
        SiblingToolResult(id: call.id, tool: call.tool, args: call.args, result: .object(["status": "skipped", "reason": .string(reason)]))
    }

    /// `allowUnknownPrice`: the user has said yes to an unknown price for Glimmer (decided by the
    /// caller, `UnknownPriceRule.sibling`); it goes only with a request that has a paid step
    /// without a known price (`generate_layer`), never otherwise.
    public func run(_ plan: SiblingCallPlan, allowPaid: Bool, allowUnknownPrice: Bool = false, progress: SiblingRoundTrip.Progress = { _ in }) async -> Run {
        var run = Run()
        let name = plan.sibling.displayName
        func finish(_ error: Error?) -> Run {
            var r = run
            if let error {
                if SiblingRoundTrip.isCancellation(error) { r.cancelled = true }
                else { r.stopped = true; r.lines.append(SaidText { "\(name): \(error.localizedDescription)" }) }
            }
            for p in plan.planned where r.results[p.call.id] == nil {
                r.results[p.call.id] = r.cancelled ? SiblingRoundTrip.cancelled(p.call)
                    : error.map { .failure(p.call, $0) } ?? SiblingRoundTrip.skipped(p.call)
            }
            if let doc = r.glimmerDocument { r.lines.append(SaidText { L("siblingCover.documentOpen", name, doc.name) }) }
            return r
        }

        let client: SiblingClient
        do { client = try await directory.client(for: plan.sibling) } catch { return finish(error) }

        // 1. The waveform: the episode's audio as a document in Jämmer.
        let waveCalls = plan.planned.filter { $0.operation.name == Self.waveformOperation && Self.meansEpisode($0.call.args["document"]) }
        var skip: Set<String> = []
        if !waveCalls.isEmpty {
            var reason: (english: String, shown: String)?
            do {
                try Task.checkCancellation()
                if let jammerClient = try? await directory.client(for: jammer) {
                    await progress(L("siblingCover.mixing"))
                    if let wav = try await episodeAudio() {
                        try Task.checkCancellation()
                        await progress(L("siblingCover.sendingAudio", jammer.displayName))
                        let id = try await jammerClient.openDocument(wav: wav, name: episode.documentName, policy: uploadPolicy) { sent, total in
                            await progress(L("siblingCover.sendingAudio.progress", jammer.displayName, PackageExport.percent(total > 0 ? Double(sent) / Double(total) : 0)))
                        }
                        run.jammerDocument = SiblingDocument(id: id, name: episode.documentName, frontmost: true)
                        // Jämmer may answer zeros until its overview of the new sound is built:
                        // Glimmer would draw them as a flat line.
                        await progress(L("siblingCover.waitingForWaveform", jammer.displayName))
                        let columns = waveCalls.compactMap { $0.call.args["bars"]?.doubleValue }.first.map { Int($0) } ?? 64
                        let outcome = await waveformWait.run { try await jammerClient.waveformHasSound(documentId: id, columns: columns) }
                        try Task.checkCancellation()
                        if case .silent(let lastError) = outcome {
                            let seconds = Localization.number(Double(waveformWait.limit.components.seconds))
                            let why = lastError.map { " (\($0))" } ?? ""
                            reason = ("\(jammer.displayName)'s waveform of the episode was still silent after \(waveformWait.limit.components.seconds) s\(why) (its overview may still be building), so the cover has no waveform rather than a flat line",
                                      L("siblingCover.waveformSilent", jammer.displayName, seconds))
                        }
                    } else {
                        reason = ("the episode has no audio on its timeline, so the cover has its title only",
                                  L("siblingCover.noAudio"))
                    }
                } else {
                    reason = ("\(jammer.displayName) is not running, so the cover has its title only",
                              L("siblingCover.titleOnly", jammer.notRunningMessage))
                }
            } catch {
                if SiblingRoundTrip.isCancellation(error) { return finish(error) }
                reason = ("the episode's audio could not be opened in \(jammer.displayName) (\(error.localizedDescription)), so the cover has its title only",
                          L("siblingCover.audioFailed", jammer.displayName, error.localizedDescription))
            }
            if let reason {
                for p in waveCalls {
                    skip.insert(p.call.id)
                    run.results[p.call.id] = Self.skipped(p.call, reason: reason.english)
                    run.skipReasons[p.call.id] = reason.shown
                }
                run.lines.append(SaidText(shown: reason.shown, english: reason.english))
            }
        }

        // 2. The cover document in Glimmer.
        let document: SiblingDocument
        do {
            try Task.checkCancellation()
            await progress(L("siblingCover.creating", name))
            let id = try await client.createBlankDocument(width: side, height: side, background: background, name: episode.documentName)
            document = SiblingDocument(id: id, name: episode.documentName, frontmost: true)
            run.glimmerDocument = document
        } catch { return finish(error) }
        var changed = false
        var stillData: Data?
        // Flimmer's own waveform will be drawn: the title goes above it.
        let ownWaveform = plan.planned.contains {
            $0.call.id == Self.waveformCallId && $0.operation.name == Self.waveformOperation && !skip.contains($0.call.id)
        }

        // 2b. The still behind the waveform and the title: a layer of its own, darkened by the
        // black under it. Without one the cover stays black; a still that fails is said, and the
        // cover is made without it.
        if let still {
            run.background = CoverBackgroundReport(ref: still.ref, layerId: nil, opacity: Self.stillOpacity)
            do {
                try Task.checkCancellation()
                await progress(L("siblingCover.addingStill", name))
                let data = try await still.fetch()
                try Task.checkCancellation()
                let layer = try await client.addImageLayer(documentId: document.id, data: data, fit: "cover", name: L("siblingCover.stillLayer"))
                run.background?.layerId = layer
                stillData = data
                changed = true
                try Task.checkCancellation()
                _ = try await client.runSteps(documentId: document.id,
                                              [SiblingStep(op: "set_layer", params: ["target": .string(layer), "opacity": .number(Self.stillOpacity)])],
                                              allowPaid: false)
            } catch {
                if SiblingRoundTrip.isCancellation(error) { return finish(error) }
                let words = error.localizedDescription
                run.background?.error = words
                let inGlimmer = run.background?.layerId != nil
                run.lines.append(SaidText(
                    shown: inGlimmer ? L("siblingCover.stillNotDarkened", words) : L("siblingCover.stillFailed", words),
                    english: inGlimmer ? "The still is behind the cover, but it could not be darkened (\(words))."
                        : "The still could not be put behind the cover (\(words)), so the cover is black behind the waveform and the title."))
            }
        }

        // 2c. The project's title graphic in the lower third, above the waveform: at its own
        // size first (`fit=none`, placed so that its centre is the frame's), then scaled to the
        // frame about that centre. It replaces any text of the episode's title.
        var titleData: Data?
        if let title {
            run.title = CoverTitleReport(kind: .graphic, ref: title.ref)
            do {
                try Task.checkCancellation()
                await progress(L("siblingCover.addingTitle", name))
                let data = try await title.fetch()
                guard let size = CoverPalette.pixelSize(data) else { throw SiblingError.badResponse(L("siblingCover.title.notImage")) }
                try Task.checkCancellation()
                let frame = CoverLayout.titleFrame(image: size, side: side, aboveWaveform: ownWaveform)
                let origin = CoverLayout.naturalOrigin(image: size, frame: frame)
                let layer = try await client.addImageLayer(documentId: document.id, data: data, fit: "none", name: L("siblingCover.titleLayer"),
                                                           x: Int(origin.x), y: Int(origin.y))
                run.title?.layerId = layer
                run.title?.frame = CGRect(origin: origin, size: size)
                titleData = data
                changed = true
                let scale = (frame.width / size.width * 100_000).rounded() / 1000
                if scale != 100 {
                    try Task.checkCancellation()
                    _ = try await client.runSteps(documentId: document.id,
                                                  [SiblingStep(op: "transform_layer", params: ["target": .string(layer), "scaleX": .number(scale), "scaleY": .number(scale)])],
                                                  allowPaid: false)
                }
                run.title?.frame = frame
            } catch {
                if SiblingRoundTrip.isCancellation(error) { return finish(error) }
                let words = error.localizedDescription
                run.title?.error = words
                let inGlimmer = run.title?.layerId != nil
                run.lines.append(SaidText(
                    shown: inGlimmer ? L("siblingCover.titleNotScaled", words) : L("siblingCover.titleFailed", words),
                    english: inGlimmer ? "The title graphic is on the cover, but it could not be scaled (\(words))."
                        : "The title graphic could not be put on the cover (\(words))."))
            }
        }
        if run.title?.layerId != nil {
            let words = episode.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            for p in plan.planned where p.operation.name == "add_text" && !skip.contains(p.call.id)
                && p.call.args["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == words {
                skip.insert(p.call.id)
                run.results[p.call.id] = Self.skipped(p.call, reason: "the project's title graphic is the cover's title, so it is not written as text as well")
                run.skipReasons[p.call.id] = L("siblingCover.titleGraphicInstead")
            }
        }
        // The cover's colours, from the pictures that went in (Flimmer's own calls only).
        let waveformColor = CoverPalette.waveformColor(title: titleData, still: stillData).hex
        let textColor = CoverPalette.textColor(still: stillData, opacity: Self.stillOpacity).hex

        // 3. The calls, in the model's order.
        for segment in plan.segments {
            do {
                try Task.checkCancellation()
                switch segment {
                case .steps(let all):
                    let group = all.filter { !skip.contains($0.call.id) }
                    guard !group.isEmpty else { continue }
                    await progress("\(name): \(group.map(\.operation.name).joined(separator: ", "))…")
                    // A call may be more than one step (Flimmer's waveform and its opacity):
                    // `spans` says which steps are whose.
                    var steps: [SiblingStep] = []
                    var spans: [Range<Int>] = []
                    for p in group {
                        var params = p.call.args
                        if p.operation.name == Self.waveformOperation, Self.meansEpisode(params["document"]), let jammerDoc = run.jammerDocument {
                            params["document"] = .string(jammerDoc.id)
                        }
                        let start = steps.count
                        if p.call.id == Self.waveformCallId, p.operation.name == Self.waveformOperation {
                            params["color"] = .string(waveformColor)
                            steps.append(SiblingStep(op: p.operation.name, params: params))
                            // The waveform just added is the active layer: half transparent.
                            steps.append(SiblingStep(op: "set_layer", params: ["opacity": .number(CoverLayout.waveformOpacity)]))
                        } else if p.call.id == Self.titleCallId, p.operation.name == "add_text" {
                            params["color"] = .string(textColor)
                            if ownWaveform, let text = params["text"]?.stringValue {
                                let size = params["size"]?.doubleValue ?? Double(Self.titleSize(text, side: side))
                                let origin = CoverLayout.textOrigin(text, size: size, side: side)
                                params["position"] = nil
                                params["x"] = .number(origin.x)
                                params["y"] = .number(origin.y)
                            }
                            if run.title == nil { run.title = CoverTitleReport(kind: .text) }
                            run.title?.kind = .text
                            run.title?.color = textColor
                            steps.append(SiblingStep(op: p.operation.name, params: params))
                        } else {
                            steps.append(SiblingStep(op: p.operation.name, params: params))
                        }
                        spans.append(start..<steps.count)
                    }
                    // A call's result: the first of its steps that did not go well, else its first.
                    func stepResult(_ i: Int, in list: [JSONValue]) -> [String: JSONValue]? {
                        let mine: [[String: JSONValue]] = spans[i].compactMap { j in
                            guard j < list.count, case .object(let o) = list[j] else { return nil }
                            return o
                        }
                        return mine.first { $0["status"] != nil && $0["status"] != "done" } ?? mine.first
                    }
                    var response: JSONValue
                    do {
                        response = try await client.runSteps(
                            documentId: document.id, steps, allowPaid: allowPaid,
                            allowUnknownPrice: allowUnknownPrice && group.contains { $0.operation.hasUnknownPrice })
                    } catch let failure as SiblingStepsFailure {
                        for (i, p) in group.enumerated() {
                            var r: [String: JSONValue] = ["status": "failed"]
                            if let o = stepResult(i, in: failure.results) { r.merge(o.filter { $0.key != "index" && $0.key != "op" }) { $1 } }
                            if r["status"] == "failed", r["error"] == nil { r["error"] = .string(failure.localizedDescription) }
                            run.results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: .object(r))
                        }
                        throw failure
                    }
                    // A paid step (or `async`) makes the request a job: followed to its end.
                    if response["job"] != nil {
                        let job = try SiblingJob(response)
                        let done = try await client.followJob(job.id) { job in
                            await progress("\(name): \(Int((job.progress * 100).rounded())) %")
                        }
                        response = done.json["result"] ?? .object([:])
                    }
                    let list: [JSONValue] = if case .array(let a)? = response["results"] { a } else { [] }
                    for (i, p) in group.enumerated() {
                        var r: [String: JSONValue] = ["status": "done"]
                        if let o = stepResult(i, in: list) { r.merge(o.filter { $0.key != "index" && $0.key != "op" }) { $1 } }
                        run.results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: .object(r))
                    }
                    changed = true
                case .call(let p):
                    var args = p.call.args
                    if p.operation.call?.path.contains("{id}") == true { args["id"] = .string(document.id) }
                    await progress("\(name): \(p.operation.name)…")
                    var result = try await client.call(p.operation, args: args, allowPaid: allowPaid, allowUnknownPrice: allowUnknownPrice)
                    if p.operation.startsJob, result["job"] != nil {
                        let done = try await client.followJob(try SiblingJob(result).id)
                        result = .object(["job": done.json])
                    }
                    run.results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: result)
                    if p.operation.undoable { changed = true }
                }
            } catch {
                // The first failure stops the turn: this request failed, the ones after it are skipped.
                if !SiblingRoundTrip.isCancellation(error) {
                    for p in segment.planned where run.results[p.call.id] == nil { run.results[p.call.id] = .failure(p.call, error) }
                    for p in plan.planned where run.results[p.call.id] == nil { run.results[p.call.id] = SiblingRoundTrip.skipped(p.call) }
                }
                return finish(error)
            }
        }
        guard changed else { return finish(nil) }

        // 4. The export, and the cover back in Flimmer.
        var stage = CoverStage.export
        do {
            await progress(L("siblingCover.fetching", name))
            let image = try await exportCover(client, documentId: document.id)
            try Task.checkCancellation()
            stage = .importing
            await progress(L("siblingCover.placing"))
            let fileName = episode.fileName(image)
            // Once begun, the import runs to its end (or rolls itself back).
            let importCover = importCover, episode = episode
            let placed = try await Task { try await importCover(image, fileName, episode) }.value
            let cover = SiblingCover(image: image, episode: episode, fileName: fileName, url: placed.url, assetId: placed.assetId,
                                     nodeId: placed.nodeId, glimmerDocument: document, jammerDocument: run.jammerDocument)
            run.cover = cover
            var info = image.json
            if case .object(var o) = info {
                o["nodeId"] = .string(placed.nodeId)
                o["url"] = .string(placed.url)
                if let id = placed.assetId { o["assetId"] = .string(id) }
                o["onCanvas"] = true
                info = .object(o)
            }
            for p in plan.planned where p.operation.undoable {
                guard case .object(var r)? = run.results[p.call.id]?.result, r["status"] == "done" else { continue }
                r["cover"] = info
                run.results[p.call.id]?.result = .object(r)
            }
            run.lines.insert(SaidText {
                L("siblingCover.placed", fileName, Localization.number(Double(image.width)), Localization.number(Double(image.height)),
                  Localization.number(Double(image.data.count) / 1000, fractionDigits: 0...0))
            }, at: 0)
        } catch {
            let cancelled = SiblingRoundTrip.isCancellation(error)
            if cancelled { run.cancelled = true } else { run.stopped = true }
            // A failed export or import is a failure like any other: the steps that made the
            // cover did run in Glimmer, but there is no cover in Flimmer, so they are `failed`
            // (the card's error line comes from that), and the result says which stage fell and
            // what is left in Glimmer: the document, still open there, by its name.
            run.lines.append(SaidText { cancelled ? L("siblingCover.canceled") : stage.userText(name: name, error: error) })
            for p in plan.planned where p.operation.undoable {
                guard case .object(var r)? = run.results[p.call.id]?.result else { continue }
                r["import"] = .string(cancelled ? SiblingCallStatus.canceledWord : "failed: \(error.localizedDescription)")
                if !cancelled, r["status"] == "done" {
                    r["status"] = "failed"
                    r["failedStage"] = .string(stage.rawValue)
                    r["error"] = .string(stage.english(name: name, document: document, error: error))
                    r["remains"] = .object(["glimmerDocument": .object(["id": .string(document.id), "name": .string(document.name), "open": true])])
                }
                run.results[p.call.id]?.result = .object(r)
            }
        }
        return finish(nil)
    }

    /// `{"preset": "podcast-cover", "maxBytes": …}`, and once more at 1400 px when Glimmer
    /// answers `over_byte_limit`. The answer must be a JPEG or PNG under the limit.
    public func exportCover(_ client: SiblingClient, documentId: String) async throws -> CoverImage {
        let body: [String: JSONValue] = ["preset": "podcast-cover", "maxBytes": .number(Double(maxBytes))]
        var retried = false
        var data: Data
        do {
            data = try await client.exportImage(documentId: documentId, body)
        } catch SiblingError.overByteLimit {
            retried = true
            data = try await client.exportImage(documentId: documentId, body.merging(["size": .number(Double(smallSide))]) { $1 })
        }
        guard let info = CoverImage.inspect(data) else { throw SiblingError.badResponse(L("siblingCover.notImage")) }
        guard data.count <= maxBytes else { throw SiblingError.badResponse(L("siblingCover.tooLarge", count: data.count, Localization.number(Double(maxBytes)))) }
        return CoverImage(data: data, format: info.format, width: info.width, height: info.height, retried: retried)
    }
}
