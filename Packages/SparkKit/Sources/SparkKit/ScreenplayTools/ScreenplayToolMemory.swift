import Foundation
import Observation

/// What the screenplay tools of one script have made: the Dramaturg's
/// analyses, the rewrite's suggestion and conversation, and the text written for them. The tools
/// are switched in one place of the inspector, which throws the panel away; what was paid for
/// stays here, also a run that lands after the switch. A run that is on its way is not started a
/// second time (`isRunning`, `AlreadyRunning`): a second press would be a second paid request
/// for the same thing.
///
/// Saved on this Mac with the project's drafts (`ProjectDraftStore`): a paid result does not
/// go with the window. A result is kept as the server's own JSON (`ServerJSONResult`) and read
/// again from it. A run still on its way when the window closes goes on and lands in the file.
///
/// Every run has an id (`clientRunId`), kept in the file while it is on its way
/// (`ToolRunMarker`). A server that keeps runs (`ServerInfo.toolRunIds`) saves the paid answer
/// before it is sent, so when Flimmer ended before it came, the project's next opening asks the
/// server for it (`ScreenplayToolShelf.recoverRuns`): done lands here as if it had come, failed
/// says the server's error, and only a run the server does not know (an older server, or a run
/// that never reached it) says "Avbröts när fönstret stängdes, innan svaret kom." (`interrupted`).
@MainActor
@Observable
public final class ScreenplayToolMemory {
    /// `run` was asked for a key that is already running: nothing was started.
    public struct AlreadyRunning: Error, Sendable {}

    private var results: [String: any Sendable] = [:]
    /// The results as they are written: the server's JSON (or the text of a text result).
    private var saved: [String: JSONValue] = [:]
    private var running: Set<String> = []
    /// The id of each run on its way, as the file keeps it.
    private var markers: [String: ToolRunMarker] = [:]
    /// Runs that were on their way when Flimmer last ended, to be asked for on the server.
    public private(set) var awaitingServer: [String: ToolRunMarker] = [:]
    /// Runs that were on their way when Flimmer last ended: they never came.
    private var interrupted: Set<String> = []
    /// The tools whose error is the interruption's (a new run of the tool takes it away).
    @ObservationIgnored private var interruptionShown: Set<String> = []
    /// Counted up by Ta bort: a run that started before it lands in nothing.
    @ObservationIgnored private var generation = 0
    /// Why the last run of a tool failed, by tool ("dramaturg", "rewrite", …).
    public var errors: [String: String] = [:]

    /// The rewrite's suggestion, the passage it was made for, the chosen scene and the
    /// conversation about the whole script.
    public var rewritten: String? { didSet { onChange?() } }
    public var rewrittenSelection: ScreenplaySelection? { didSet { onChange?() } }
    public var rewriteSceneId: Int? { didSet { onChange?() } }
    public var rewriteUsesSelection = false { didSet { onChange?() } }
    public var rewriteTurns: [RewriteChatTurn] = [] { didSet { onChange?() } }
    /// The Dramaturg's own fields (what-if scenario, genre): written text stays as well.
    public var whatIfScenario = "" { didSet { onChange?() } }
    public var genre = "" { didSet { onChange?() } }
    /// Something to write changed (the store writes it once it has been quiet).
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?

    public init() {}

    /// The tool a run belongs to, for its error line.
    public static func tool(forRun key: String) -> String {
        key == "rewrite" || key == "rewriteChat" ? "rewrite" : "dramaturg"
    }

    public static var interruptedMessage: String { L("screenplayTools.interrupted") }

    public func result<T: Sendable>(_ key: String, as type: T.Type) -> T? {
        if let value = results[key] as? T { return value }
        guard let json = saved[key] else { return nil }
        if let kind = T.self as? any ServerJSONResult.Type { return kind.init(loose: json) as? T }
        if T.self == String.self { return json.stringValue as? T }
        return nil
    }

    public func isRunning(_ key: String) -> Bool { running.contains(key) }

    /// Runs `work` and keeps its result under `key`, also when the panel that asked is gone by
    /// the time it lands. Throws `AlreadyRunning` (and runs nothing) while `key` is on its way.
    @discardableResult
    public func run<T: Sendable>(_ key: String, _ work: () async throws -> T) async throws -> T {
        try await run(key, message: nil) { _ in try await work() }
    }

