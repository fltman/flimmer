import Foundation

// SEND TO FLIMMER: A SIBLING'S PLAN (the series' Send to Flimmer contract, `audio.applySiblingPlan`).
//
// Jämmer uploads its files (`AgentUploads`) and sends one plan: new takes of clips that came from
// Flimmer, new clips, track settings, and things it only lists. Flimmer
//
//  1. reads the plan (`SiblingPlanRequest.parse`: an unknown field anywhere is 400 and names it);
//  2. checks ALL of it against the open project before anything is written
//     (`SiblingPlanContext.resolve`): the first problem refuses the whole plan with 422 and a
//     `reason`, plus `error.item`;
//  3. answers a dry run at once (`SiblingPlanResolved.dryRunJSON`), or
//  4. carries it out as one job (`SiblingPlanRun.apply`): every file to the server, each take on
//     its original's track and linked to it, then the originals muted WITH THEIR FLAG (volume,
//     fades and trim untouched) and the track settings set. All or nothing: a failure or a
//     cancel takes away what was made, unmutes, and puts the tracks back;
//  5. records it as ONE undo step, "Begärt av Jämmer" (`SiblingPlanStep`): ⌘Z takes it away
//     (`SiblingPlanApplied.undo`), ⇧⌘Z carries it out again with the same ids
//     (`SiblingPlanRun.apply(again:)`), and the transcripts the sibling sends for the plan's
//     new clips right after it are part of that step (`SiblingPlanStep.join`).

/// The plan as sent, checked for shape (not yet against the project).
public struct SiblingPlanRequest: Sendable, Equatable {
    public enum Mode: String, Sendable, CaseIterable { case takes, mix }
    public enum Kind: String, Sendable, CaseIterable { case take, new, mix }

    public struct Position: Sendable, Equatable {
        public var clipRelativeOffset: Double?
        public var timelineOffset: Double?
    }

    public struct Item: Sendable, Equatable {
        public var kind: Kind
        public var clipId: String?
        public var uploadId: String
        public var position: Position?
        public var name: String?
        public var trackId: String?
    }

    public struct TrackSetting: Sendable, Equatable {
        public var trackId: String
        public var volume: Double?
        public var muted: Bool?
    }

    public var projectId: String
    public var storyId: String
    public var exportVersion: Int
    public var mode: Mode
    public var dryRun: Bool
    public var items: [Item]
    public var trackSettings: [TrackSetting]
    /// What the sibling did that v1 does not carry out: shown to the user, nothing changed.
    public var listed: [JSONValue]

    public static let fields = ["projectId", "storyId", "exportVersion", "mode", "dryRun", "items", "trackSettings", "listed"]
    public static let itemFields = ["kind", "clipId", "uploadId", "position", "name", "trackId"]
    public static let positionFields = ["clipRelativeOffset", "timelineOffset"]
    public static let trackSettingFields = ["trackId", "volume", "muted"]
    public static let listedFields = ["kind", "clipId", "shotClipId", "note"]
    /// The export form this plan answers (FCPXML `com.brattoo.flimmer.exportVersion`).
    public static let exportVersion = 2

    static func bad(_ message: String, item: Int? = nil) -> AgentAPIError {
        var error = AgentAPIError(.badRequest, message)
        error.item = item
        return error
    }

    /// The plan from the operation's parameters. Every name it does not know is refused, with
    /// where it stands (`items[1].gain`), before anything is looked up.
    public static func parse(_ params: [String: JSONValue]) throws(AgentAPIError) -> SiblingPlanRequest {
        func string(_ value: JSONValue?, _ path: String, required: Bool = true, item: Int? = nil) throws(AgentAPIError) -> String? {
            switch value {
            case .string(let s)? where !s.trimmingCharacters(in: .whitespaces).isEmpty: return s
            case nil, .null?: if required { throw bad("\(path) is required (a string).", item: item) }; return nil
            default: throw bad("\(path) must be a non-empty string.", item: item)
            }
        }
        func number(_ value: JSONValue?, _ path: String, item: Int? = nil) throws(AgentAPIError) -> Double? {
            switch value {
            case .number(let n)? where n.isFinite: return n
            case nil, .null?: return nil
            default: throw bad("\(path) must be a number.", item: item)
            }
        }
        func objects(_ value: JSONValue?, _ path: String) throws(AgentAPIError) -> [[String: JSONValue]] {
            switch value {
            case nil, .null?: return []
            case .array(let list)?:
                var out: [[String: JSONValue]] = []
                for (i, element) in list.enumerated() {
                    guard case .object(let o) = element else { throw bad("\(path)[\(i)] must be an object.") }
                    out.append(o)
                }
                return out
            default: throw bad("\(path) must be an array.")
            }
        }
        func closed(_ object: [String: JSONValue], _ known: [String], _ path: String, item: Int? = nil) throws(AgentAPIError) {
            if let stranger = object.keys.sorted().first(where: { !known.contains($0) }) {
                throw bad("Unknown field \"\(path).\(stranger)\". Known: \(known.joined(separator: ", ")).", item: item)
            }
        }

        let projectId = try string(params["projectId"], "projectId")!
        let storyId = try string(params["storyId"], "storyId")!
        guard case .number(let version)? = params["exportVersion"], version.rounded() == version else {
            throw bad("exportVersion is required: the com.brattoo.flimmer.exportVersion of the FCPXML the plan answers (2).")
        }
        guard Int(version) == exportVersion else {
            throw bad("exportVersion \(Int(version)) is not one Flimmer answers: export the film again from Flimmer (exportVersion \(exportVersion)) and import that file.")
        }
        guard case .string(let modeName)? = params["mode"], let mode = Mode(rawValue: modeName) else {
            throw bad("mode must be \"takes\" or \"mix\".")
        }
        var dryRun = false
        if let flag = params["dryRun"] {
            guard case .bool(let b) = flag else { throw bad("dryRun must be true or false.") }
            dryRun = b
        }

        var items: [Item] = []
        for (i, o) in try objects(params["items"], "items").enumerated() {
            let path = "items[\(i)]"
            try closed(o, itemFields, path, item: i)
            guard case .string(let kindName)? = o["kind"], let kind = Kind(rawValue: kindName) else {
                throw bad("\(path).kind must be \"take\", \"new\" or \"mix\".", item: i)
            }
            let upload = try string(o["uploadId"], "\(path).uploadId", item: i)!
            var position: Position?
            switch o["position"] {
            case nil, .null?: break
            case .object(let p)?:
                try closed(p, positionFields, "\(path).position", item: i)
                let rel = try number(p["clipRelativeOffset"], "\(path).position.clipRelativeOffset", item: i)
                let abs = try number(p["timelineOffset"], "\(path).position.timelineOffset", item: i)
                guard (rel == nil) != (abs == nil) else {
                    throw bad("\(path).position has exactly one of clipRelativeOffset and timelineOffset.", item: i)
                }
                if let v = rel ?? abs, v < 0 { throw bad("\(path).position must be 0 or more.", item: i) }
                position = Position(clipRelativeOffset: rel, timelineOffset: abs)
            default: throw bad("\(path).position must be an object.", item: i)
            }
            let item = Item(kind: kind, clipId: try string(o["clipId"], "\(path).clipId", required: kind == .take, item: i),
                            uploadId: upload, position: position,
                            name: try string(o["name"], "\(path).name", required: false, item: i).map { String($0.prefix(200)) },
                            trackId: try string(o["trackId"], "\(path).trackId", required: false, item: i))
            switch kind {
            case .take:
                guard mode == .takes else { throw bad("\(path) is a take, but mode is \"mix\": a mix plan has one item of kind \"mix\".", item: i) }
                if item.trackId != nil { throw bad("\(path).trackId: a take goes on its original's track; trackId is for kind \"new\".", item: i) }
            case .new:
                guard mode == .takes else { throw bad("\(path) is kind \"new\", but mode is \"mix\".", item: i) }
                guard position?.timelineOffset != nil else { throw bad("\(path) needs position.timelineOffset: where the new clip starts.", item: i) }
                if item.clipId != nil { throw bad("\(path).clipId: a new clip has no origin; send it as kind \"take\".", item: i) }
            case .mix:
                guard mode == .mix else { throw bad("\(path) is kind \"mix\", but mode is \"takes\".", item: i) }
                if item.clipId != nil || item.trackId != nil || item.position != nil {
                    throw bad("\(path): a mix has only uploadId and name; it goes at 0 on a new track.", item: i)
                }
            }
            items.append(item)
        }
        if mode == .mix, items.count != 1 { throw bad("A mix plan has exactly one item, of kind \"mix\".") }

        var settings: [TrackSetting] = []
        for (i, o) in try objects(params["trackSettings"], "trackSettings").enumerated() {
            let path = "trackSettings[\(i)]"
            try closed(o, trackSettingFields, path)
            let id = try string(o["trackId"], "\(path).trackId")!
            let volume = try number(o["volume"], "\(path).volume")
            if let volume, !(0...1).contains(volume) { throw bad("\(path).volume must be between 0 and 1.") }
            var muted: Bool?
            switch o["muted"] {
            case nil, .null?: break
            case .bool(let b)?: muted = b
            default: throw bad("\(path).muted must be true or false.")
            }
            guard volume != nil || muted != nil else { throw bad("\(path) changes nothing: give volume and/or muted.") }
            settings.append(TrackSetting(trackId: id, volume: volume, muted: muted))
        }
        if mode == .mix, !settings.isEmpty { throw bad("A mix changes nothing else: trackSettings belong to mode \"takes\".") }

        var listed: [JSONValue] = []
        for (i, o) in try objects(params["listed"], "listed").enumerated() {
            try closed(o, listedFields, "listed[\(i)]")
            guard case .string? = o["kind"] else { throw bad("listed[\(i)].kind must be a string.") }
            for key in ["clipId", "shotClipId", "note"] where o[key] != nil {
                guard case .string? = o[key] else { throw bad("listed[\(i)].\(key) must be a string.") }
            }
            listed.append(.object(o))
        }
        return SiblingPlanRequest(projectId: projectId, storyId: storyId, exportVersion: Int(version), mode: mode, dryRun: dryRun,
                                  items: items, trackSettings: settings, listed: listed)
    }

