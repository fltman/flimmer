import Foundation
import Observation

/// "Från manus till animatic", step 3–4: creates what a plan is missing, then a radio play of
/// the scenes and an animatic linked to it. Every call is free (no LLM, no ElevenLabs); voices
/// are never generated here.
///
/// `run` always starts by reading the project again and diffing the plan against it, so a run
/// that failed halfway is resumed by calling `run` once more: what was created is found and
/// kept, only the rest is created.
@MainActor
@Observable
public final class ScriptAnimaticRun {
    public enum Step: Int, CaseIterable, Sendable, Identifiable {
        case scenes, shots, radioPlay, animatic

        public var id: Int { rawValue }

        public var title: String {
            switch self {
            case .scenes: L("animaticRun.step.scenes")
            case .shots: L("animaticRun.step.shots")
            case .radioPlay: L("animaticRun.step.radioPlay")
            case .animatic: L("animaticRun.step.animatic")
            }
        }
    }

    public enum StepState: Sendable, Equatable {
        case pending
        case running(done: Int, total: Int)
        case done(String)
        case skipped(String)
        case failed(String)

        public var isFinished: Bool {
            switch self {
            case .done, .skipped: true
            default: false
            }
        }
    }

    public private(set) var states: [Step: StepState] = [:]
    public private(set) var isRunning = false
    /// Created over all runs of this object (a resumed run adds to them).
    public private(set) var createdScenes = 0
    public private(set) var createdShots = 0
    /// The plan's scenes in the project, in plan order (set once the scene step is done).
    public private(set) var sceneIds: [String] = []
    public private(set) var radioPlay: RadioPlay?
    public private(set) var animatic: Animatic?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let projectId: String

    public init(api: APIClient, projectId: String) {
        self.api = api
        self.projectId = projectId
    }

    public func state(of step: Step) -> StepState { states[step] ?? .pending }

    public var isFinished: Bool { Step.allCases.allSatisfy { state(of: $0).isFinished } }

    /// The failed step and its message, if the last run stopped.
    public var failure: (step: Step, message: String)? {
        for step in Step.allCases {
            if case .failed(let message) = state(of: step) { return (step, message) }
        }
        return nil
    }

