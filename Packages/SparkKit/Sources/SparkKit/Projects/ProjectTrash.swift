import Foundation

/// What a project has in the trash and can restore (`GET /api/projects/:id/trash`): stories,
/// and the scenes and shots that were deleted on their own. A scene or shot that went with its
/// story or scene is not listed: it comes back with it.
public struct ProjectTrash: Decodable, Sendable, Equatable {
    public struct TrashedStory: Decodable, Sendable, Identifiable, Hashable {
        public var id: String
        public var name: String
        public var deletedAt: Date
        /// How many scenes and shots went to the trash with the story.
        public var sceneCount: Int
        public var shotCount: Int

        /// "2 scener, 5 shots".
        public var contents: String { "\(ProjectTrash.scenes(sceneCount)), \(ProjectTrash.shots(shotCount))" }
    }

    public struct TrashedScene: Decodable, Sendable, Identifiable, Hashable {
        public var id: String
        public var name: String
        public var storyId: String
        public var storyName: String
        /// The scene's story is in the trash too: restore the story first.
        public var storyInTrash: Bool
        public var deletedAt: Date
        public var shotCount: Int

        /// "i Avsnitt 1 · 3 shots".
        public var contents: String { "\(L("trash.inStory", storyName)) · \(ProjectTrash.shots(shotCount))" }
        /// Why it cannot be restored now, or nil.
        public var blocked: String? { storyInTrash ? L("trash.restoreStoryFirst", storyName) : nil }
    }

    public struct TrashedShot: Decodable, Sendable, Identifiable, Hashable {
        public var id: String
        public var name: String
        public var sceneId: String
        public var sceneName: String
        /// The shot's scene is in the trash too: restore the scene first.
        public var sceneInTrash: Bool
        public var deletedAt: Date

        public var contents: String { L("trash.inScene", sceneName) }
        public var blocked: String? { sceneInTrash ? L("trash.restoreSceneFirst", sceneName) : nil }
    }

    public var stories: [TrashedStory]
    public var scenes: [TrashedScene]
    public var shots: [TrashedShot]

    public init(stories: [TrashedStory] = [], scenes: [TrashedScene] = [], shots: [TrashedShot] = []) {
        self.stories = stories
        self.scenes = scenes
        self.shots = shots
    }

    public var isEmpty: Bool { stories.isEmpty && scenes.isEmpty && shots.isEmpty }
    public var count: Int { stories.count + scenes.count + shots.count }

    /// When the item that has been in the trash longest went there; nil for an empty trash.
    public var oldest: Date? { (stories.map(\.deletedAt) + scenes.map(\.deletedAt) + shots.map(\.deletedAt)).min() }

    /// "Äldst: 12 dagar": how long the oldest item has been in the trash, in whole days, hours
    /// or minutes (rounded down: nothing is called older than it is). Nil for an empty trash.
    /// The trash is emptied only by the server's owner (`npm run purge:structure -- --older-than …`),
    /// who decides the age: this is what tells a user how near that their oldest item is.
    public func oldestLine(now: Date = .now) -> String? {
        guard let oldest else { return nil }
        return L("trash.oldest", Self.age(from: oldest, to: now))
    }

    /// "12 dagar", "1 dag", "3 timmar", "1 timme", "5 minuter", "1 minut", "mindre än en minut".
    static func age(from date: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds >= 86_400 { return L("age.days", count: seconds / 86_400) }
        if seconds >= 3600 { return L("age.hours", count: seconds / 3600) }
        if seconds >= 60 { return L("age.minutes", count: seconds / 60) }
        return L("age.underAMinute")
    }

    /// "1 scen", "12 scener" / "1 scene", "12 scenes"; the same for shots, stories and assets.
    static func scenes(_ n: Int) -> String { L("count.scenes", count: n) }
    static func shots(_ n: Int) -> String { L("count.shots", count: n) }
    static func stories(_ n: Int) -> String { L("count.stories", count: n) }
    static func assets(_ n: Int) -> String { L("count.assets", count: n) }
}

public extension APIClient {
    /// The project's trash. A server from before the trash for stories and scenes answers 404.
    func projectTrash(projectId: String) async throws -> ProjectTrash {
        try await get("/api/projects/\(projectId)/trash")
    }

    /// Brings a scene back from the trash with the shots that went with it. 409 while its
    /// story is in the trash.
    func restoreScene(_ id: String) async throws {
        let _: JSONValue = try await post("/api/scenes/\(id)/restore")
    }