    /// The published schema of `items`, `trackSettings` and `listed` (closed, as every schema of the API).
    public static var itemsSchema: JSONValue {
        .object([
            "type": "array",
            "items": .object([
                "type": "object", "additionalProperties": false, "required": .array(["kind", "uploadId"]),
                "properties": .object([
                    "kind": .object(["type": "string", "enum": .array(Kind.allCases.map { .string($0.rawValue) }),
                                     "description": "take: a new take of clipId; new: a new free clip; mix: the whole mix (mode mix)."]),
                    "clipId": .object(["type": "string", "description": "The original audio clip (kind take): com.brattoo.flimmer.clipId of the export."]),
                    "uploadId": .object(["type": "string", "description": "A completed upload (POST /api/v1/uploads) that no plan has used."]),
                    "position": .object([
                        "type": "object", "additionalProperties": false,
                        "description": "Where it starts. A take without it starts at its original's place. clipRelativeOffset for a take of a clip linked to a shot, timelineOffset for a free one (else 422 wrong_position_kind); a new clip needs timelineOffset.",
                        "properties": .object([
                            "clipRelativeOffset": .object(["type": "number", "minimum": 0, "description": "Seconds from the linked shot's start."]),
                            "timelineOffset": .object(["type": "number", "minimum": 0, "description": "Seconds from the timeline's start."]),
                        ]),
                    ]),
                    "name": .object(["type": "string", "description": "The new clip's name in Flimmer. Default: the upload's name without its extension."]),
                    "trackId": .object(["type": "string", "description": "Kind new: the track to put it on. Default: a new track named after the item."]),
                ]),
            ]),
        ])
    }

    public static var trackSettingsSchema: JSONValue {
        .object([
            "type": "array",
            "items": .object([
                "type": "object", "additionalProperties": false, "required": .array(["trackId"]),
                "properties": .object([
                    "trackId": .object(["type": "string", "description": "Track id (com.brattoo.flimmer.trackId of the export)."]),
                    "volume": .object(["type": "number", "minimum": 0, "maximum": 1, "description": "The track's shared volume."]),
                    "muted": .object(["type": "boolean", "description": "The track's shared mute."]),
                ]),
            ]),
        ])
    }

    public static var listedSchema: JSONValue {
        .object([
            "type": "array",
            "items": .object([
                "type": "object", "additionalProperties": false, "required": .array(["kind"]),
                "properties": .object([
                    "kind": .object(["type": "string", "description": "What was done in the sibling (trackChange, deleted, videoAudio …)."]),
                    "clipId": .object(["type": "string"]), "shotClipId": .object(["type": "string"]),
                    "note": .object(["type": "string", "description": "The sibling's own words, shown to the user as they are."]),
                ]),
            ]),
        ])
    }
}

/// The open project as a plan is checked against: its stories, the requested story's timeline,
/// its audio clips and tracks, and the uploads.
public struct SiblingPlanContext: Sendable {
    public var projectId: String
    public var storyIds: Set<String>
    /// The requested story's timeline: where each of its shots starts, and its clips' places.
    public var layout: TimelineLayout
    public var clips: [AudioTrack]
    public var tracks: [TimelineTrack]
    public var uploads: [String: AgentUpload]
    /// Whether this Mac's Flimmer removed the clip (`DeletedAudioClips`).
    public var wasDeleted: @Sendable (String) -> Bool
    /// The name of the new track a mix goes on, in the app's language ("Jämmer-mix").
    public var mixTrackName: String
    /// The server has take groups (`ServerInfo.takeGroups`): each take joins its line's group
    /// as the active take, and every other take of the line is muted (`TakeGroups.family`).
    public var takeGroups: Bool