    /// The same, with the run's id: `work` gets the `clientRunId` to send (the API sends it
    /// only to a server that keeps runs). `message`: what the user wrote, for a run whose answer
    /// is a turn of a conversation (the rewrite's chat), so that a run fetched from the server
    /// later is shown with its question.
    @discardableResult
    public func run<T: Sendable>(_ key: String, message: String?, _ work: (String) async throws -> T) async throws -> T {
        guard !running.contains(key) else { throw AlreadyRunning() }
        let tool = Self.tool(forRun: key)
        interrupted = interrupted.filter { Self.tool(forRun: $0) != tool }
        if interruptionShown.remove(tool) != nil { errors[tool] = nil }
        let marker = ToolRunMarker(clientRunId: UUID().uuidString.lowercased(), message: message)
        running.insert(key)
        markers[key] = marker
        onChange?()                    // the marker: a run is on its way, with its id
        defer {
            running.remove(key)
            markers[key] = nil
            onChange?()
        }
        let started = generation
        let value = try await work(marker.clientRunId)
        guard generation == started else { return value }
        results[key] = value
        if let json = (value as? any ServerJSONResult)?.serverJSON ?? (value as? String).map(JSONValue.string) {
            saved[key] = json
        }
        return value
    }

    /// Rensa samtal: only the conversation goes.
    public func clearRewriteChat() { rewriteTurns = [] }

    // MARK: On disk

    public var snapshot: ToolMemorySnapshot {
        ToolMemorySnapshot(results: saved, running: running.sorted(), interrupted: interrupted.sorted(), runs: markers,
                           rewritten: rewritten, rewrittenSelection: rewrittenSelection, rewriteSceneId: rewriteSceneId,
                           rewriteUsesSelection: rewriteUsesSelection,
                           rewriteTurns: rewriteTurns.map { .init(role: $0.role, content: $0.content, checked: $0.checked) },
                           whatIfScenario: whatIfScenario, genre: genre)
    }

    /// What the file had. A run marked as running then never came: it is said in its tool.
    public func restore(_ snapshot: ToolMemorySnapshot) {
        let callback = onChange
        onChange = nil
        defer { onChange = callback }
        for (key, json) in snapshot.results where saved[key] == nil { saved[key] = json }
        interrupted.formUnion(snapshot.interrupted)
        // A run with its id is asked for on the server (it counts as running meanwhile, so a
        // second press runs nothing); one without (a file from before run ids) never came.
        for key in snapshot.running where !running.contains(key) {
            if let marker = snapshot.runs[key] {
                awaitingServer[key] = marker
                markers[key] = marker
                running.insert(key)
            } else {
                interrupted.insert(key)
            }
        }
        for key in interrupted {
            let tool = Self.tool(forRun: key)
            errors[tool] = Self.interruptedMessage
            interruptionShown.insert(tool)
        }
        if rewritten == nil { rewritten = snapshot.rewritten }
        if rewrittenSelection == nil { rewrittenSelection = snapshot.rewrittenSelection }
        if rewriteSceneId == nil { rewriteSceneId = snapshot.rewriteSceneId }
        if !rewriteUsesSelection { rewriteUsesSelection = snapshot.rewriteUsesSelection }
        if rewriteTurns.isEmpty {
            rewriteTurns = snapshot.rewriteTurns.map { RewriteChatTurn(role: $0.role, content: $0.content, checked: $0.checked) }
        }
        if whatIfScenario.isEmpty { whatIfScenario = snapshot.whatIfScenario }
        if genre.isEmpty { genre = snapshot.genre }
    }

    /// What the server said of a run that was on its way when Flimmer last ended.
    /// `drafts`/`scriptId`: the rewrite chat's field, emptied when it still reads as the question
    /// that was sent (as after a send that came).
    public func settle(_ key: String, _ outcome: ToolRunOutcome, drafts: DraftBook? = nil, scriptId: String? = nil) {
        guard let marker = awaitingServer[key] else { return }
        let tool = Self.tool(forRun: key)
        switch outcome {
        case .running:
            return                                          // still on its way on the server: asked again later
        case .done(let body):
            let data = body["data"] ?? .null
            switch key {
            case "rewrite":
                let text = data["rewritten"]?.stringValue
                results[key] = text
                if let text { saved[key] = .string(text) }
                rewritten = text
            case "rewriteChat":
                if let reply = RewriteChatTurn.reply(fromServer: data) {
                    var turns = rewriteTurns
                    if let question = marker.message { turns.append(RewriteChatTurn(role: .user, content: question)) }
                    turns.append(reply)
                    rewriteTurns = turns
                    if let question = marker.message, let scriptId,
                       let drafts, drafts[.rewriteChat(scriptId: scriptId)].trimmingCharacters(in: .whitespacesAndNewlines) == question {
                        drafts[.rewriteChat(scriptId: scriptId)] = ""
                    }
                }
            default:
                results[key] = nil
                saved[key] = data
            }
        case .failed(let message):
            errors[tool] = message
        case .unknown:
            interrupted.insert(key)
            errors[tool] = Self.interruptedMessage
            interruptionShown.insert(tool)
        }
        awaitingServer[key] = nil
        markers[key] = nil
        running.remove(key)
        onChange?()
    }

