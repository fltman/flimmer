import Foundation
import Observation

// "REQUESTED BY JÄMMER": ONE NOTICE FOR EVERY CHANGE A SIBLING APP ASKS FOR.
//
// A sibling app (Jämmer, Glimmer) asks Flimmer to do things through the agent API and says who
// it is in the `X-Sibling` header. Only a restore from the trash used to show that on screen.
// Now it is one pattern: EVERY operation that changes the project's data and arrives with the
// header is shown, what was done and by whom, until the user closes it. It is decided in ONE
// place, where the agent API runs an operation (`AgentAPI.run` → `requested`), never by the
// operations themselves:
//
//  - an operation that changes data (`AgentOperation.changesData(with:)`) + the header: shown;
//  - `commands.run`: only for a command that changes data itself (a new note, a new shot), not for one that
//    only shows a view, a panel or a sheet;
//  - a read: never; no header (a plain agent, the user's own assistant): never.
//
// The notice never stacks. One change reads "En lapp lades till på canvasen." with
// "Requested by Jämmer" under it; more changes coalesce into one notice,
// "3 ändringar begärda av Jämmer", with the latest few as a list and "och N till" for the rest.
// The undo steps keep their own names ("Återställ scen", "Take från Jämmer", …).

public extension AgentOperation {
    /// Operations that are not reads and still change nothing in the project: where the app
    /// looks (`projects.open`, `mode.set`, `timeline.seek`: the playhead is view state), a batch
    /// (its steps are counted one by one), and stopping a job.
    static let changesNothing: Set<String> = ["projects.open", "mode.set", "timeline.seek", "batch.run", "jobs.cancel",
                                              // Files waiting for a plan: nothing in the project changes until one uses them.
                                              "uploads.create", "uploads.append", "uploads.complete", "uploads.delete"]
    /// Operations whose change is said when their job has finished (the notice comes from the
    /// app then, through the same `requested` path), not when the job starts: it may still fail.
    static let saidWhenJobEnds: Set<String> = ["audio.applySiblingPlan"]

    /// Operations that cannot be undone and reach outside the project: shown to the user for
    /// EVERY caller, also one that names no app in `X-Sibling` ("Requested by an agent"), so
    /// that nothing of this kind is done in the user's name unseen.
    static let shownForEveryCaller: Set<String> = ["share.revoke", "project.exportPackage", "project.importPackage"]
    /// What stands for a caller that did not say who it is.
    static let unnamedCaller = "an agent"

    /// Whether the operation changes the project's data (so that a sibling's request for it is shown).
    var changesData: Bool { method != .GET && !Self.changesNothing.contains(name) }

    /// The commands of `commands.run` that change the project's data by themselves. Every other
    /// command an agent may run only shows something (a view, a panel, a sheet): whatever the
    /// sheet can do later takes the user's own click. A new command that changes data when it
    /// is run is named here (the app's `AgentCommandPolicy` decides which commands exist for agents).
    static let changingCommands: Set<String> = ["newStickyNote", "newShot"]

    /// Whether THIS call changes the project's data: `changesData`, and for `commands.run`
    /// only a command that does (`changingCommands`). Zooming to fit or opening a panel for a
    /// sibling app is not a change, so nothing is said about it.
    func changesData(with params: [String: JSONValue]) -> Bool {
        guard changesData else { return false }
        // A dry run writes nothing.
        if params["dryRun"] == .bool(true) { return false }
        guard name == "commands.run" else { return true }
        return Self.changingCommands.contains(params["name"]?.stringValue ?? "")
    }
}

/// One change a sibling asked for.
public struct SiblingRequest: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    /// The sibling's slug as its header said it (`jammer`).
    public var sibling: String
    /// The operation's stable name (`canvas.addNote`).
    public var operation: String
    /// What was done, as a sentence: "En lapp lades till på canvasen."
    public var text: String

    public init(id: UUID = UUID(), sibling: String, operation: String, text: String) {
        self.id = id; self.sibling = sibling; self.operation = operation; self.text = text
    }
}