    /// Runs (or resumes) the whole chain. `storyId` is where missing scenes go; nil means the
    /// project's first story, created as "Story 1" if the project has none.
    public func run(plan: ScriptAnimaticPlan, name: String, storyId: String? = nil) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        states = [:]
        let title = String((name.trimmingCharacters(in: .whitespaces).isEmpty ? "Animatic" : name.trimmingCharacters(in: .whitespaces)).prefix(200))
        var current = Step.scenes
        do {
            guard !plan.isEmpty else { throw RunError(L("animaticRun.error.noScenes")) }

            // 1. Scenes
            states[.scenes] = .running(done: 0, total: 0)
            var snapshot = try await Self.snapshot(api: api, projectId: projectId)
            var diff = ScriptAnimaticDiff(plan: plan, existing: snapshot.structure)
            let missingScenes = diff.scenes.filter { !$0.exists }
            if !missingScenes.isEmpty {
                let story = try await targetStory(requested: storyId, stories: snapshot.project.sortedStories)
                for (i, scene) in missingScenes.enumerated() {
                    states[.scenes] = .running(done: i, total: missingScenes.count)
                    try Task.checkCancellation()
                    _ = try await api.createScene(storyId: story, name: scene.plan.name)
                    createdScenes += 1
                }
                snapshot = try await Self.snapshot(api: api, projectId: projectId)
                diff = ScriptAnimaticDiff(plan: plan, existing: snapshot.structure)
            }
            guard diff.scenesToCreate == 0 else { throw RunError(L("animaticRun.error.scenesMissing")) }
            var ids: [String] = []
            for scene in diff.scenes { if let id = scene.existingSceneId, !ids.contains(id) { ids.append(id) } }
            sceneIds = ids
            states[.scenes] = .done(Self.counted(missingScenes.count, diff.scenes.count - missingScenes.count, .scenes))

            // 2. Shots
            current = .shots
            let total = diff.shotsToCreate
            states[.shots] = .running(done: 0, total: total)
            var done = 0
            for scene in diff.scenes {
                guard let sceneId = scene.existingSceneId else { continue }
                var order = (snapshot.structure.scenes.first { $0.id == sceneId }?.shots.map(\.sortOrder).max() ?? -1) + 1
                for item in scene.shotsToCreate {
                    try Task.checkCancellation()
                    _ = try await api.createPlannedShot(item.plan, sceneId: sceneId, sortOrder: order)
                    order += 1
                    done += 1
                    createdShots += 1
                    states[.shots] = .running(done: done, total: total)
                }
            }
            if total > 0 { snapshot = try await Self.snapshot(api: api, projectId: projectId) }
            states[.shots] = .done(Self.counted(total, diff.shotCount - total, .shots))

            // What the server will build from these scenes (it also takes shots outside the plan).
            let sceneOrder = snapshot.structure.scenes.filter { ids.contains($0.id) }
            let ordered = RadioPlayPreview.orderedShots(sceneOrder.flatMap(\.shots),
                                                        scenes: sceneOrder.map { (id: $0.id, sortOrder: $0.sortOrder) },
                                                        requestedSceneIds: ids)
            let expectedSegments = RadioPlayPreview.segments(fromDialogue: ordered.map(\.dialogue))

            // 3. Radio play
            current = .radioPlay
            states[.radioPlay] = .running(done: 0, total: 1)
            try Task.checkCancellation()
            var play: RadioPlay?
            if expectedSegments.isEmpty {
                radioPlay = nil
                states[.radioPlay] = .skipped(L("animaticRun.radioPlay.noDialogue"))
            } else {
                let existing = try await api.radioPlays(projectId: projectId)
                if let match = existing.first(where: { Self.isSame($0, name: title, sceneIds: ids, segments: expectedSegments) }) {
                    play = match
                    states[.radioPlay] = .done(L("animaticRun.radioPlay.existed", count: match.segments.count, match.name))
                } else {
                    let created = try await api.createRadioPlay(projectId: projectId, name: title, sceneIds: ids)
                    play = created
                    states[.radioPlay] = .done(L("animaticRun.radioPlay.created", count: created.segments.count, created.name))
                }
                radioPlay = play
            }

            // 4. Animatic
            current = .animatic
            states[.animatic] = .running(done: 0, total: 1)
            try Task.checkCancellation()
            guard !ordered.isEmpty else { throw RunError(L("animaticRun.error.noShots")) }
            let shotIds = ordered.map(\.id)
            let all = try await api.animatics(projectId: projectId)
            if let match = all.first(where: { $0.name == title && $0.radioPlayId == play?.id && $0.timeline.map(\.shotId) == shotIds }) {
                animatic = match
                states[.animatic] = .done(L("animaticRun.animatic.existed", count: match.timeline.count, match.name))
            } else {
                var created = try await api.createAnimatic(projectId: projectId, name: title, sceneIds: ids, radioPlayId: play?.id)
                // Until real audio exists, give dialogue shots a reading-time length instead of 3 s.
                let timed = Self.timeline(created.timeline, shots: ordered)
                if timed != created.timeline { created = try await api.updateAnimatic(created.id, timeline: timed) }
                animatic = created
                states[.animatic] = .done(play == nil ? L("animaticRun.animatic.created", count: created.timeline.count, created.name)
                                                      : L("animaticRun.animatic.createdLinked", count: created.timeline.count, created.name))
            }
        } catch {
            let cancelled = error is CancellationError
            let message = cancelled ? L("animaticRun.canceled") : error.localizedDescription
            let kept = createdScenes + createdShots > 0 || radioPlay != nil
            states[current] = .failed(kept ? L("animaticRun.failed.kept", message) : message)
        }
    }

    // MARK: Pieces

    struct RunError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func targetStory(requested: String?, stories: [Story]) async throws -> String {
        if let requested, stories.contains(where: { $0.id == requested }) { return requested }
        if let first = stories.first { return first.id }
        return try await api.createStory(projectId: projectId, name: "Story 1").id
    }

    /// The project's scenes (in story order) with their shots.
    public static func snapshot(api: APIClient, projectId: String) async throws
        -> (project: ProjectDetail, structure: ProjectStructureSnapshot) {
        let detail = try await api.project(projectId)
        let scenes = detail.sortedStories.flatMap(\.sortedScenes)
        var shots: [String: [Shot]] = [:]
        try await withThrowingTaskGroup(of: (String, [Shot]).self) { group in
            for scene in scenes {
                let id = scene.id
                group.addTask { (id, try await api.scene(id).shots) }
            }
            for try await (id, list) in group { shots[id] = list.sorted(by: Shot.timelineOrder) }
        }
        return (detail, ProjectStructureSnapshot(scenes: scenes.map {
            .init(id: $0.id, name: $0.name, sortOrder: $0.sortOrder, shots: shots[$0.id] ?? [])
        }))
    }

    /// A radio play this flow would otherwise create again: same name, scenes and lines.
    static func isSame(_ play: RadioPlay, name: String, sceneIds: [String], segments: [RadioPlay.Segment]) -> Bool {
        play.name == name && play.sceneIds == sceneIds
            && play.segments.map(\.characterName) == segments.map(\.characterName)
            && play.segments.map(\.line) == segments.map(\.line)
    }

    /// The timeline with reading-time lengths for dialogue shots that have no length of their own.
    static func timeline(_ timeline: [Animatic.Entry], shots: [Shot]) -> [Animatic.Entry] {
        let byId = Dictionary(shots.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return timeline.map { entry in
            guard let shot = byId[entry.shotId], (shot.duration ?? 0) <= 0,
                  let dialogue = shot.dialogue, !dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return entry }
            var e = entry
            e.duration = ScriptAnimaticPlan.estimatedDuration(forDialogue: dialogue)
            return e
        }
    }

    /// What a counted step did: whole sentences per kind ("3 scener skapade, 2 fanns redan").
    enum Counted { case scenes, shots }

    static func counted(_ created: Int, _ existing: Int, _ kind: Counted) -> String {
        let scenes = kind == .scenes
        switch (created, existing) {
        case (0, _): return scenes ? L("animaticRun.scenes.existed", count: existing) : L("animaticRun.shots.existed", count: existing)
        case (_, 0): return scenes ? L("animaticRun.scenes.created", count: created) : L("animaticRun.shots.created", count: created)
        default:
            let rest = Localization.number(Double(existing))
            return scenes ? L("animaticRun.scenes.createdAndExisted", count: created, rest)
                          : L("animaticRun.shots.createdAndExisted", count: created, rest)
        }
    }
}

public extension APIClient {
    /// Free. Creates a shot for a planned beat, with its `NAME: line` dialogue in the same call.
    func createPlannedShot(_ shot: ScriptAnimaticPlan.PlannedShot, sceneId: String, sortOrder: Int? = nil) async throws -> Shot {
        struct Body: Encodable { let name: String; let description: String?; let dialogue: String?; let sortOrder: Int? }
        let name = shot.name.trimmingCharacters(in: .whitespaces)
        return try await post("/api/scenes/\(sceneId)/shots",
                              Body(name: name.isEmpty ? "Shot" : name,
                                   description: shot.description.isEmpty ? nil : shot.description,
                                   dialogue: shot.dialogue, sortOrder: sortOrder))
    }
}
