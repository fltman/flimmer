import Foundation

/// "Från manus till animatic", step 1–2: a screenplay turned into scenes and shots, locally
/// and for free (no LLM). One shot per beat: every action paragraph and every dialogue line
/// becomes a shot, and dialogue is stored as `NAME: line` so the server's radio play picks up
/// the speaker (`segmentsFromShots` in `lib/radio-play.ts`).
public struct ScriptAnimaticPlan: Sendable, Hashable {
    public struct Options: Sendable, Hashable {
        /// Consecutive action paragraphs become one shot instead of one each.
        public var mergeConsecutiveAction: Bool
        /// Action paragraphs become (silent) shots. Off gives a dialogue-only plan.
        public var includeAction: Bool

        public init(mergeConsecutiveAction: Bool = false, includeAction: Bool = true) {
            self.mergeConsecutiveAction = mergeConsecutiveAction
            self.includeAction = includeAction
        }
    }

    public struct PlannedShot: Sendable, Hashable, Identifiable {
        public enum Kind: String, Sendable, Hashable { case action, dialogue }

        /// Ordinal in the whole plan (stable while the plan is edited).
        public var id: Int
        public var kind: Kind
        public var name: String
        /// The action text, or the parenthetical/context of a dialogue line.
        public var description: String
        /// Dialogue only: the speaker as the radio play will name it.
        public var speaker: String
        /// Dialogue only: the spoken text.
        public var line: String
        public var isIncluded: Bool

        public init(id: Int, kind: Kind, name: String, description: String = "", speaker: String = "", line: String = "",
                    isIncluded: Bool = true) {
            self.id = id
            self.kind = kind
            self.name = name
            self.description = description
            self.speaker = speaker
            self.line = line
            self.isIncluded = isIncluded
        }

        /// What goes in the shot's `dialogue` field: `NAME: line`, or nil for a silent shot.
        public var dialogue: String? {
            guard kind == .dialogue else { return nil }
            let text = ScriptAnimaticPlan.flatten(line)
            guard !text.isEmpty else { return nil }
            return "\(ScriptAnimaticPlan.speakerName(fromCue: speaker)): \(text)"
        }

        /// Seconds the shot gets in the animatic until real audio exists.
        public var estimatedDuration: Double {
            kind == .dialogue ? ScriptAnimaticPlan.estimatedDuration(forLine: line) : Animatic.defaultShotDuration
        }
    }

    public struct PlannedScene: Sendable, Hashable, Identifiable {
        /// Ordinal in the plan.
        public var id: Int
        /// The scene name in the project (the heading; repeated headings get " (2)", " (3)" …).
        public var name: String
        public var shots: [PlannedShot]
        public var isIncluded: Bool

        public init(id: Int, name: String, shots: [PlannedShot], isIncluded: Bool = true) {
            self.id = id
            self.name = name
            self.shots = shots
            self.isIncluded = isIncluded
        }

        public var includedShots: [PlannedShot] { isIncluded ? shots.filter(\.isIncluded) : [] }
    }

    public var scenes: [PlannedScene]

    public init(scenes: [PlannedScene]) { self.scenes = scenes }

    /// The speaker used for dialogue without a character cue (the server's own fallback name).
    public static let narratorName = "Narrator"
    static let maxShotNameLength = 40
    static let maxSceneNameLength = 200

    // MARK: Parsing

