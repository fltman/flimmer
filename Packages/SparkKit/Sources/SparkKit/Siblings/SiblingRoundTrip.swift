import Foundation

/// What the round trip needs from Flimmer's server: the free audio upload, placing a track,
/// its volume and removing it. `APIClient` does it; tests use a fake.
public protocol AudioTakeEditing: Sendable {
    func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String?) async throws -> AudioTrack
    func placeTake(_ id: String, projectId: String, _ placement: TakePlacement) async throws
    func updateAudio(_ id: String, projectId: String, _ patch: AudioPatch) async throws
    func deleteAudio(_ id: String, projectId: String) async throws
    /// Whether a clip is muted with its own shared flag (`muted`), keeping its volume, rather
    /// than with volume 0 (a server from before the flag). Default: volume 0.
    func supportsClipMute() async -> Bool
    /// Whether the server has take groups (`ServerInfo.takeGroups`): a new take then joins its
    /// line's group as the active take, instead of muting its original alone. Default: no.
    func supportsTakeGroups() async -> Bool
    /// The project's clips as the server has them now (for the take group a new take joins).
    func audioClips(projectId: String) async throws -> [AudioTrack]
    /// Writes a whole take group (`PUT …/take-groups/:groupId`).
    func putTakeGroup(_ groupId: String, projectId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer
}

public extension AudioTakeEditing {
    func supportsClipMute() async -> Bool { false }
    func supportsTakeGroups() async -> Bool { false }
    func audioClips(projectId: String) async throws -> [AudioTrack] { [] }
    func putTakeGroup(_ groupId: String, projectId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
        throw TakeGroupError.unsupported
    }

    /// Mutes (or unmutes) a clip the way this server can: with the flag, or with volume 0
    /// (and `volume` back).
    func setMuted(_ id: String, projectId: String, _ muted: Bool, flag: Bool, volume: Double) async throws {
        try await updateAudio(id, projectId: projectId, flag ? AudioPatch(muted: muted) : AudioPatch(volume: muted ? 0 : volume))
    }
}

extension APIClient: AudioTakeEditing {
    /// The server has the clip's own mute (`ServerInfo.audioClipMute`), asked once per client.
    public func supportsClipMute() async -> Bool {
        if let known = clipMuteKnown { return known }
        let known = (try? await account())?.server?.audioClipMute == true
        clipMuteKnown = known
        return known
    }

    /// The server writes several take groups in one transaction (`ServerInfo.takeGroupBatch`), asked once per client.
    public func supportsTakeGroupBatch() async -> Bool {
        if let known = takeGroupBatchKnown { return known }
        let known = (try? await account())?.server?.takeGroupBatch == true
        takeGroupBatchKnown = known
        return known
    }

    /// The server has take groups (`ServerInfo.takeGroups`), asked once per client.
    public func supportsTakeGroups() async -> Bool {
        if let known = takeGroupsKnown { return known }
        let known = (try? await account())?.server?.takeGroups == true
        takeGroupsKnown = known
        return known
    }

    /// The server marks clips made with a cloned voice (`ServerInfo.clonedVoice`), asked once per client.
    public func supportsClonedVoice() async -> Bool {
        if let known = clonedVoiceKnown { return known }
        let known = (try? await account())?.server?.clonedVoice == true
        clonedVoiceKnown = known
        return known
    }

    public func audioClips(projectId: String) async throws -> [AudioTrack] { try await audioTracks(projectId: projectId) }

    /// Puts a new take where the original is: the same offset, shot link and mix.
    public func placeTake(_ id: String, projectId: String, _ placement: TakePlacement) async throws {
        let _: JSONValue = try await patch("/api/projects/\(projectId)/audio/\(id)", placement)
    }

    /// The audio of a timeline clip as a local file. Flimmer downloads it itself (from a server
    /// it is public under `/uploads`; from the local helper the request carries the secret) and
    /// hands a sibling the bytes, never the address. The caller removes the file.
    public func downloadAudio(_ track: AudioTrack, session: URLSession = SecretSession.media) async throws -> URL {
        guard let remote = resolveMediaURL(track.url) else { throw AudioPlacementError.badURL(track.url) }
        let (data, response) = try await session.data(for: mediaRequest(for: remote))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else { throw AudioPlacementError.download("HTTP \(status)") }
        let ext = remote.pathExtension.isEmpty ? "wav" : remote.pathExtension
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-source-\(UUID().uuidString).\(ext)")
        try data.write(to: local)
        return local
    }
}