public enum SiblingRequestText {
    /// "Jämmer" for `jammer`; for an app this version does not know, its own slug, cleaned.
    public static func name(_ sibling: String) -> String {
        let slug = sibling.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = ["jammer": "Jämmer", "glimmer": "Glimmer", "flimmer": "Flimmer"] // i18n:ok the apps' names
        // A header is the caller's own word: only letters, digits, space, dot and dash are shown, and not many.
        let shown = String(slug.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " .-_".unicodeScalars.contains($0) }.prefix(40))
        // A caller that names no app, and a header with nothing to show: in the user's language.
        if slug == AgentOperation.unnamedCaller { return L("siblingRequest.anAgent") }
        return known[slug.lowercased()] ?? (shown.isEmpty ? L("siblingRequest.anotherApp") : String(shown))
    }

    /// "Jämmer ersatte ett rättat transkript": a sibling replaced a transcript a person had corrected.
    public static func transcriptReplaced(by sibling: String) -> String { L("siblingRequest.audio.setTranscript.replacedEdited", name(sibling)) }

    /// "Begärt av Jämmer" / "Requested by Jämmer": what the window says, in the app's language (the series' shared rules).
    /// The agent API's own words stay English in both.
    public static func requestedBy(_ sibling: String) -> String { L("siblingRequest.requestedBy", name(sibling)) }

    /// What an operation did, as one sentence. `name`: what the thing is called, when known
    /// (a restored scene's name). An operation this list does not know is named by its name.
    public static func describe(_ operation: String, params: [String: JSONValue] = [:], result: JSONValue = .null, name: String? = nil) -> String {
        let named = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        /// The sentence about a thing that may have a name: "Ett shot ändrades." or "Shot ”1A” ändrades."
        func thing(_ unnamed: String, _ withName: (String) -> String) -> String { named.isEmpty ? unnamed : withName(named) }
        switch operation {
        case "canvas.addNote": return L("siblingRequest.canvas.addNote")
        case "canvas.updateNode": return L("siblingRequest.canvas.updateNode")
        case "canvas.deleteNode": return L("siblingRequest.canvas.deleteNode")
        case "canvas.addFiles": return L("siblingRequest.canvas.addFiles")
        case "shots.update": return thing(L("siblingRequest.shots.update")) { L("siblingRequest.shots.update.named", $0) }
        case "shots.move": return thing(L("siblingRequest.shots.move")) { L("siblingRequest.shots.move.named", $0) }
        case "shots.delete": return thing(L("siblingRequest.shots.delete")) { L("siblingRequest.shots.delete.named", $0) }
        case "shots.restore": return thing(L("siblingRequest.shots.restore")) { L("siblingRequest.shots.restore.named", $0) }
        case "scenes.restore": return thing(L("siblingRequest.scenes.restore")) { L("siblingRequest.scenes.restore.named", $0) }
        case "stories.restore": return thing(L("siblingRequest.stories.restore")) { L("siblingRequest.stories.restore.named", $0) }
        case "scenes.reorder": return L("siblingRequest.scenes.reorder")
        case "tracks.add": return L("siblingRequest.tracks.add")
        case "tracks.update": return L("siblingRequest.tracks.update")
        case "tracks.delete": return L("siblingRequest.tracks.delete")
        case "audio.move": return L("siblingRequest.audio.move")
        case "audio.applySiblingPlan": return L("siblingRequest.audio.applySiblingPlan")
        case "audio.setTranscript": return L("siblingRequest.audio.setTranscript")
        case "audio.deleteTranscript": return L("siblingRequest.audio.deleteTranscript")
        case "assets.setTranscript": return L("siblingRequest.assets.setTranscript")
        case "assets.deleteTranscript": return L("siblingRequest.assets.deleteTranscript")
        case "assets.delete": return L("siblingRequest.assets.delete")
        case "assets.restore": return L("siblingRequest.assets.restore")
        case "share.revoke":
            // Which link, by who made it: never by its address.
            let by = result["revoked"]?["createdByName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return by.isEmpty ? L("siblingRequest.share.revoke") : L("siblingRequest.share.revoke.by", by)
        case "generate.queue": return L("siblingRequest.generate.queue")
        case "scripts.saveAsBranch": return L("siblingRequest.scripts.saveAsBranch")
        case "scripts.saveAsNewScript": return L("siblingRequest.scripts.saveAsNewScript")
        case "project.exportPackage": return L("siblingRequest.project.exportPackage")
        case "project.importPackage": return L("siblingRequest.project.importPackage")
        case "commands.run":
            let command = params["name"]?.stringValue ?? ""
            if command == "newStickyNote" { return L("siblingRequest.canvas.addNote") }
            if command == "newShot" { return L("siblingRequest.shots.create") }
            return command.isEmpty ? L("siblingRequest.command") : L("siblingRequest.command.named", command)
        default: return L("siblingRequest.other", operation)
        }
    }
}