    public init(blocks: [ScreenplayBlock], options: Options = Options()) {
        var scenes: [PlannedScene] = []
        var usedNames: [String: Int] = [:]
        var nextShot = 0

        for range in ScreenplaySceneRange.scenes(in: blocks) {
            let part = Array(blocks[range.range])
            let hasHeading = part.first?.element == .sceneHeading
            var shots: [PlannedShot] = []
            var speaker = ""
            var context = ""

            func add(_ kind: PlannedShot.Kind, description: String, speaker: String = "", line: String = "") {
                let name = kind == .dialogue ? Self.shotName("\(speaker): \(line)") : Self.shotName(description)
                shots.append(PlannedShot(id: nextShot, kind: kind, name: name, description: description, speaker: speaker, line: line))
                nextShot += 1
            }

            for block in part.dropFirst(hasHeading ? 1 : 0) {
                let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                switch block.element {
                case .sceneHeading, .transition:
                    continue
                case .character:
                    speaker = Self.speakerName(fromCue: text)
                    context = ""
                case .parenthetical:
                    context = text
                case .dialogue:
                    let line = Self.flatten(text)
                    guard !line.isEmpty else { continue }
                    let who = speaker.isEmpty ? Self.narratorName : speaker
                    add(.dialogue, description: context.isEmpty ? "" : "\(who) \(Self.parenthesized(context))", speaker: who, line: line)
                    context = ""
                case .action:
                    speaker = ""
                    context = ""
                    guard options.includeAction, !text.isEmpty else { continue }
                    if options.mergeConsecutiveAction, let last = shots.last, last.kind == .action {
                        shots[shots.count - 1].description += "\n\n" + text
                    } else {
                        add(.action, description: text)
                    }
                }
            }
            // Text before the first heading only counts if it has content.
            guard hasHeading || !shots.isEmpty else { continue }

            var name = Self.sceneName(range.heading)
            let key = Self.sceneKey(name)
            let seen = (usedNames[key] ?? 0) + 1
            usedNames[key] = seen
            if seen > 1 {
                let suffix = " (\(seen))"
                name = String(name.prefix(Self.maxSceneNameLength - suffix.count)) + suffix
            }
            scenes.append(PlannedScene(id: scenes.count, name: name, shots: shots))
        }
        self.scenes = scenes
    }

    // MARK: Totals

    public var includedScenes: [PlannedScene] { scenes.filter(\.isIncluded) }
    public var includedShots: [PlannedShot] { scenes.flatMap(\.includedShots) }
    public var isEmpty: Bool { includedScenes.isEmpty }

    /// The lines a radio play of the plan's own shots would have, in order.
    public var segments: [RadioPlay.Segment] {
        RadioPlayPreview.segments(fromDialogue: includedShots.map(\.dialogue))
    }

    /// Characters ElevenLabs would bill for the planned lines (the paid step this flow never starts).
    public var billableCharacters: Int { segments.reduce(0) { $0 + $1.line.count } }

    /// Distinct speakers in order of first appearance.
    public var speakers: [String] {
        var seen = Set<String>()
        return segments.map(\.characterName).filter { seen.insert($0).inserted }
    }

    // MARK: Text helpers

    /// A character cue as a radio play name: no extension (`(V.O.)`, `(CONT'D)`), no dual-dialogue
    /// caret, no colon (the server splits on the first one) and at most 49 characters (the
    /// server only accepts a colon before index 50).
    public static func speakerName(fromCue cue: String) -> String {
        var name = cue
        if let paren = name.firstIndex(of: "(") { name = String(name[..<paren]) }
        name = name.replacingOccurrences(of: "^", with: "").replacingOccurrences(of: ":", with: " ")
        if name.hasPrefix("@") { name.removeFirst() }
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.utf16.count > 49 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? narratorName : name
    }