    public init(projectId: String, storyIds: Set<String>, layout: TimelineLayout, clips: [AudioTrack], tracks: [TimelineTrack],
                uploads: [String: AgentUpload], wasDeleted: @escaping @Sendable (String) -> Bool = { _ in false }, mixTrackName: String,
                takeGroups: Bool = false) {
        self.takeGroups = takeGroups
        self.projectId = projectId
        self.storyIds = storyIds
        self.layout = layout
        self.clips = clips
        self.tracks = tracks
        self.uploads = uploads
        self.wasDeleted = wasDeleted
        self.mixTrackName = mixTrackName
    }

    static func refuse(_ reason: String, _ message: String, item: Int? = nil) -> AgentAPIError {
        var error = AgentAPIError(.unprocessable, message, reason: reason)
        // `error.item`: inside the error object, beside `reason` (the series' Send to Flimmer contract).
        if let item { error.item = item }
        return error
    }

    /// Where a clip starts on the requested story's timeline: its place there, or its own
    /// offset when it is not on that timeline.
    func start(of clip: AudioTrack) -> Double {
        layout.audio.first { $0.id == clip.id }?.start ?? clip.timelineOffset
    }

    /// The whole plan checked, in order: the project and story, then each item, then the track
    /// settings, then that there is something to do. The first problem refuses everything.
    public func resolve(_ plan: SiblingPlanRequest) throws(AgentAPIError) -> SiblingPlanResolved {
        guard plan.projectId == projectId else {
            throw Self.refuse("wrong_project", "The plan is for project \(plan.projectId), but the project open in Flimmer is \(projectId). Open that project in Flimmer and send again.")
        }
        guard storyIds.contains(plan.storyId) else {
            throw Self.refuse("wrong_story", "The story \(plan.storyId) is not in the open project (it may be in the trash).")
        }
        guard !plan.items.isEmpty || !plan.trackSettings.isEmpty else {
            throw Self.refuse("nothing_to_change", "The plan has no items and no track settings: there is nothing to change.")
        }
        let byClip = Dictionary(clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byTrack = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seenClips = Set<String>(), seenUploads = Set<String>()
        var resolved: [SiblingPlanResolved.Item] = []

        for (index, item) in plan.items.enumerated() {
            guard !seenUploads.contains(item.uploadId) else {
                throw SiblingPlanRequest.bad("items[\(index)] uses the upload \(item.uploadId), which another item of this plan uses too.", item: index)
            }
            seenUploads.insert(item.uploadId)
            guard let upload = uploads[item.uploadId] else {
                throw Self.refuse("unknown_upload", "There is no upload \(item.uploadId) (uploads are kept for an hour after they were written).", item: index)
            }
            switch upload.status {
            case .open: throw Self.refuse("upload_open", "The upload \(item.uploadId) is not completed: POST /api/v1/uploads/\(item.uploadId)/complete first.", item: index)
            case .used: throw Self.refuse("upload_used", "The upload \(item.uploadId) was used by another plan.", item: index)
            case .complete: break
            }
            let duration = upload.wav?.duration ?? 0
            let name = (item.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? (upload.name as NSString).deletingPathExtension

            switch item.kind {
            case .take:
                let clipId = item.clipId ?? ""
                guard !seenClips.contains(clipId) else {
                    throw Self.refuse("duplicate_clip", "Two items are takes of the clip \(clipId).", item: index)
                }
                seenClips.insert(clipId)
                guard let original = byClip[clipId] else {
                    if wasDeleted(clipId) {
                        throw Self.refuse("clip_deleted", "The clip \(clipId) was removed in Flimmer after the export.", item: index)
                    }
                    throw Self.refuse("unknown_clip", "There is no audio clip \(clipId) in the open project.", item: index)
                }
                let track = original.trackId.flatMap { byTrack[$0] }
                if let track, track.locked {
                    throw Self.refuse("locked_track", "The track \(track.name) of the clip \(clipId) is locked in Flimmer: unlock it there, then send again.", item: index)
                }
                let placement: SiblingPlanResolved.Placement
                switch (original.linkedShotId, item.position) {
                case (let shot?, let p?):
                    guard let rel = p.clipRelativeOffset else {
                        throw Self.refuse("wrong_position_kind", "The clip \(clipId) is linked to a shot: give position.clipRelativeOffset, not timelineOffset.", item: index)
                    }
                    placement = .linked(shotId: shot, clipRelativeOffset: rel)
                case (nil, let p?):
                    guard let abs = p.timelineOffset else {
                        throw Self.refuse("wrong_position_kind", "The clip \(clipId) is free (not linked to a shot): give position.timelineOffset, not clipRelativeOffset.", item: index)
                    }
                    placement = .free(timelineOffset: abs)
                case (let shot?, nil): placement = .linked(shotId: shot, clipRelativeOffset: max(0, original.clipRelativeOffset ?? 0))
                case (nil, nil): placement = .free(timelineOffset: max(0, original.timelineOffset))
                }
                let start: Double
                switch placement {
                case .linked(let shot, let rel): start = (layout.shots.first { $0.shot.id == shot }?.start ?? (self.start(of: original) - (original.clipRelativeOffset ?? 0))) + rel
                case .free(let t): start = t
                }
                resolved.append(.init(index: index, kind: .take, upload: upload, name: name, takeOf: original, trackId: original.trackId,
                                      trackName: track?.name, newTrackName: nil, placement: placement, start: start, duration: duration,
                                      sceneId: original.sceneId))
            case .new:
                var trackName: String?
                if let id = item.trackId {
                    guard let track = byTrack[id] else { throw Self.refuse("unknown_track", "There is no track \(id) in the open project.", item: index) }
                    if track.locked { throw Self.refuse("locked_track", "The track \(track.name) is locked in Flimmer: unlock it there, then send again.", item: index) }
                    trackName = track.name
                }
                let t = item.position?.timelineOffset ?? 0
                resolved.append(.init(index: index, kind: .new, upload: upload, name: name, takeOf: nil, trackId: item.trackId,
                                      trackName: trackName ?? name, newTrackName: item.trackId == nil ? name : nil,
                                      placement: .free(timelineOffset: t), start: t, duration: duration, sceneId: nil))
            case .mix:
                resolved.append(.init(index: index, kind: .mix, upload: upload, name: name, takeOf: nil, trackId: nil,
                                      trackName: mixTrackName, newTrackName: mixTrackName, placement: .free(timelineOffset: 0),
                                      start: 0, duration: duration, sceneId: nil))
            }
        }

        var settings: [SiblingPlanResolved.TrackSetting] = []
        for (i, setting) in plan.trackSettings.enumerated() {
            guard let track = byTrack[setting.trackId] else {
                var error = Self.refuse("unknown_track", "trackSettings[\(i)]: there is no track \(setting.trackId) in the open project.")
            error.fields["trackSetting"] = .number(Double(i))
            throw error
            }
            settings.append(.init(track: track, volume: setting.volume, muted: setting.muted))
        }

        // Overlaps: a warning, never an error. Each new clip against the other clips of its
        // track on this timeline (its own original aside), and against the plan's other new clips.
        var overlaps: [SiblingPlanResolved.Overlap] = []
        let replaced = Set(resolved.compactMap { $0.takeOf?.id })
        for item in resolved {
            guard let trackId = item.trackId else { continue }
            let end = item.start + item.duration
            for entry in layout.audio where entry.track.trackId == trackId && entry.id != item.takeOf?.id && !replaced.contains(entry.id) {
                let seconds = min(end, entry.end) - max(item.start, entry.start)
                if seconds > 0.0005 { overlaps.append(.init(item: item.index, with: entry.id, seconds: seconds)) }
            }
        }
        var warnings: [String] = []
        for item in resolved where item.kind == .take {
            if let original = item.takeOf, item.duration > 0, abs(item.duration - original.playLength) > 0.5 {
                warnings.append("Item \(item.index): the take is \(Self.seconds(item.duration)) s long and its original plays \(Self.seconds(original.playLength)) s.")
            }
        }
        var answer = SiblingPlanResolved(request: plan, items: resolved, trackSettings: settings, overlaps: overlaps, warnings: warnings)
        answer.trackCount = tracks.count
        if takeGroups {
            answer.groupPlans = Self.groupPlans(resolved, clips: clips)
            for i in answer.overlaps.indices {
                let o = answer.overlaps[i]
                answer.overlaps[i].sameTakeGroup = answer.groupPlan(of: o.item)?.members.contains { $0.id == o.with } == true
            }
        }
        return answer
    }

    /// Each take's line as one take group (decision 2026-11-19: a new take collects the whole
    /// chain to the root, older takes heard today too): the group's id, its members now with
    /// their mute, its active take now, and the plan's takes that join it (the last one active).
    static func groupPlans(_ items: [SiblingPlanResolved.Item], clips: [AudioTrack]) -> [SiblingPlanResolved.GroupPlan] {
        var plans: [SiblingPlanResolved.GroupPlan] = []
        for item in items where item.kind == .take {
            guard let original = item.takeOf.flatMap({ o in clips.first { $0.id == o.id } }) else { continue }
            let (groupId, members) = TakeGroups.family(of: original, in: clips)
            if let at = plans.firstIndex(where: { $0.groupId == groupId }) { plans[at].items.append(item.index); continue }
            plans.append(.init(groupId: groupId, members: members.map { TakeGroupMember(id: $0.id, muted: $0.isMutedForAll) },
                               activeBefore: TakeGroups.activeId(of: groupId, in: clips),
                               heard: members.filter { !$0.isMutedForAll }.map { .init(id: $0.id, name: $0.originalName) },
                               items: [item.index]))
        }
        return plans
    }

    static func seconds(_ v: Double) -> String { String(format: "%.2f", v) }
}

/// A plan that passed every check, with everything needed to carry it out.
public struct SiblingPlanResolved: Sendable {
    public enum Placement: Sendable, Equatable {
        case linked(shotId: String, clipRelativeOffset: Double)
        case free(timelineOffset: Double)
    }

    public struct Item: Sendable {
        public var index: Int
        public var kind: SiblingPlanRequest.Kind
        public var upload: AgentUpload
        public var name: String
        /// The original, for a take.
        public var takeOf: AudioTrack?
        /// The track it goes on; nil until a new one is made (`newTrackName`).
        public var trackId: String?
        public var trackName: String?
        /// A new track to make for it, with this name.
        public var newTrackName: String?
        public var placement: Placement
        /// Seconds on the requested story's timeline.
        public var start: Double
        public var duration: Double
        public var sceneId: String?

        /// The clip's file name on the server: its name with the upload's extension.
        public var fileName: String {
            let ext = (upload.name as NSString).pathExtension
            return name.hasSuffix(".\(ext)") || ext.isEmpty ? name : "\(name).\(ext.isEmpty ? "wav" : ext)"
        }
    }

    public struct TrackSetting: Sendable {
        public var track: TimelineTrack
        public var volume: Double?
        public var muted: Bool?
        public var patch: TrackPatch { TrackPatch(muted: muted, volume: volume) }
    }

    public struct Overlap: Sendable, Equatable {
        public var item: Int
        public var with: String
        public var seconds: Double
        /// `with` is in the take group the item's take joins (another take of the same line): an
        /// overlap that is expected, the takes of one line sit on top of each other.
        public var sameTakeGroup = false
    }

    public var request: SiblingPlanRequest
    public var items: [Item]
    public var trackSettings: [TrackSetting]
    public var overlaps: [Overlap]
    public var warnings: [String]
    /// How many tracks the project had when the plan was checked: the plan's new tracks come
    /// after them, the first at this place (0-based), and a redo puts each back at its place
    /// (pass 10, error D).
    public var trackCount = 0
    /// The take groups the plan's takes join (servers with take groups; else empty and each
    /// original is muted alone, as before).
    public var groupPlans: [GroupPlan] = []

    /// A take's line as one group: written once after the plan's clips are made (`apply`).
    public struct GroupPlan: Sendable, Equatable {
        public struct Clip: Sendable, Equatable { public var id: String; public var name: String }
        public var groupId: String
        /// The group's members as they are now (the chain to the root, older takes too), with their mute.
        public var members: [TakeGroupMember]
        /// The group's active take now (nil: none, or no group yet): the write's `ifActiveId`.
        public var activeBefore: String?
        /// The members heard now: the write mutes them.
        public var heard: [Clip]
        /// The plan's items (`Item.index`) whose takes join it; the last is the active take.
        public var items: [Int]

        /// The body once the plan's takes are made (`made`: their clip ids, in the items' order).
        public func body(made: [String]) -> TakeGroupBody {
            TakeGroupBody(activeId: made.last,
                          members: members.map { TakeGroupMember(id: $0.id, muted: true) }
                            + made.enumerated().map { TakeGroupMember(id: $1, muted: $0 != made.count - 1) },
                          ifActiveId: activeBefore)
        }
    }

    /// The group plan a take item joins.
    public func groupPlan(of item: Int) -> GroupPlan? { groupPlans.first { $0.items.contains(item) } }

    /// The originals the plan mutes alone (servers without take groups).
    public var originals: [String] { groupPlans.isEmpty ? items.compactMap { $0.takeOf?.id } : [] }

    /// Every clip the plan mutes: each take's original, and with take groups every other take of
    /// its line that is heard now (the group's earlier active take may be another clip).
    public var muted: [String] {
        var out: [String] = []
        for id in items.compactMap({ $0.takeOf?.id }) + groupPlans.flatMap({ $0.heard.map(\.id) }) where !out.contains(id) { out.append(id) }
        return out
    }
    public var uploadIds: [String] { items.map(\.upload.id) }

    static func round(_ v: Double) -> JSONValue { .number((v * 1000).rounded() / 1000) }

    func itemJSON(_ item: Item, clipId: String? = nil, trackId: String? = nil, clonedVoice: ClonedVoiceMark? = nil) -> JSONValue {
        var o: [String: JSONValue] = [
            "item": .number(Double(item.index)), "kind": .string(item.kind.rawValue), "name": .string(item.name),
            "trackId": (trackId ?? item.trackId).map(JSONValue.string) ?? .null,
            "trackName": item.trackName.map(JSONValue.string) ?? .null,
            "newTrack": .bool(item.newTrackName != nil),
            "timelineOffset": Self.round(item.start), "duration": Self.round(item.duration),
            "takeOf": item.takeOf.map { .string($0.id) } ?? .null,
        ]
        if case .linked(let shot, let rel) = item.placement {
            o["linkedShotId"] = .string(shot)
            o["clipRelativeOffset"] = Self.round(rel)
        }
        if let clipId { o["clipId"] = .string(clipId) }
        // Speech made with a cloned voice (rule 9): the new clip's mark, which a take gets from its original.
        if let mark = clonedVoice ?? item.takeOf?.clonedVoice { o["clonedVoice"] = mark.json }
        // The take group the take joins, and whether it is its active take (the plan's last take of the group).
        if let group = groupPlan(of: item.index) {
            o["takeGroupId"] = .string(group.groupId)
            o["active"] = .bool(group.items.last == item.index)
        }
        return .object(o)
    }

    var overlapsJSON: JSONValue {
        .array(overlaps.map { o in
            var entry: [String: JSONValue] = ["item": .number(Double(o.item)), "with": .string(o.with), "seconds": Self.round(o.seconds)]
            // Another take of the same line (the take group the item's take joins): written only when true.
            if o.sameTakeGroup { entry["sameTakeGroup"] = true }
            return .object(entry)
        })
    }

    func settingJSON(_ s: TrackSetting) -> JSONValue {
        var o: [String: JSONValue] = ["trackId": .string(s.track.id), "trackName": .string(s.track.name)]
        if let v = s.volume { o["volume"] = .number(v) }
        if let m = s.muted { o["muted"] = .bool(m) }
        return .object(o)
    }

    /// The 200 answer of a dry run: what would be made, muted and set. Nothing is written.
    public var dryRunJSON: JSONValue {
        .object([
            "dryRun": true,
            "wouldCreate": .array(items.map { itemJSON($0) }),
            "wouldMute": .array(muted.map(JSONValue.string)),
            "wouldSetTracks": .array(trackSettings.map(settingJSON)),
            "overlaps": overlapsJSON,
            "listed": .array(request.listed),
            "warnings": .array(warnings.map(JSONValue.string)),
        ])
    }

    /// A finished plan's result: the same shape, with the new clips' ids.
    public func resultJSON(_ applied: SiblingPlanApplied) -> [String: JSONValue] {
        [
            "dryRun": false,
            "created": .array(zip(items, applied.created).map { item, made in
                itemJSON(item, clipId: made.clip.id, trackId: made.clip.trackId, clonedVoice: made.clip.clonedVoice)
            }),
            "muted": .array(applied.allMuted.map(JSONValue.string)),
            "setTracks": .array(trackSettings.map(settingJSON)),
            "overlaps": overlapsJSON,
            "listed": .array(request.listed),
            "warnings": .array(warnings.map(JSONValue.string)),
        ]
    }

    /// The result of a plan that was canceled or failed while it was carried out: everything it
    /// had made was taken back (`rolledBack`), and `left` lists what could not be, in the shape
    /// of a finished plan (`created` with the clips' ids, `createdTracks`, `muted`, `setTracks`;
    /// all empty when nothing is left, `nothingLeft` true). `leftUndoStep`: what is left is one
    /// undo step in Flimmer, which ⌘Z takes away (pass 10, error C).
    public func stoppedResultJSON(_ left: SiblingPlanApplied, undoStep: Bool) -> [String: JSONValue] {
        let created: [JSONValue] = left.created.compactMap { made in
            items.first { $0.index == made.item }.map { itemJSON($0, clipId: made.clip.id, trackId: made.clip.trackId) }
        }
        let setTracks: [JSONValue] = left.previousTracks.compactMap { previous in
            trackSettings.first { $0.track.id == previous.id }.map(settingJSON)
        }
        var result: [String: JSONValue] = [
            "dryRun": false,
            "rolledBack": true,
            "nothingLeft": .bool(left.isEmpty),
            "left": .object(["created": .array(created), "createdTracks": .array(left.createdTracks.map(JSONValue.string)),
                             "muted": .array(left.allMuted.map(JSONValue.string)), "setTracks": .array(setTracks)]),
        ]
        if !left.isEmpty { result["leftUndoStep"] = .bool(undoStep) }
        return result
    }
}

/// What carrying out a plan needs from Flimmer's server, for the open project. `APIClient`
/// does it (`SiblingPlanServer`); tests use a fake. `id` is the id a redo asks for (what the
/// plan made the first time); a server that cannot take it gives a new one.
public protocol SiblingPlanEditing: Sendable {
    func addTrack(name: String, id: String?) async throws -> TimelineTrack
    func deleteTrack(_ id: String) async throws
    func updateTrack(_ id: String, _ patch: TrackPatch) async throws
    func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String?) async throws -> AudioTrack
    func updateAudio(_ id: String, _ patch: AudioPatch) async throws
    func deleteAudio(_ id: String) async throws
    /// An undo's delete: the clip goes, and the server keeps its file for the redo (servers with
    /// `ServerInfo.redoKeepsFiles`). False when it was deleted as `deleteAudio` deletes.
    func deleteAudioKeepingFile(_ id: String) async throws -> Bool
    /// A redo: the clip `deleteAudioKeepingFile` took away, back with its id from the file the
    /// server kept. Nil when this server cannot; `APIError.server` 410 when the file is gone.
    func restoreKeptAudio(id: String, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?,
                          timelineOffset: Double?) async throws -> AudioTrack?
    /// The undo step that kept these clips' files is gone: the server deletes them.
    func discardKeptAudio(_ ids: [String]) async
    /// Writes a whole take group (`PUT …/take-groups/:groupId`, servers with take groups).
    func putTakeGroup(_ groupId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer
    /// The server writes several groups in one transaction (`ServerInfo.takeGroupBatch`).
    func supportsTakeGroupBatch() async -> Bool
    /// Several groups in ONE transaction (`PUT …/take-groups`): one refused and none is written.
    func putTakeGroups(_ writes: [TakeGroupWrite]) async throws -> [TakeGroupAnswer]
}

public extension SiblingPlanEditing {
    /// A server that keeps no file for a redo: the clip and its file are deleted.
    func deleteAudioKeepingFile(_ id: String) async throws -> Bool {
        try await deleteAudio(id)
        return false
    }
    func restoreKeptAudio(id: String, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?,
                          timelineOffset: Double?) async throws -> AudioTrack? { nil }
    func discardKeptAudio(_ ids: [String]) async {}
    func putTakeGroup(_ groupId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
        throw TakeGroupError.unsupported
    }
    func supportsTakeGroupBatch() async -> Bool { false }
    func putTakeGroups(_ writes: [TakeGroupWrite]) async throws -> [TakeGroupAnswer] { throw TakeGroupError.unsupported }
}

/// `SiblingPlanEditing` on the open project of an `APIClient`.
public struct SiblingPlanServer: SiblingPlanEditing {
    public let api: APIClient
    public let projectId: String
    /// The server takes the ids to give (`ServerInfo.redoIds`); without it a redo makes new ones.
    public let keepsIds: Bool
    /// The server keeps an undone clip's file for the redo (`ServerInfo.redoKeepsFiles`); without
    /// it a redo needs the sibling's uploads, which the sibling may have deleted.
    public let keepsFiles: Bool
    public init(api: APIClient, projectId: String, keepsIds: Bool = false, keepsFiles: Bool = false) {
        self.api = api; self.projectId = projectId; self.keepsIds = keepsIds; self.keepsFiles = keepsFiles && keepsIds
    }

    public func addTrack(name: String, id: String?) async throws -> TimelineTrack {
        try await api.addTimelineTrack(projectId: projectId, name: name, id: keepsIds ? id : nil)
    }
    public func deleteTrack(_ id: String) async throws { try await api.deleteTimelineTrack(id) }
    public func updateTrack(_ id: String, _ patch: TrackPatch) async throws { _ = try await api.updateTimelineTrack(id, patch) }
    public func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String?) async throws -> AudioTrack {
        let clip = try await api.uploadWAV(file, projectId: projectId, name: name, sceneId: sceneId, sourceTrackId: sourceTrackId,
                                           trackId: trackId, timelineOffset: timelineOffset, id: keepsIds ? id : nil)
        // Back with the id it had: no longer one this Mac removed.
        if keepsIds, clip.id == id { DeletedAudioClips.shared.forget(clip.id, projectId: projectId) }
        return clip
    }
    public func updateAudio(_ id: String, _ patch: AudioPatch) async throws { try await api.updateAudio(id, projectId: projectId, patch) }
    public func deleteAudio(_ id: String) async throws { try await api.deleteAudio(id, projectId: projectId) }
    public func deleteAudioKeepingFile(_ id: String) async throws -> Bool {
        guard keepsFiles else { try await deleteAudio(id); return false }
        return try await api.deleteAudioKeepingFile(id, projectId: projectId)
    }
    public func restoreKeptAudio(id: String, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?,
                                 timelineOffset: Double?) async throws -> AudioTrack? {
        guard keepsFiles else { return nil }
        let clip = try await api.restoreKeptAudio(id, projectId: projectId, name: name, sceneId: sceneId, sourceTrackId: sourceTrackId,
                                                  trackId: trackId, timelineOffset: timelineOffset)
        DeletedAudioClips.shared.forget(clip.id, projectId: projectId)
        return clip
    }
    public func discardKeptAudio(_ ids: [String]) async {
        guard keepsFiles else { return }
        for id in ids { try? await api.discardKeptAudio(id, projectId: projectId) }
    }
    public func supportsTakeGroupBatch() async -> Bool { await api.supportsTakeGroupBatch() }
    public func putTakeGroups(_ writes: [TakeGroupWrite]) async throws -> [TakeGroupAnswer] {
        try await api.putTakeGroups(writes, projectId: projectId)
    }
    public func putTakeGroup(_ groupId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
        try await api.putTakeGroup(groupId, projectId: projectId, body)
    }
}

/// A plan that was carried out: what to take away again for undo.
public struct SiblingPlanApplied: Sendable {
    public struct Made: Sendable { public var item: Int; public var clip: AudioTrack }
    public var created: [Made] = []
    /// Tracks the plan made (for new clips and the mix).
    public var createdTracks: [String] = []
    /// Originals muted with their flag.
    public var muted: [String] = []
    /// Each muted original's own flag as it was just BEFORE this plan, which undo puts back
    /// (pass 9, error A: an original that an earlier plan had muted was unmuted by the undo of
    /// a second plan, so original and take were both heard). Missing: it was not muted.
    public var mutedBefore: [String: Bool] = [:]
    /// The tracks as they were before the plan's settings.
    public var previousTracks: [(id: String, patch: TrackPatch)] = []
    /// Each new track's place among the project's tracks (0-based) when the plan made it: a
    /// redo puts it back there, not at the end after tracks that came meanwhile without being
    /// in this undo history (pass 10, error D: an agent's `tracks.add`, another user's track).
    public var trackPlaces: [String: Int] = [:]
    /// The take groups the plan wrote, each with the server's `before`, which undoes it (and
    /// replaces `mutedBefore` for the clips in it).
    public var groups: [GroupWrite] = []
    /// The clips the group writes muted (heard before the plan).
    public var groupMuted: [String] = []