/// The notice's model: what siblings have asked for since the user last closed it.
@MainActor
@Observable
public final class SiblingRequestNotices {
    /// How many changes are listed in the notice (the latest); the rest are "och N till".
    public static let listed = 4
    /// How many are remembered at all.
    public static let kept = 20

    /// The latest changes, oldest first (at most `kept`).
    public private(set) var requests: [SiblingRequest] = []
    /// How many there have been since the notice was last closed (may exceed `requests.count`).
    public private(set) var total = 0

    /// Where the notice is kept between runs, or nil (tests, and a notice that need not last).
    ///
    /// THE NOTICE DOES NOT HANG ON WINDOW RESTORATION, which is off for an ordinary user: what
    /// a sibling changed and the user has not yet closed is written to this file at each
    /// change and read when the app starts, so "Begärt av Jämmer" is still there after Flimmer
    /// was quit (or crashed) before the user saw it. Closing the notice removes the file.
    @ObservationIgnored private let file: URL?

    struct Saved: Codable {
        var requests: [SiblingRequest]
        var total: Int
    }

    /// Told after every change (`SiblingRequestBook` writes all projects' notices to one file).
    @ObservationIgnored var onChange: (() -> Void)?
    var saved: Saved { Saved(requests: requests, total: total) }

    /// One project's notice inside a `SiblingRequestBook`, as it was saved (nil: empty).
    init(saved: Saved?) {
        file = nil
        guard let saved else { return }
        requests = Array(saved.requests.suffix(Self.kept))
        total = max(saved.total, requests.count)
    }