    /// Brings a story back from the trash with the scenes and shots that went with it.
    func restoreStory(_ id: String) async throws {
        let _: JSONValue = try await post("/api/stories/\(id)/restore")
    }
}

/// The confirmation before a story or a scene is deleted: what goes with it, and where it goes.
/// Where it goes depends on the server (`ProjectStore.StructureTrashSupport`): one with the
/// trash keeps it restorable, one from before the trash deletes it for good. The text never
/// promises a trash that is not there.
public enum StructureDeleteConfirmation {
    public enum Target: Sendable, Equatable {
        /// A story with this many scenes and shots (in those scenes). `shots` nil: the shots
        /// have not been read yet, so no number is given (and none is claimed to be zero).
        case story(scenes: Int, shots: Int?)
        /// A scene with this many shots (nil: not read yet).
        case scene(shots: Int?)
    }

    /// The dialog's message, or nil when the delete must not be offered at all: the server's
    /// answer is not known, or it has no trash and the story still has scenes (it refuses then).
    ///
    ///     Storyn, 2 scener och 5 shots läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.
    ///     Scenen läggs i projektets papperskorg. Du kan återställa den därifrån.
    ///     Scenen och 3 shots tas bort för gott, med sina tagningar. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.
    public static func message(_ target: Target, trash: ProjectStore.StructureTrashSupport) -> String? {
        let (isStory, with, shots) = parts(target)
        // What goes: the story or the scene and what goes with it, as a list ("Storyn, 2 scener och 5 shots").
        let subject = Localization.list([isStory ? L("structureDelete.subject.story") : L("structureDelete.subject.scene")] + with)
        switch trash {
        case .unknown:
            return nil
        case .available:
            // Two whole sentences, one after the other.
            let restore = with.isEmpty ? L("structureDelete.restore.it") : (isStory ? L("structureDelete.restore.story") : L("structureDelete.restore.scene"))
            return L("structureDelete.toTrash", subject) + " " + restore
        case .missing:
            if case .story(let scenes, _) = target, scenes > 0 { return nil }
            return shots ? L("structureDelete.forGood.withTakes", subject) : L("structureDelete.forGood", subject)
        }
    }

    /// Added to the message for a story: its screenplays are not part of what goes. (A screenplay
    /// stays when its story is deleted, and the screenplay list says that its story is in the
    /// trash: `ScreenplayStoryMark`.)
    public static func screenplayNote(_ target: Target) -> String? {
        if case .story = target { return L("structureDelete.screenplayNote") }
        return nil
    }

    /// Why the delete is not offered (`message` is nil), to show instead of the dialog.
    public static func refusal(_ target: Target, trash: ProjectStore.StructureTrashSupport) -> String? {
        guard message(target, trash: trash) == nil else { return nil }
        if trash == .unknown { return L("structureDelete.refusal.unknown") }
        return L("structureDelete.refusal.noTrash")
    }

    /// The destructive button: "Lägg i papperskorgen" or "Radera för gott".
    public static func actionTitle(trash: ProjectStore.StructureTrashSupport) -> String {
        trash == .available ? L("structureDelete.action.toTrash") : L("structureDelete.action.forGood")
    }

    /// "Storyn" or "Scenen", what goes with it ("2 scener", "5 shots"; nothing for a count of
    /// zero; "deras shots" / "dess shots" for a count that is not known), and whether shots go.
    private static func parts(_ target: Target) -> (isStory: Bool, with: [String], shots: Bool) {
        func counted(_ shots: Int?, unknown: String) -> [String] {
            guard let shots else { return [unknown] }
            return shots > 0 ? [ProjectTrash.shots(shots)] : []
        }
        switch target {
        case .story(let scenes, let shots):
            // A story without scenes has no shots, whatever has been read.
            guard scenes > 0 else { return (true, [], false) }
            // The shots of one scene are "its", of several "their": no number is written, so two keys.
            let unknown = scenes == 1 ? L("structureDelete.shots.unknown.one") : L("structureDelete.shots.unknown.many")
            return (true, [ProjectTrash.scenes(scenes)] + counted(shots, unknown: unknown), shots != 0)
        case .scene(let shots):
            return (false, counted(shots, unknown: L("structureDelete.shots.unknown.one")), shots != 0)
        }
    }
}