    /// A take group's write: its id, the body that undoes it, the clips it muted.
    public struct GroupWrite: Sendable, Equatable {
        public var groupId: String
        public var before: TakeGroupBody
        public var muted: [String]
        public init(groupId: String, before: TakeGroupBody, muted: [String]) { self.groupId = groupId; self.before = before; self.muted = muted }
    }

    public init() {}

    /// Every clip the plan muted: alone (`muted`) or in a group's write.
    public var allMuted: [String] {
        var out = muted
        for id in groupMuted where !out.contains(id) { out.append(id) }
        return out
    }

    /// Nothing made, muted or set.
    public var isEmpty: Bool { created.isEmpty && createdTracks.isEmpty && muted.isEmpty && previousTracks.isEmpty && groups.isEmpty }

    /// What `takeBack` did: the clips whose files the server keeps for a redo, the first
    /// failure (it goes on past one), and what could not be taken back (`left`, empty when
    /// everything was; a clip or track already gone counts as taken back).
    public struct TakenBack: Sendable {
        public var kept: Set<String> = []
        public var error: (any Error)?
        public var left = SiblingPlanApplied()
        /// A take group changed since the plan (409 `stale`) and `stopOnStale` was asked: NOTHING
        /// was written, and the step must go (decision 2026-11-19, 9).
        public var stale = false
    }