/// The PATCH that places a take like its original.
public struct TakePlacement: Encodable, Sendable, Equatable {
    public var timelineOffset: Double
    public var linkedShotId: String?
    public var clipRelativeOffset: Double
    public var volume: Double
    public var fadeIn: Double
    public var fadeOut: Double
    /// The original's trim, for a take of the whole file (a linked edit in Jämmer); nil for a
    /// take of the audible part only (the round trip), which plays from start to end.
    public var startTime: Double?
    public var endTime: Double?

    /// `trimWithin`: the take's length when it is the whole file edited (a linked edit): an
    /// original trimmed to a part keeps that part, kept inside the take; an untrimmed one
    /// plays the whole take, also when the edit made it longer or shorter.
    public init(_ original: AudioTrack, trimWithin duration: Double? = nil) {
        timelineOffset = max(0, original.timelineOffset)
        linkedShotId = original.linkedShotId
        clipRelativeOffset = max(0, original.clipRelativeOffset ?? 0)
        volume = min(max(original.volume ?? 1, 0), 1)
        fadeIn = max(0, original.fadeIn ?? 0)
        fadeOut = max(0, original.fadeOut ?? 0)
        if let duration, Self.isTrimmed(original) {
            let start = min(max(0, original.startTime), duration)
            let end = min(original.trimEnd, duration)
            if end - start >= 0.1 { startTime = start; endTime = end }
        }
    }

    /// Whether only part of the file plays.
    static func isTrimmed(_ clip: AudioTrack) -> Bool {
        clip.startTime > 0.0005 || (clip.endTime > clip.startTime && clip.endTime < clip.duration - 0.0005)
    }

    enum CodingKeys: String, CodingKey { case timelineOffset, linkedShotId, clipRelativeOffset, volume, fadeIn, fadeOut, startTime, endTime }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(timelineOffset, forKey: .timelineOffset)
        // Only when linked: a new upload is unlinked already.
        if let linkedShotId { try c.encode(linkedShotId, forKey: .linkedShotId) }
        try c.encode(clipRelativeOffset, forKey: .clipRelativeOffset)
        try c.encode(volume, forKey: .volume)
        try c.encode(fadeIn, forKey: .fadeIn)
        try c.encode(fadeOut, forKey: .fadeOut)
        try c.encodeIfPresent(startTime, forKey: .startTime)
        try c.encodeIfPresent(endTime, forKey: .endTime)
    }

    /// The track as it stands after the PATCH.
    public func applied(to track: AudioTrack) -> AudioTrack {
        var t = track
        t.timelineOffset = timelineOffset
        t.linkedShotId = linkedShotId
        t.clipRelativeOffset = clipRelativeOffset
        t.volume = volume
        t.fadeIn = fadeIn
        t.fadeOut = fadeOut
        if let startTime, let endTime { t.startTime = startTime; t.endTime = endTime }
        return t
    }
}

/// A timeline clip → a sibling (Jämmer) → a new take (the series' shared rules).
///
/// 1. The clip's audible part is exported as a 24-bit WAV at its sample rate.
/// 2. `POST /api/v1/documents?name=Flimmer – <clip>` opens it in a visible Jämmer window. A WAV
///    over Jämmer's body limit (256 MB) goes as an upload in chunks instead, opened by its id
///    (`SiblingClient.openDocument`, `uploadPolicy`).
/// 3. The calls run in the order the model gave them (`SiblingCallPlan`): consecutive steps as
///    one `/steps` request, operations with an endpoint of their own in between, jobs followed
///    to the end. Each `/steps` request and each job is one undo step in Jämmer, so a turn that
///    a job splits leaves several undo steps there (`[gain, echo, restore, gain]`: three). The
///    first failure stops the turn: the calls after it are reported as skipped.
/// 4. `POST …/export` brings the result back. It is uploaded to Flimmer's server (free:
///    conversion and waveform only) as a new track "<clip> (Jämmer)" at the same offset, with
///    the same shot link and mix and a link to the original (`sourceTrackId`), and the
///    original is muted with its own flag (on a server from before the flag: volume 0). The
///    original is never changed otherwise or removed.
/// 5. Jämmer's document stays open for the user, also when a call failed or the user cancelled:
///    what had run is there, and nothing comes back to the timeline.
///
/// The import (upload, placing, muting) is one undo step in Flimmer: `SiblingTake.undo` removes
/// the new track and gives the original its volume back; `redo` uploads the kept bytes again.
public struct SiblingRoundTrip: Sendable {
    public typealias Progress = @Sendable (String) async -> Void