    public init(file: URL? = nil) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        requests = Array(saved.requests.suffix(Self.kept))
        total = max(saved.total, requests.count)
    }

    /// `Application Support/Flimmer/SiblingRequests.json`, beside the linked edits' folder
    /// (the same data folder, also when a debug run has moved it).
    public static var standardFile: URL {
        LinkedEditStore.standard.root.deletingLastPathComponent().appendingPathComponent("SiblingRequests.json")
    }

    /// A sibling asked for a change and it was made.
    public func add(_ request: SiblingRequest) {
        total += 1
        requests.append(request)
        if requests.count > Self.kept { requests.removeFirst(requests.count - Self.kept) }
        save()
    }

    /// The user closed the notice.
    public func dismiss() {
        requests = []
        total = 0
        save()
    }

    private func save() {
        onChange?()
        guard let file else { return }
        if total == 0 {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(Saved(requests: requests, total: total)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    public var isEmpty: Bool { total == 0 }

    /// What the one notice says.
    public struct Content: Equatable, Sendable {
        /// One change: what was done. Several: "3 ändringar begärda av Jämmer".
        public var headline: String
        /// One change: "Requested by Jämmer". Several: nil (the headline says who).
        public var caption: String?
        /// Several: the latest changes, oldest first.
        public var lines: [String]
        /// Several: how many more there were than `lines` ("och 2 till").
        public var more: Int
        /// For VoiceOver, and announced once when the notice changes.
        public var spoken: String
    }

    public var content: Content? {
        guard total > 0, let latest = requests.last else { return nil }
        if total == 1 {
            let by = SiblingRequestText.requestedBy(latest.sibling)
            return Content(headline: latest.text, caption: by, lines: [], more: 0, spoken: "\(latest.text) \(by).")
        }
        // Who asked, in the order they first asked.
        var slugs: [String] = []
        for request in requests where !slugs.contains(where: { $0.lowercased() == request.sibling.lowercased() }) { slugs.append(request.sibling) }
        let names = slugs.map(SiblingRequestText.name)
        let who = Localization.list(names)
        let headline = L("siblingRequest.many.headline", count: total, who)
        let shown = requests.suffix(Self.listed)
        let lines = shown.map { names.count > 1 ? "\($0.text) (\(SiblingRequestText.name($0.sibling)))" : $0.text }
        let more = total - shown.count
        let tail = more > 0 ? [L("siblingRequest.many.more", count: more)] : []
        return Content(headline: headline, caption: nil, lines: lines, more: more,
                       spoken: ([L("siblingRequest.many.spokenHeadline", count: total, who)] + lines + tail).joined(separator: " "))
    }
}

/// THE NOTICE IS CARRIED PER PROJECT. "Begärt av Jämmer" is about a change in ONE project, so it
/// is shown in that project and nowhere else, and it is kept per project between runs. (It was
/// one notice for the whole app: once it survived a restart it could turn up in whatever
/// project was opened next, about a change made somewhere else.)
///
/// One `SiblingRequestNotices` per project id, made when first asked for; all of them are
/// written to one file, `{"projects": {"<id>": {"requests": […], "total": n}}}`, at each change,
/// and a project whose notice is closed leaves the file.
@MainActor
@Observable
public final class SiblingRequestBook {
    private var byProject: [String: SiblingRequestNotices] = [:]
    @ObservationIgnored private let file: URL?

    private struct Saved: Codable {
        var projects: [String: SiblingRequestNotices.Saved]
    }

    /// `legacyFile`: the single notice of the version before (`SiblingRequests.json`). It does
    /// not say which project it was about, so it cannot be shown in the right one: it is removed.
    public init(file: URL? = nil, legacyFile: URL? = nil) {
        self.file = file
        if let legacyFile { try? FileManager.default.removeItem(at: legacyFile) }
        guard let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        for (project, state) in saved.projects where !project.isEmpty && !state.requests.isEmpty {
            byProject[project] = make(state)
        }
    }

    /// `Application Support/Flimmer/SiblingRequestsByProject.json`, beside the linked edits' folder.
    public static var standardFile: URL {
        SiblingRequestNotices.standardFile.deletingLastPathComponent().appendingPathComponent("SiblingRequestsByProject.json")
    }

    private func make(_ state: SiblingRequestNotices.Saved? = nil) -> SiblingRequestNotices {
        let notices = SiblingRequestNotices(saved: state)
        notices.onChange = { [weak self] in self?.save() }
        return notices
    }

    /// The notice of one project (empty until a sibling changes something in it).
    public func notices(for projectId: String) -> SiblingRequestNotices {
        if let known = byProject[projectId] { return known }
        let made = make()
        byProject[projectId] = made
        return made
    }

    /// A sibling asked for a change in `projectId` and it was made.
    public func add(_ request: SiblingRequest, project projectId: String) {
        notices(for: projectId).add(request)
    }

    /// The projects that have something to say now.
    public var projectsWithNotices: [String] { byProject.filter { !$0.value.isEmpty }.keys.sorted() }

    private func save() {
        guard let file else { return }
        let projects = byProject.filter { !$0.value.isEmpty }.mapValues(\.saved)
        if projects.isEmpty {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(Saved(projects: projects)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