    /// Takes everything away again: the new clips and tracks, the originals' mute as each was
    /// before the plan, the track settings as they were. Goes on past a failure (a clip someone
    /// removed already), and throws the first.
    public func undo(_ editing: any SiblingPlanEditing) async throws {
        if let error = await takeBack(editing, keepingFiles: false).error { throw error }
    }

    /// `undo`, and with `keepingFiles` (the undo step's ⌘Z) each new clip's file is kept on the
    /// server for the redo where the server can (`deleteAudioKeepingFile`): the redo then needs
    /// no file of the sibling's, which may have deleted its uploads (pass 9, error B).
    public func takeBack(_ editing: any SiblingPlanEditing, keepingFiles: Bool, stopOnStale: Bool = false) async -> TakenBack {
        var outcome = TakenBack()
        /// True when it was done (or there was nothing left to do: 404).
        func attempt(_ work: () async throws -> Void) async -> Bool {
            do { try await work(); return true } catch let APIError.server(status, _, _) where status == 404 { return true } catch {
                if outcome.error == nil { outcome.error = error }
                return false
            }
        }
        // The take groups first, as they were before the plan (the new takes released, every
        // earlier take's mute as it was), while the new takes are still there to be named.
        // A group that cannot be written back keeps its new takes (deleting the active take
        // would leave its line silent): they stay with it, for the next ⌘Z.
        var keep: Set<String> = []
        if !groups.isEmpty, await editing.supportsTakeGroupBatch() {
            // ONE transaction for every group (decision 2026-11-19): one group
            // changed since the plan (409 `stale`), or refused otherwise, and none is written.
            do {
                _ = try await editing.putTakeGroups(groups.reversed().map { TakeGroupWrite(groupId: $0.groupId, body: $0.before) })
            } catch {
                outcome.error = error
                if stopOnStale, error.isTakeGroupStale {
                    outcome.stale = true
                    outcome.left = self
                    return outcome
                }
                outcome.left.groups = groups
                outcome.left.groupMuted = groupMuted
                for write in groups { keep.formUnion(write.before.clipIds) }
            }
        } else {
        for write in groups.reversed() {
            do { _ = try await editing.putTakeGroup(write.groupId, write.before) } catch {
                if stopOnStale, error.isTakeGroupStale, outcome.left.isEmpty, outcome.error == nil {
                    // Nothing written yet: nothing is, and the caller drops the step.
                    outcome.error = error
                    outcome.stale = true
                    outcome.left = self
                    return outcome
                }
                if outcome.error == nil { outcome.error = error }
                outcome.left.groups.insert(write, at: 0)
                for id in write.muted where !outcome.left.groupMuted.contains(id) { outcome.left.groupMuted.append(id) }
                keep.formUnion(write.before.clipIds)
            }
        }
        }
        for made in created.reversed() {
            if keep.contains(made.clip.id) { outcome.left.created.insert(made, at: 0); continue }
            let done = await attempt {
                if !keepingFiles { try await editing.deleteAudio(made.clip.id) }
                else if try await editing.deleteAudioKeepingFile(made.clip.id) { outcome.kept.insert(made.clip.id) }
            }
            if !done { outcome.left.created.insert(made, at: 0) }
        }
        for id in muted {
            let done = await attempt { try await editing.updateAudio(id, AudioPatch(muted: mutedBefore[id] ?? false)) }
            if !done { outcome.left.muted.append(id); outcome.left.mutedBefore[id] = mutedBefore[id] }
        }
        for (id, patch) in previousTracks.reversed() {
            let done = await attempt { try await editing.updateTrack(id, patch) }
            if !done { outcome.left.previousTracks.insert((id, patch), at: 0) }
        }
        for id in createdTracks.reversed() {
            let done = await attempt { try await editing.deleteTrack(id) }
            if !done { outcome.left.createdTracks.insert(id, at: 0); outcome.left.trackPlaces[id] = trackPlaces[id] }
        }
        return outcome
    }
}

/// Carrying a resolved plan out, all or nothing.
public enum SiblingPlanRun {
    public enum Failure: Error, Sendable, LocalizedError {
        /// A file a plan needs is gone (its upload expired, or the sibling deleted it).
        case fileGone(String)
        /// A redo: the clip's sound is neither kept on the server (`redoKeepsFiles`) nor among
        /// the sibling's uploads any more. `clip` is the clip's name, `upload` the upload's id.
        case notKept(clip: String, upload: String)
        public var errorDescription: String? {
            switch self {
            case .fileGone(let id): "The file of upload \(id) is no longer kept."
            case .notKept(let clip, let upload):
                "The sound of the clip \(clip) is no longer kept: not on the Flimmer server, and the upload \(upload) is gone."
            }
        }
    }