    public let editing: any AudioTakeEditing
    public let projectId: String
    public let directory: SiblingDirectory
    /// The clip's audio as a local file, and whether to delete it afterwards.
    public let sourceAudio: @Sendable (AudioTrack) async throws -> (url: URL, temporary: Bool)
    /// Bit depth of the WAV that comes back. Flimmer's server keeps WAV uploads as they are and
    /// draws waveforms from 16-bit samples, so the take comes back as 16 bit, dithered.
    public var returnBitDepth = 16
    /// When the clip goes to the sibling in chunks, and how.
    public var uploadPolicy = SiblingUploadPolicy()
    /// How a turn's Glimmer calls make the episode's cover (nil: they fail with a note).
    public var cover: SiblingCoverFlow?

    public init(editing: any AudioTakeEditing, projectId: String, directory: SiblingDirectory = .shared,
                sourceAudio: @escaping @Sendable (AudioTrack) async throws -> (url: URL, temporary: Bool)) {
        self.editing = editing
        self.projectId = projectId
        self.directory = directory
        self.sourceAudio = sourceAudio
    }

    public struct Outcome: Sendable {
        /// One per call, in the order of the calls: what goes back to the Copilot.
        public var results: [SiblingToolResult]
        /// The new take, when the audio changed and came back.
        public var take: SiblingTake?
        /// "Flimmer – <clip>": the sibling's document, left open.
        public var documentName: String?
        public var documentId: String?
        /// A short line for the Copilot panel, in the app's language.
        public var summary: String
        /// The same line in English, for the agent API (whose words never follow the app's language).
        public var englishSummary: String = ""
        /// The user cancelled: the calls not finished are reported as `cancelled`.
        public var cancelled = false
        /// Why the turn was stopped before its first request (`SiblingCallPlan.validate`).
        public var invalid: [SiblingTurnProblem] = []
        /// The cover Glimmer made, on the canvas (`SiblingCoverFlow`).
        public var cover: SiblingCover?
        /// Jämmer's document with the episode's audio, opened for the cover's waveform.
        public var coverAudioDocument: SiblingDocument?
        /// What became of the still behind the cover (`SiblingCoverFlow.still`); nil without one.
        public var coverBackground: CoverBackgroundReport?
        /// What became of the cover's title (`SiblingCoverFlow.title`, or Flimmer's own text).
        public var coverTitle: CoverTitleReport?
        /// Why a step was skipped, in the app's language, by call id (`SiblingCallStatus.note`): the card
        /// says it on that step's row. Only the steps that have a reason of their own.
        public var skipReasons: [String: String] = [:]
    }

    /// `Flimmer – Repliken` for a clip named "Repliken.wav".
    public static func documentName(for clip: AudioTrack) -> String { "\(Sibling.me.displayName) – \(clipName(clip))" }

    public static func clipName(_ clip: AudioTrack) -> String {
        let name = (clip.originalName.isEmpty ? clip.filename : clip.originalName) as NSString
        let base = name.deletingPathExtension
        return base.isEmpty ? L("siblingRoundTrip.clip") : base
    }

    /// "Repliken (Jämmer)": `name` marked as coming from `sibling`. A name that already ends
    /// with that mark is left as it is: a take made from a take was called
    /// "tone (Jämmer) (Jämmer).wav".
    public static func marked(_ name: String, from sibling: Sibling) -> String { marked(name, by: sibling.displayName) }

    /// The same for an app named by its display name ("Jämmer", "Glimmer", "Photoshop").
    public static func marked(_ name: String, by app: String) -> String {
        let mark = "(\(app))"
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasSuffix(mark.lowercased()) ? trimmed : "\(trimmed) \(mark)"
    }

    // WHICH SAVE IT IS. Every ⌘S home from a linked app is a new take (or version) beside the
    // earlier ones, and the earlier ones are muted: without a number they all had one name
    // and the silent ones could not be told apart. The first save has no number
    // ("tone (Jämmer)"), the second is "tone (Jämmer 2)", the third "tone (Jämmer 3)".