    /// Ta bort at sign-out: everything goes (a run still on its way lands in nothing).
    public func removeAll() {
        let callback = onChange
        onChange = nil
        defer { onChange = callback }
        generation += 1
        results = [:]
        saved = [:]
        for key in awaitingServer.keys { running.remove(key); markers[key] = nil }
        awaitingServer = [:]
        interrupted = []
        interruptionShown = []
        errors = [:]
        rewritten = nil
        rewrittenSelection = nil
        rewriteSceneId = nil
        rewriteUsesSelection = false
        rewriteTurns = []
        whatIfScenario = ""
        genre = ""
    }
}

/// One script's tool memory as the file has it.
public struct ToolMemorySnapshot: Codable, Sendable, Equatable {
    public struct Turn: Codable, Sendable, Equatable {
        public var role: RewriteChatTurn.Role
        public var content: String
        public var checked: AnswerChecked?
    }
    /// By run key ("overview", "arcs", "rewrite", …): the server's JSON.
    public var results: [String: JSONValue] = [:]
    public var running: [String] = []
    public var interrupted: [String] = []
    /// The id of each run on its way, by run key. Empty in a file from before.
    public var runs: [String: ToolRunMarker] = [:]
    public var rewritten: String?
    public var rewrittenSelection: ScreenplaySelection?
    public var rewriteSceneId: Int?
    public var rewriteUsesSelection = false
    public var rewriteTurns: [Turn] = []
    public var whatIfScenario = ""
    public var genre = ""

    public init(results: [String: JSONValue] = [:], running: [String] = [], interrupted: [String] = [], runs: [String: ToolRunMarker] = [:], rewritten: String? = nil,
                rewrittenSelection: ScreenplaySelection? = nil, rewriteSceneId: Int? = nil, rewriteUsesSelection: Bool = false,
                rewriteTurns: [Turn] = [], whatIfScenario: String = "", genre: String = "") {
        self.results = results; self.running = running; self.interrupted = interrupted; self.runs = runs; self.rewritten = rewritten
        self.rewrittenSelection = rewrittenSelection; self.rewriteSceneId = rewriteSceneId
        self.rewriteUsesSelection = rewriteUsesSelection; self.rewriteTurns = rewriteTurns
        self.whatIfScenario = whatIfScenario; self.genre = genre
    }

    enum CodingKeys: String, CodingKey {
        case results, running, interrupted, runs, rewritten, rewrittenSelection, rewriteSceneId, rewriteUsesSelection, rewriteTurns, whatIfScenario, genre
    }