    public typealias Progress = @Sendable (Double) async -> Void

    /// A plan that stopped before it was done: canceled (`cause` is a `CancellationError`) or
    /// failed. Everything it had made was taken back the way ⌘Z takes a plan back
    /// (`SiblingPlanApplied.takeBack`), and `left` is what could not be (empty when nothing is
    /// left): the app makes that an undo step of its own and names it in the job's result.
    public struct Stopped: Error, LocalizedError {
        public let cause: any Error
        public let left: SiblingPlanApplied
        public init(cause: any Error, left: SiblingPlanApplied) { self.cause = cause; self.left = left }
        public var isCancel: Bool { cause is CancellationError }
        public var errorDescription: String? { (cause as? LocalizedError)?.errorDescription ?? cause.localizedDescription }
    }

    /// One request to the server, carried through even when the plan is canceled meanwhile:
    /// a canceled task's URLSession request is canceled too, after the server may already have
    /// done it (pass 10, error C: the plan's last track was made, its answer never read). The
    /// cancel is seen right after, once what the request made is recorded.
    static func shielded<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await Task { try await work() }.value
    }

    /// Every file to the server, placed; then the originals muted and the tracks set. A cancel
    /// is seen between any two requests (each request itself is carried through and recorded
    /// first), and after the last. On a failure or a cancel everything made is taken away again,
    /// the way ⌘Z takes a plan away, outside the canceled task (whose requests would all be
    /// canceled before they were sent: pass 10, error C, where nothing was taken back), and
    /// `Stopped` is thrown with the cause and what could not be taken back.
    ///
    /// `again`: a redo, which asks for the ids the plan's clips and new tracks had the first
    /// time (`SiblingPlanEditing` gives new ones where the server cannot take them), and puts
    /// each new track back at its place. `kept`: the clips whose files the server kept when the
    /// undo took them away; those come back from there, with their ids, and need no upload. Any
    /// other needs its upload's file.
    public static func apply(_ plan: SiblingPlanResolved, editing: any SiblingPlanEditing, file: @Sendable (String) async -> URL?,
                             again: SiblingPlanApplied? = nil, kept: Set<String> = [],
                             progress: Progress = { _ in }) async throws -> SiblingPlanApplied {
        var applied = SiblingPlanApplied()
        var earlierTracks = again?.createdTracks ?? []
        do {
            let steps = Double(max(1, plan.items.count + 1))
            for (n, item) in plan.items.enumerated() {
                try Task.checkCancellation()
                let earlier = again?.created.first { $0.item == item.index }?.clip.id
                let fromServer = earlier.map(kept.contains) == true
                // A first run, or a clip the server did not keep: the upload's file is needed.
                var url: URL?
                if !fromServer {
                    url = await file(item.upload.id)
                    if url == nil { throw again == nil ? Failure.fileGone(item.upload.id) : Failure.notKept(clip: item.fileName, upload: item.upload.id) }
                }
                var trackId = item.trackId
                if let name = item.newTrackName {
                    let wanted = earlierTracks.isEmpty ? nil : earlierTracks.removeFirst()
                    let track = try await shielded { try await editing.addTrack(name: name, id: wanted) }
                    applied.createdTracks.append(track.id)
                    // After the tracks the project had; a redo's at the place the first time had.
                    let place = wanted.flatMap { again?.trackPlaces[$0] } ?? (plan.trackCount + applied.createdTracks.count - 1)
                    applied.trackPlaces[track.id] = place
                    trackId = track.id
                    if again != nil {
                        try Task.checkCancellation()
                        try await shielded { try await editing.updateTrack(track.id, TrackPatch(position: place)) }
                    }
                }
                try Task.checkCancellation()
                // A take: linked to its original (`sourceTrackId`) and on its track. Without an
                // offset the server puts it where the original is, its shot link included.
                let offset: Double?
                switch item.placement {
                case .free(let t): offset = item.kind == .take && item.request(in: plan).position == nil ? nil : t
                case .linked: offset = nil
                }
                let onTrack = trackId
                var restored: AudioTrack?
                if fromServer, let earlier {
                    do {
                        restored = try await shielded {
                            try await editing.restoreKeptAudio(id: earlier, name: item.fileName, sceneId: item.sceneId,
                                                               sourceTrackId: item.takeOf?.id, trackId: onTrack, timelineOffset: offset)
                        }
                    } catch let APIError.server(status, _, _) where status == 410 { restored = nil }
                    if restored == nil {
                        // Not on the server after all (swept, or a server without it): the upload, if it is still there.
                        url = await file(item.upload.id)
                        if url == nil { throw Failure.notKept(clip: item.fileName, upload: item.upload.id) }
                    }
                }
                var clip: AudioTrack
                if let restored { clip = restored } else if let url {
                    clip = try await shielded {
                        try await editing.uploadWAV(url, name: item.fileName, sceneId: item.sceneId,
                                                    sourceTrackId: item.takeOf?.id, trackId: onTrack, timelineOffset: offset, id: earlier)
                    }
                } else { throw Failure.notKept(clip: item.fileName, upload: item.upload.id) }
                applied.created.append(.init(item: item.index, clip: clip))
                // The file's own length, in-point 0, volume 1, fades 0 (the upload's defaults);
                // only a linked take's own offset in its shot is set after.
                if case .linked(_, let rel) = item.placement, item.request(in: plan).position != nil {
                    try Task.checkCancellation()
                    let id = clip.id
                    try await shielded { try await editing.updateAudio(id, AudioPatch(clipRelativeOffset: rel)) }
                    clip.clipRelativeOffset = rel
                    applied.created[applied.created.count - 1].clip = clip
                }
                await progress(Double(n + 1) / steps)
            }
            // Each take's line as one take group: the plan's (last) take active, every other take muted.
            // With a server that writes several at once, every group in ONE transaction (a redo
            // whose group changed meanwhile then writes none of them).
            let groupWrites: [(group: SiblingPlanResolved.GroupPlan, write: TakeGroupWrite)] = plan.groupPlans.compactMap { group in
                let made = group.items.compactMap { index in applied.created.first { $0.item == index }?.clip.id }
                return made.isEmpty ? nil : (group, TakeGroupWrite(groupId: group.groupId, body: group.body(made: made)))
            }
            func record(_ group: SiblingPlanResolved.GroupPlan, _ answer: TakeGroupAnswer) {
                // As `wouldMute` said: each take's original, and every take of the line that was heard.
                var muted = plan.items.filter { group.items.contains($0.index) }.compactMap { $0.takeOf?.id }
                for id in group.heard.map(\.id) where !muted.contains(id) { muted.append(id) }
                applied.groups.append(.init(groupId: group.groupId, before: answer.before, muted: muted))
                for id in muted where !applied.groupMuted.contains(id) { applied.groupMuted.append(id) }
            }
            if !groupWrites.isEmpty, await editing.supportsTakeGroupBatch() {
                try Task.checkCancellation()
                let writes = groupWrites.map(\.write)
                let answers = try await shielded { try await editing.putTakeGroups(writes) }
                for (pair, answer) in zip(groupWrites, answers) { record(pair.group, answer) }
            } else {
                for pair in groupWrites {
                    try Task.checkCancellation()
                    let write = pair.write
                    let answer = try await shielded { try await editing.putTakeGroup(write.groupId, write.body) }
                    record(pair.group, answer)
                }
            }
            for id in plan.originals {
                try Task.checkCancellation()
                // What undo puts back: the flag as the plan found it (read just before the plan;
                // a redo keeps what the first time found, which the undo before it restored).
                let before = again?.mutedBefore[id] ?? (plan.items.first { $0.takeOf?.id == id }?.takeOf?.muted ?? false)
                try await shielded { try await editing.updateAudio(id, AudioPatch(muted: true)) }
                applied.muted.append(id)
                applied.mutedBefore[id] = before
            }
            for setting in plan.trackSettings {
                try Task.checkCancellation()
                let back = again?.previousTracks.first { $0.id == setting.track.id }?.patch ?? setting.patch.undoing(setting.track)
                try await shielded { try await editing.updateTrack(setting.track.id, setting.patch) }
                applied.previousTracks.append((setting.track.id, back))
            }
            // A cancel that came during the last request: the plan is taken back all the same.
            try Task.checkCancellation()
            await progress(1)
            return applied
        } catch {
            // All or nothing: what was made goes again, and nothing stays muted or changed.
            // Outside this (maybe canceled) task, so that the requests are sent.
            let made = applied
            let taken = await Task { await made.takeBack(editing, keepingFiles: false) }.value
            throw Stopped(cause: error, left: taken.left)
        }
    }
}

extension SiblingPlanResolved.Item {
    /// The item as it was sent.
    func request(in plan: SiblingPlanResolved) -> SiblingPlanRequest.Item { plan.request.items[index] }
}