    /// `name` without the app's mark, and the mark's number: ("tone", 1) for "tone (Jämmer)",
    /// ("tone", 3) for "tone (Jämmer 3)", ("tone", nil) for a name without the mark.
    public static func unmarked(_ name: String, by app: String) -> (base: String, save: Int?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let open = trimmed.range(of: "(", options: .backwards) else { return (trimmed, nil) }
        let inside = trimmed[open.upperBound..<trimmed.index(before: trimmed.endIndex)]
        let base = trimmed[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
        guard inside.lowercased().hasPrefix(app.lowercased()) else { return (trimmed, nil) }
        let rest = inside.dropFirst(app.count)
        if rest.isEmpty { return (base, 1) }
        guard rest.hasPrefix(" "), let number = Int(rest.dropFirst()), number >= 2 else { return (trimmed, nil) }
        return (base, number)
    }

    /// `name` marked as save number `save` from `app`: "tone (Jämmer)" for 1, "tone (Jämmer 2)"
    /// for 2. A name that already carries the app's mark gets the new number in its place,
    /// never a second mark.
    public static func marked(_ name: String, by app: String, save: Int) -> String {
        let base = unmarked(name, by: app).base
        return save <= 1 ? "\(base) (\(app))" : "\(base) (\(app) \(save))"
    }

    /// The number of the next save of `name` from `app`, given the names already in use (the
    /// clips on the timeline, the original among them) and the highest number this link has
    /// given: one more than the highest of them, so that a number is never given twice.
    public static func nextSave(of name: String, by app: String, among taken: [String], given: Int = 0) -> Int {
        let base = unmarked(name, by: app).base.lowercased()
        let used = taken.compactMap { other -> Int? in
            let (otherBase, number) = unmarked(other, by: app)
            return otherBase.lowercased() == base ? number : nil
        }
        return max(given, used.max() ?? 0) + 1
    }

    /// What a picture's version from a linked app is called: "Glimmer" for the app's first
    /// save of the picture, "Glimmer 2" for the second. Kept in the version's `metadata.name`.
    public static func versionName(app: String, save: Int) -> String { save <= 1 ? app : "\(app) \(save)" }

    /// The new take's file name: "Repliken (Jämmer).wav".
    public static func takeFileName(for clip: AudioTrack, from sibling: Sibling) -> String {
        APIClient.safeFileName(marked(clipName(clip), from: sibling)) + ".wav"
    }

    static func isCancellation(_ error: Error) -> Bool { error is CancellationError || Task.isCancelled }

    static func skipped(_ call: SiblingCall) -> SiblingToolResult {
        SiblingToolResult(id: call.id, tool: call.tool, args: call.args,
                          result: .object(["status": "skipped", "reason": .string(SiblingCallStatus.earlierCallFailed)]))
    }

    static func cancelled(_ call: SiblingCall) -> SiblingToolResult {
        SiblingToolResult(id: call.id, tool: call.tool, args: call.args,
                          result: .object(["status": .string(SiblingCallStatus.canceledWord), "reason": "the user canceled"]))
    }

    /// Runs one turn's sibling calls (the Copilot's `sibling_call` actions) on `clip`, in the
    /// model's order. Never throws: every call gets a result (`done`, `failed`, `reverted`,
    /// `skipped` or `cancelled`), so the model can say what happened. Cancelling the task stops
    /// it: a chunked upload is thrown away in the sibling and a running job cancelled there.
    ///
    /// The whole turn is checked first: an unknown tool or arguments that don't fit an
    /// operation's `params` mean the plan is wrong, so nothing is sent and every call is
    /// reported `skipped`, with the problems named for the model and (in the app's language) the user.
    ///
    /// `unknownPriceAccepted`: the slugs of the siblings the user has said yes to an unknown price
    /// for, in Flimmer (`UnknownPriceConsent`). A paid operation whose price its sibling does
    /// not state runs only for a sibling in it, and only then is `allowUnknownPrice` sent
    /// (`UnknownPriceRule.sibling`). Empty by default: never.
    public func run(_ calls: [SiblingCall], tools: SiblingToolSet, clip: AudioTrack?, allowPaid: Bool,
                    unknownPriceAccepted: Set<String> = [], progress: Progress = { _ in }) async -> Outcome {
        let problems = SiblingCallPlan.validate(calls, tools: tools)
        if !problems.isEmpty { return Self.rejected(calls, problems) }
        let (plans, _) = SiblingCallPlan.make(calls, tools: tools)
        var results: [String: SiblingToolResult] = [:]
        var take: SiblingTake?
        var documentName: String?
        var documentId: String?
        var coverResult: SiblingCover?
        var coverAudioDocument: SiblingDocument?
        var coverBackground: CoverBackgroundReport?
        var coverTitle: CoverTitleReport?
        var summary: [SaidText] = []
        var skipReasons: [String: String] = [:]
        // The first failure stops the turn; the user can cancel it.
        var stopped = false
        var cancelled = false

        for plan in plans {
            if stopped || cancelled {
                for p in plan.planned { results[p.call.id] = cancelled ? Self.cancelled(p.call) : Self.skipped(p.call) }
                continue
            }
            func failAll(_ error: Error) {
                if Self.isCancellation(error) {
                    cancelled = true
                    for p in plan.planned where results[p.call.id] == nil { results[p.call.id] = Self.cancelled(p.call) }
                } else {
                    stopped = true
                    for p in plan.planned where results[p.call.id] == nil { results[p.call.id] = .failure(p.call, error) }
                    summary.append(SaidText { error.localizedDescription })
                }
            }
            if let paid = plan.paidOperations.first, !allowPaid { failAll(SiblingError.paidNotConfirmed(paid)); continue }
            // An unknown price is not covered by `allowPaid`: without the user's yes for this
            // sibling nothing is sent, and with it the field goes only with the requests that need it.
            let unknown = plan.unknownPriceOperations
            guard case .send(let allowUnknownPrice) = UnknownPriceRule.sibling(
                needed: !unknown.isEmpty, allowPaid: allowPaid, acceptedForSibling: unknownPriceAccepted.contains(plan.sibling.slug)) else {
                failAll(SiblingError.unknownPriceNotAccepted(operation: unknown.first ?? "", sibling: plan.sibling))
                continue
            }
            // Glimmer works on a new cover document; the cover comes back to the canvas.
            if plan.sibling.slug == Sibling.glimmer.slug {
                guard let coverFlow = cover else {
                    failAll(SiblingError.badResponse(L("siblingRoundTrip.coverNeedsProject", plan.sibling.displayName)))
                    continue
                }
                let r = await coverFlow.run(plan, allowPaid: allowPaid, allowUnknownPrice: allowUnknownPrice, progress: progress)
                results.merge(r.results) { $1 }
                coverResult = r.cover ?? coverResult
                coverAudioDocument = r.jammerDocument ?? coverAudioDocument
                coverBackground = r.background ?? coverBackground
                coverTitle = r.title ?? coverTitle
                summary += r.lines
                skipReasons.merge(r.skipReasons) { $1 }
                if r.cancelled { cancelled = true } else if r.stopped { stopped = true }
                continue
            }
            let client: SiblingClient
            do { client = try await directory.client(for: plan.sibling) } catch { failAll(error); continue }
            let name = plan.sibling.displayName

            // The clip as a document in the sibling.
            var document: String?
            if plan.needsDocument, clip == nil {
                // No clip selected in Flimmer: "this clip" is the sibling's frontmost document.
                // It is worked on there; nothing comes back as a take, since no Flimmer clip is its source.
                do {
                    guard let front = try await client.frontmostDocument() else { throw SiblingError.noClip }
                    document = front.id
                    documentName = front.name
                    documentId = front.id
                } catch { failAll(error); continue }
            } else if plan.needsDocument, let clip {
                do {
                    await progress(L("siblingRoundTrip.exporting", Self.clipName(clip)))
                    let source = try await sourceAudio(clip)
                    defer { if source.temporary { try? FileManager.default.removeItem(at: source.url) } }
                    let wav = try ClipAudio.wav24(source: source.url, start: clip.startTime, end: clip.trimEnd)
                    try Task.checkCancellation()
                    await progress(L("siblingRoundTrip.opening", name))
                    let docName = Self.documentName(for: clip)
                    // Speech made with a cloned voice says so in the file (rule 9): Jämmer's own line, in ICMT.
                    let bytes = clip.clonedVoice.map { ClipAudio.withComment(wav.data, comment: $0.note) } ?? wav.data
                    document = try await client.openDocument(wav: bytes, name: docName, policy: uploadPolicy) { sent, total in
                        let mb = { (n: Int) in Localization.number(Double(n) / 1_048_576, fractionDigits: 0...0) }
                        await progress(L("siblingRoundTrip.sending", name, PackageExport.percent(total > 0 ? Double(sent) / Double(total) : 0),
                                         mb(sent), mb(total)))
                    }
                    documentName = docName
                    documentId = document
                } catch { failAll(error); continue }
            }

            // The segments in the model's order: each `/steps` group and each job is one undo
            // step in the sibling. The first failure stops the rest.
            var ran: [String] = []
            for segment in plan.segments {
                guard !stopped, !cancelled else { break }
                do {
                    try Task.checkCancellation()
                    switch segment {
                    case .steps(let group):
                        guard let document else { throw SiblingError.noClip }
                        await progress("\(name): \(group.map(\.operation.name).joined(separator: ", "))…")
                        let steps = group.map { SiblingStep(op: $0.operation.name, params: $0.call.args) }
                        do {
                            let response = try await client.runSteps(
                                documentId: document, steps, allowPaid: allowPaid,
                                allowUnknownPrice: allowUnknownPrice && group.contains { $0.operation.hasUnknownPrice })
                            let list: [JSONValue] = if case .array(let a)? = response["results"] { a } else { [] }
                            for (i, p) in group.enumerated() {
                                var r: [String: JSONValue] = ["status": "done"]
                                if i < list.count, case .object(let o) = list[i] { r.merge(o.filter { $0.key != "index" && $0.key != "op" }) { $1 } }
                                results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: .object(r))
                            }
                        } catch let failure as SiblingStepsFailure {
                            // Nothing of the request was applied: Jämmer says per step what happened.
                            for (i, p) in group.enumerated() {
                                var r: [String: JSONValue] = ["status": "failed"]
                                if i < failure.results.count, case .object(let o) = failure.results[i] { r.merge(o.filter { $0.key != "index" && $0.key != "op" }) { $1 } }
                                if r["status"] == "failed", r["error"] == nil { r["error"] = .string(failure.localizedDescription) }
                                if r["status"] == "reverted" { r["reason"] = "a later step of the same request failed; nothing of it was applied" }
                                results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: .object(r))
                            }
                            throw failure
                        }
                    case .call(let p):
                        var args = p.call.args
                        if p.operation.call?.path.contains("{id}") == true {
                            guard let document else { throw SiblingError.noClip }
                            if args["id"]?.stringValue.map({ $0.isEmpty || $0 == "selected-clip" }) ?? true { args["id"] = .string(document) }
                        }
                        await progress("\(name): \(p.operation.name)…")
                        var result = try await client.call(p.operation, args: args, allowPaid: allowPaid, allowUnknownPrice: allowUnknownPrice)
                        if p.operation.startsJob, result["job"] != nil {
                            let job = try SiblingJob(result)
                            let opName = p.operation.name
                            let done = try await client.followJob(job.id) { job in
                                await progress("\(name): \(opName) \(Int((job.progress * 100).rounded())) %")
                            }
                            result = .object(["job": done.json])
                        }
                        results[p.call.id] = SiblingToolResult(id: p.call.id, tool: p.call.tool, args: p.call.args, result: result)
                    }
                    if segment.changesAudio { ran += segment.planned.filter(\.operation.undoable).map(\.operation.name) }
                } catch {
                    if Self.isCancellation(error) {
                        cancelled = true
                    } else {
                        stopped = true
                        for p in segment.planned where results[p.call.id] == nil { results[p.call.id] = .failure(p.call, error) }
                        summary.append(SaidText { "\(name): \(error.localizedDescription)" })
                    }
                }
            }
            for p in plan.planned where results[p.call.id] == nil {
                results[p.call.id] = cancelled ? Self.cancelled(p.call) : Self.skipped(p.call)
            }

            // The changed audio comes back as a new take; after a failure or a cancel it stays in the sibling.
            if !ran.isEmpty, !stopped, !cancelled, let document, let clip {
                do {
                    await progress(L("siblingRoundTrip.fetching", name))
                    let wav = try await client.export(documentId: document, bitDepth: returnBitDepth)
                    try Task.checkCancellation()
                    await progress(L("siblingRoundTrip.adding"))
                    // Once begun, the import runs to its end (or rolls itself back): a cancel
                    // half-way would leave a track on the timeline that no undo step knows.
                    let sibling = plan.sibling
                    let imported = try await Task { try await importTake(wav, of: clip, from: sibling) }.value
                    take = imported
                    for p in plan.planned where p.operation.undoable {
                        guard case .object(var r)? = results[p.call.id]?.result else { continue }
                        r["take"] = .object(["trackId": .string(imported.newTrack.id), "name": .string(imported.newTrack.originalName),
                                             "originalMuted": true])
                        results[p.call.id]?.result = .object(r)
                    }
                    summary.append(SaidText { L("siblingRoundTrip.newTake", imported.newTrack.originalName) })
                    if plan.undoSteps > 1 { summary.append(SaidText { L("siblingRoundTrip.undoSteps", count: plan.undoSteps, name) }) }
                } catch {
                    if Self.isCancellation(error) { cancelled = true }
                    summary.append(SaidText { Self.isCancellation(error) ? L("siblingRoundTrip.canceledBeforeResult")
                                                                         : L("siblingRoundTrip.addFailed", error.localizedDescription) })
                    for p in plan.planned where p.operation.undoable {
                        guard case .object(var r)? = results[p.call.id]?.result else { continue }
                        r["import"] = .string(Self.isCancellation(error) ? SiblingCallStatus.canceledWord : "failed: \(error.localizedDescription)")
                        // A take that did not come home is a failure like any other: the steps ran
                        // in the sibling, but nothing reached the timeline, so they are `failed`
                        // (the card's error line comes from that) and the result says what is left.
                        if !Self.isCancellation(error), r["status"] == "done" {
                            r["status"] = "failed"
                            r["failedStage"] = "import"
                            r["error"] = .string("the steps ran in \(name), but the result could not be brought back to the timeline (\(error.localizedDescription)); the document ”\(documentName ?? "")” is still open in \(name)")
                            r["remains"] = .object(["siblingDocument": .object(["id": .string(document), "name": .string(documentName ?? ""), "open": true])])
                        }
                        results[p.call.id]?.result = .object(r)
                    }
                }
            } else if (stopped || cancelled), !ran.isEmpty, document != nil {
                summary.append(SaidText { L("siblingRoundTrip.leftInDocument", ran.joined(separator: ", "), name, documentName ?? "") })
            } else if !stopped, !cancelled, document != nil {
                summary.append(SaidText { clip == nil && !ran.isEmpty ? L("siblingRoundTrip.changedDocument", name, documentName ?? "") : L("siblingRoundTrip.done", name) })
            }
        }
        if cancelled { summary.insert(SaidText { L("siblingRoundTrip.canceled") }, at: 0) }