    /// A field a later version does not write reads as empty.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = try c.decodeIfPresent([String: JSONValue].self, forKey: .results) ?? [:]
        running = try c.decodeIfPresent([String].self, forKey: .running) ?? []
        interrupted = try c.decodeIfPresent([String].self, forKey: .interrupted) ?? []
        runs = (try? c.decodeIfPresent([String: ToolRunMarker].self, forKey: .runs)) ?? [:]
        rewritten = try c.decodeIfPresent(String.self, forKey: .rewritten)
        rewrittenSelection = try c.decodeIfPresent(ScreenplaySelection.self, forKey: .rewrittenSelection)
        rewriteSceneId = try c.decodeIfPresent(Int.self, forKey: .rewriteSceneId)
        rewriteUsesSelection = try c.decodeIfPresent(Bool.self, forKey: .rewriteUsesSelection) ?? false
        rewriteTurns = try c.decodeIfPresent([Turn].self, forKey: .rewriteTurns) ?? []
        whatIfScenario = try c.decodeIfPresent(String.self, forKey: .whatIfScenario) ?? ""
        genre = try c.decodeIfPresent(String.self, forKey: .genre) ?? ""
    }

    /// Nothing worth a file: no result, no run, no conversation and no written text. (A chosen
    /// scene or passage without a suggestion is not.)
    public var isEmpty: Bool {
        results.isEmpty && running.isEmpty && interrupted.isEmpty && rewritten == nil && rewriteTurns.isEmpty
            && whatIfScenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The project window's shelf of tool memories, one per script (`ProjectSession.toolShelf`).
@MainActor
@Observable
public final class ScreenplayToolShelf {
    /// Not observed: the views observe each memory, and asking for one while a view is drawn
    /// must not count as a change.
    @ObservationIgnored private var memories: [String: ScreenplayToolMemory] = [:]
    @ObservationIgnored private var recovering = false
    /// Something in one of the memories changed.
    @ObservationIgnored public var onChange: (@MainActor () -> Void)? {
        didSet { for memory in memories.values { memory.onChange = onChange } }
    }

    public init() {}

    /// The same object for the same script, for as long as the shelf lives.
    public func memory(for scriptId: String) -> ScreenplayToolMemory {
        if let memory = memories[scriptId] { return memory }
        let memory = ScreenplayToolMemory()
        memory.onChange = onChange
        memories[scriptId] = memory
        return memory
    }

    /// The memories with something in them, by script.
    public var snapshot: [String: ToolMemorySnapshot] {
        memories.compactMapValues { memory in
            let snapshot = memory.snapshot
            return snapshot.isEmpty ? nil : snapshot
        }
    }

    public func restore(_ snapshots: [String: ToolMemorySnapshot]) {
        for (scriptId, snapshot) in snapshots { memory(for: scriptId).restore(snapshot) }
    }

    /// The runs of every script that were on their way when Flimmer last ended.
    public var awaitingServer: [(scriptId: String, key: String, marker: ToolRunMarker)] {
        memories.sorted { $0.key < $1.key }.flatMap { scriptId, memory in
            memory.awaitingServer.sorted { $0.key < $1.key }.map { (scriptId: scriptId, key: $0.key, marker: $0.value) }
        }
    }

    /// When the project opens: asks the server for the runs that were on their way when
    /// Flimmer last ended, all at once, and settles each (`ScreenplayToolMemory.settle`). A run
    /// still on its way on the server is asked for again after each of `schedule`'s waits; one
    /// still not settled after the last (or a server that cannot be reached all that time) never
    /// came. A server that does not keep runs knows none of them.
    public func recoverRuns(api: APIClient, projectId: String, drafts: DraftBook? = nil,
                            schedule: [Duration] = [.seconds(5), .seconds(10), .seconds(20), .seconds(30), .seconds(60), .seconds(120)]) async {
        // Once at a time: a second window of the same project shares this shelf.
        guard !recovering else { return }
        recovering = true
        defer { recovering = false }
        var waits = schedule[...]
        while true {
            let pending = awaitingServer
            guard !pending.isEmpty else { return }
            if let outcomes = await api.toolRunOutcomes(projectId: projectId, ids: pending.map { $0.marker.clientRunId }) {
                for run in pending {
                    if let outcome = outcomes[run.marker.clientRunId] {
                        memory(for: run.scriptId).settle(run.key, outcome, drafts: drafts, scriptId: run.scriptId)
                    }
                }
            }
            guard let wait = waits.popFirst() else {
                for run in awaitingServer { memory(for: run.scriptId).settle(run.key, .unknown) }
                return
            }
            try? await Task.sleep(for: wait)
        }
    }

    /// Ta bort at sign-out.
    public func removeAll() { for memory in memories.values { memory.removeAll() } }
}

/// A run on its way, as the project's file keeps it: its id, and for a conversation's
/// turn what the user wrote.
public struct ToolRunMarker: Codable, Sendable, Equatable {
    public var clientRunId: String
    public var message: String?
    public init(clientRunId: String, message: String? = nil) { self.clientRunId = clientRunId; self.message = message }
}

/// What the server says of a run (`GET …/screenplay/tool-runs`).
public enum ToolRunOutcome: Sendable, Equatable {
    /// The route's JSON answer, as it would have been sent (`{ "data": … }`).
    case done(JSONValue)
    /// Its error, in the app's words.
    case failed(String)
    /// Still on its way on the server.
    case running
    /// The server does not know it (an older server, or a run that never reached it).
    case unknown
}