    /// One line of text: line breaks and runs of whitespace become single spaces.
    static func flatten(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func parenthesized(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("(") ? t : "(\(t))"
    }

    /// A short shot name from its content.
    static func shotName(_ text: String) -> String {
        let flat = flatten(text)
        guard flat.count > maxShotNameLength else { return flat.isEmpty ? "Shot" : flat }
        return String(flat.prefix(maxShotNameLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func sceneName(_ heading: String) -> String {
        let flat = flatten(heading)
        return flat.isEmpty ? L("animaticPlan.defaultSceneName") : String(flat.prefix(maxSceneNameLength))
    }

    /// Scene names compare case-insensitively, ignoring dash style, surrounding punctuation,
    /// a leading scene number ("12. INT. KÖK") and Fountain scene numbers ("… #12#").
    public static func sceneKey(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        if s.hasSuffix("#"), let open = s.dropLast().lastIndex(of: "#") { s = String(s[..<open]) }
        let digits = s.prefix(while: \.isNumber)
        if !digits.isEmpty {
            let rest = s.dropFirst(digits.count)
            if let sep = rest.first, sep == "." || sep == ")" || sep == " ", rest.dropFirst().contains(where: \.isLetter) {
                s = String(rest.dropFirst())
            }
        }
        return ScreenplaySceneRange.normalize(s)
    }

    static func textKey(_ text: String?) -> String {
        flatten(text ?? "").lowercased()
    }

    /// Reading time of a line: about 15 characters per second plus a short pause, at least 1.5 s.
    public static func estimatedDuration(forLine line: String) -> Double {
        let seconds = Double(flatten(line).count) / 15 + 0.6
        return max(1.5, (seconds * 10).rounded() / 10)
    }

    /// The same estimate for a stored `dialogue` field (`NAME: line` or plain narration).
    public static func estimatedDuration(forDialogue dialogue: String) -> Double {
        estimatedDuration(forLine: RadioPlayPreview.segments(fromDialogue: [dialogue]).first?.line ?? "")
    }
}

// MARK: - What the server will make of the shots

/// Client-side mirror of the server's pure radio play helpers (`lib/radio-play.ts`), so the
/// flow can preview lines, estimate cost and recognise a radio play it already created.
public enum RadioPlayPreview {
    /// One segment per non-empty dialogue: `NAME: line` when the first colon comes before
    /// UTF-16 index 50, else narration.
    public static func segments(fromDialogue dialogues: [String?]) -> [RadioPlay.Segment] {
        dialogues.compactMap { raw in
            guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            if let colon = text.firstIndex(of: ":") {
                let offset = text.utf16.distance(from: text.utf16.startIndex, to: colon)
                if offset > 0, offset < 50 {
                    return RadioPlay.Segment(
                        characterName: text[..<colon].trimmingCharacters(in: .whitespacesAndNewlines),
                        line: text[text.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            return RadioPlay.Segment(characterName: ScriptAnimaticPlan.narratorName, line: text)
        }
    }

    /// Shots in the order the server plays them: scenes by `sortOrder` (ties keep the order of
    /// `requestedSceneIds`), then the one shot order (`Shot.timelineOrder`). Shots of other
    /// scenes are dropped.
    public static func orderedShots(_ shots: [Shot], scenes: [(id: String, sortOrder: Int)], requestedSceneIds: [String]) -> [Shot] {
        let requested = Dictionary(requestedSceneIds.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let orderedScenes = scenes.enumerated().sorted { a, b in
            if a.element.sortOrder != b.element.sortOrder { return a.element.sortOrder < b.element.sortOrder }
            let (ra, rb) = (requested[a.element.id] ?? Int.max, requested[b.element.id] ?? Int.max)
            return ra != rb ? ra < rb : a.offset < b.offset
        }
        var rank: [String: Int] = [:]
        for (i, scene) in orderedScenes.enumerated() where rank[scene.element.id] == nil { rank[scene.element.id] = i }
        return shots
            .filter { rank[$0.sceneId] != nil }
            .sorted { a, b in
                let (sa, sb) = (rank[a.sceneId]!, rank[b.sceneId]!)
                return sa != sb ? sa < sb : Shot.timelineOrder(a, b)
            }
    }
}

// MARK: - Diff against the project

/// The scenes and shots a project already has (what the plan is compared with).
public struct ProjectStructureSnapshot: Sendable, Hashable {
    public struct Scene: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var sortOrder: Int
        public var shots: [Shot]

        public init(id: String, name: String, sortOrder: Int = 0, shots: [Shot] = []) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
            self.shots = shots
        }
    }

    public var scenes: [Scene]

    public init(scenes: [Scene] = []) { self.scenes = scenes }
}

/// What has to be created for a plan: scenes are matched by name (see
/// `ScriptAnimaticPlan.sceneKey`), shots inside a matched scene by their dialogue, their
/// description or their name. Every existing shot matches at most one planned shot, so a line
/// that occurs twice needs two shots. Running the flow again therefore creates nothing twice.
public struct ScriptAnimaticDiff: Sendable, Hashable {
    public struct ShotItem: Sendable, Hashable, Identifiable {
        public var plan: ScriptAnimaticPlan.PlannedShot
        public var existingShotId: String?
        public var id: Int { plan.id }
        public var exists: Bool { existingShotId != nil }
    }

    public struct SceneItem: Sendable, Hashable, Identifiable {
        public var plan: ScriptAnimaticPlan.PlannedScene
        public var existingSceneId: String?
        public var shots: [ShotItem]
        public var id: Int { plan.id }
        public var exists: Bool { existingSceneId != nil }
        public var shotsToCreate: [ShotItem] { shots.filter { !$0.exists } }
    }

    /// Included scenes only, in plan order, each with its included shots.
    public var scenes: [SceneItem]

    public init(plan: ScriptAnimaticPlan, existing: ProjectStructureSnapshot) {
        var byKey: [String: ProjectStructureSnapshot.Scene] = [:]
        for scene in existing.scenes {
            let key = ScriptAnimaticPlan.sceneKey(scene.name)
            if byKey[key] == nil { byKey[key] = scene }
        }
        scenes = plan.includedScenes.map { planned in
            let match = byKey[ScriptAnimaticPlan.sceneKey(planned.name)]
            var free = match?.shots ?? []
            let shots = planned.includedShots.map { shot -> ShotItem in
                guard let i = free.firstIndex(where: { Self.matches(shot, $0) }) else { return ShotItem(plan: shot, existingShotId: nil) }
                return ShotItem(plan: shot, existingShotId: free.remove(at: i).id)
            }
            return SceneItem(plan: planned, existingSceneId: match?.id, shots: shots)
        }
    }

    static func matches(_ planned: ScriptAnimaticPlan.PlannedShot, _ shot: Shot) -> Bool {
        let key = ScriptAnimaticPlan.textKey
        let existingDialogue = key(shot.dialogue)
        if let dialogue = planned.dialogue {
            if existingDialogue == key(dialogue) { return true }
        } else if existingDialogue.isEmpty, !key(planned.description).isEmpty, key(shot.description) == key(planned.description) {
            return true
        }
        // Same name counts only when the existing shot doesn't say something else.
        return key(shot.name) == key(planned.name) && (existingDialogue.isEmpty || planned.dialogue == nil)
    }

    public var scenesToCreate: Int { scenes.count { !$0.exists } }
    public var existingScenes: Int { scenes.count - scenesToCreate }
    public var shotCount: Int { scenes.reduce(0) { $0 + $1.shots.count } }
    public var shotsToCreate: Int { scenes.reduce(0) { $0 + $1.shotsToCreate.count } }
    public var existingShots: Int { shotCount - shotsToCreate }
    /// Nothing left to create.
    public var isSatisfied: Bool { scenesToCreate == 0 && shotsToCreate == 0 }

    /// "3 nya scener, 14 nya shots · 2 scener och 5 shots finns redan".
    public var summary: String {
        var parts: [String] = []
        if isSatisfied {
            parts.append(L("animaticPlan.summary.allThere"))
        } else {
            parts.append(L("animaticPlan.summary.new", L("animaticPlan.summary.newScenes", count: scenesToCreate),
                           L("animaticPlan.summary.newShots", count: shotsToCreate)))
        }
        if existingScenes > 0 || existingShots > 0 {
            parts.append(L("animaticPlan.summary.existing", L("count.scenes", count: existingScenes), L("count.shots", count: existingShots)))
        }
        return parts.joined(separator: " · ")
    }
}