        let ordered = calls.map { results[$0.id] ?? .failure($0, SiblingError.unknownTool($0.tool)) }
        return Outcome(results: ordered, take: take, documentName: documentName, documentId: documentId,
                       summary: summary.map(\.shown).joined(separator: " "), englishSummary: summary.map(\.english).joined(separator: " "),
                       cancelled: cancelled, cover: coverResult, coverAudioDocument: coverAudioDocument, coverBackground: coverBackground,
                       coverTitle: coverTitle, skipReasons: skipReasons)
    }

    /// The answer to a turn that failed validation: nothing ran, every call is `skipped`.
    static func rejected(_ calls: [SiblingCall], _ problems: [SiblingTurnProblem]) -> Outcome {
        let all = JSONValue.array(problems.map(\.json))
        let results = calls.map { call -> SiblingToolResult in
            var r: [String: JSONValue] = [
                "status": "skipped",
                "reason": "Nothing in this turn ran: some calls were invalid. Fix them and send the whole turn again.",
                "problems": all,
            ]
            let own = problems.filter { $0.callId == call.id }
            if !own.isEmpty { r["error"] = .string(own.map(\.english).joined(separator: "; ")) }
            return SiblingToolResult(id: call.id, tool: call.tool, args: call.args, result: .object(r))
        }
        let summary = SaidText { L("siblingRoundTrip.rejected", problems.map(\.userText).joined(separator: " ")) }
        return Outcome(results: results, take: nil, documentName: nil, documentId: nil, summary: summary.shown, englishSummary: summary.english,
                       invalid: problems)
    }

    /// Uploads the processed audio as a new track next to `clip`, placed like it, and mutes the
    /// original. If placing or muting fails, the new track is removed again and the original's
    /// volume restored, so the timeline is as before.
    public func importTake(_ wav: Data, of clip: AudioTrack, from sibling: Sibling) async throws -> SiblingTake {
        let take = SiblingTake(original: clip, newTrack: clip, previousVolume: clip.volume ?? 1, wav: wav,
                               fileName: Self.takeFileName(for: clip, from: sibling), projectId: projectId)
        return try await take.apply(editing)
    }
}

/// The new take and everything needed to undo and redo it.
public struct SiblingTake: Sendable {
    public var original: AudioTrack
    /// As placed on the timeline.
    public var newTrack: AudioTrack
    /// The original's volume before it was muted.
    public var previousVolume: Double
    /// The processed audio, kept so redo can upload it again.
    public var wav: Data
    public var fileName: String
    public var projectId: String
    /// The take is the whole file edited (a linked edit in Jämmer), so it keeps the original's
    /// trim (`TakePlacement.init(_:trimWithin:)`); the round trip's take is the audible part.
    public var keepsTrim = false
    /// The original was muted with its own flag (its volume untouched), not with volume 0.
    public var mutedWithFlag = false
    /// The take group the take joined (servers with `ServerInfo.takeGroups`): its line's group,
    /// with the take active and every other member muted; nil on an older server, where the
    /// original alone was muted.
    public var group: Group?

    /// A take's write of its group: the body written, the server's `before` (which undoes it)
    /// and the takes that were heard and are muted now.
    public struct Group: Sendable, Equatable {
        public var id: String
        public var after: TakeGroupBody
        public var before: TakeGroupBody
        public var silenced: [AudioTrack]
    }

    /// Upload, place, mute. Returns the take with its (new) track.
    public func apply(_ editing: any AudioTakeEditing) async throws -> SiblingTake {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(fileName)
        try wav.write(to: file)

        let uploaded = try await editing.uploadAudio(file, projectId: projectId, sceneId: original.sceneId, sourceTrackId: original.id)
        let placement = TakePlacement(original, trimWithin: keepsTrim ? uploaded.duration : nil)
        // The original is muted with its own flag where the server has it (volume, fades and
        // trim stay as they are), else with volume 0 as before. With take groups the whole line
        // is one group instead: the new take active, every other take muted in one write.
        let flag = await editing.supportsClipMute()
        let grouped = flag ? await editing.supportsTakeGroups() : false
        var group: Group?
        do {
            try await editing.placeTake(uploaded.id, projectId: projectId, placement)
            if grouped {
                let clips = try await editing.audioClips(projectId: projectId)
                guard let joining = TakeGroups.joining(newTake: uploaded.id, original: original.id, in: clips) else {
                    throw TakeGroupError.originalGone
                }
                let answer = try await editing.putTakeGroup(joining.groupId, projectId: projectId, joining.body)
                group = Group(id: joining.groupId, after: joining.body, before: answer.before, silenced: joining.silenced)
            } else {
                try await editing.setMuted(original.id, projectId: projectId, true, flag: flag, volume: previousVolume)
            }
        } catch {
            try? await editing.deleteAudio(uploaded.id, projectId: projectId)
            if !grouped { try? await editing.setMuted(original.id, projectId: projectId, false, flag: flag, volume: previousVolume) }
            throw error
        }
        var placed = placement.applied(to: uploaded)
        placed.sourceTrackId = original.id
        placed.sceneId = uploaded.sceneId ?? original.sceneId
        if let group { placed.apply(TakeClipState(muted: false, takeGroupId: group.id, takeActive: true)) }
        var done = self
        done.newTrack = placed
        done.mutedWithFlag = flag
        done.group = group
        return done
    }

    /// Takes the new track off the timeline (deleting it on the server, with its file) and
    /// unmutes the original (its flag off, or its volume back). With a take group the group is
    /// first written back as it was (the server's `before`, with the new take as the active take
    /// it must still have): when someone changed the group since, that is refused (409 `stale`)
    /// and NOTHING is written, the take included.
    public func undo(_ editing: any AudioTakeEditing) async throws {
        if let group {
            _ = try await editing.putTakeGroup(group.id, projectId: projectId, group.before)
            try await editing.deleteAudio(newTrack.id, projectId: projectId)
            return
        }
        try await editing.deleteAudio(newTrack.id, projectId: projectId)
        try await editing.setMuted(original.id, projectId: projectId, false, flag: mutedWithFlag, volume: previousVolume)
    }

    /// Each clip's mute and group after the take (`after: true`) or after its undo: for the
    /// app's own list until it reads the timeline again. Empty without a take group.
    public func groupStates(after: Bool) -> [String: TakeClipState] {
        guard let group else { return [:] }
        return (after ? group.after : group.before).states(groupId: group.id)
    }

    /// Puts the same audio back as a new track (a new id) and mutes the original again.
    public func redo(_ editing: any AudioTakeEditing) async throws -> SiblingTake {
        try await apply(editing)
    }
}
