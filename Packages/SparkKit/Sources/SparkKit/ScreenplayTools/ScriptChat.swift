import Foundation

// MARK: - Models

/// One persisted message of the AI Script Writer thread (private per user + project).
public struct ScriptChatMessage: Decodable, Sendable, Identifiable, Hashable {
    public enum Role: String, Decodable, Sendable { case user, assistant, tool, system }
    public var id: String
    public var role: Role
    public var content: String
    public var toolName: String?
    /// Names of the tools an assistant message called (from `toolCalls[].function.name`).
    public var toolCallNames: [String]
    public var timestamp: Date
    /// On the answer that ended a turn: what the turn's tools changed in the project. Nil when
    /// the server sent no list (an older server, or a turn that changed nothing).
    public var changes: [ScriptChatChange]?
    /// Deletions the model asked for in that turn and did not get (the chat deletes nothing).
    public var refused: [ScriptChatRefusal]
    /// The row stands for a turn that failed or was cancelled after it had changed something:
    /// its answer never came, and `changes` is what it had done by then.
    public var interrupted: Bool
    /// Changes the model made that the user's message did not ask for: not made, held as
    /// proposals with "Gör det" / "Låt bli" (server: services/text/asked.ts).
    public var proposals: [ScriptChatProposal]
    /// What Flimmer's checks held back of the answer (figures it could not find, claims of
    /// something not done, or the whole summary when nothing planned was done).
    public var checked: AnswerChecked?

    enum CodingKeys: String, CodingKey { case id, role, content, toolCalls, toolName, timestamp, changes, refused, interrupted, proposals, withheld, summaryWithheld }

    public init(id: String, role: Role, content: String, toolName: String? = nil, toolCallNames: [String] = [], timestamp: Date = .now,
                changes: [ScriptChatChange]? = nil, refused: [ScriptChatRefusal] = [], interrupted: Bool = false,
                proposals: [ScriptChatProposal] = [], checked: AnswerChecked? = nil) {
        self.interrupted = interrupted
        self.proposals = proposals
        self.checked = checked
        self.id = id
        self.role = role
        self.content = content
        self.toolName = toolName
        self.toolCallNames = toolCallNames
        self.timestamp = timestamp
        self.changes = changes
        self.refused = refused
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = (try? c.decode(Role.self, forKey: .role)) ?? .assistant
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        let calls = try c.decodeIfPresent([JSONValue].self, forKey: .toolCalls) ?? []
        toolCallNames = calls.compactMap { $0["function"]?["name"]?.stringValue }
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? .distantPast
        // A list this app cannot read must not hide the message: it is then shown without one.
        changes = (try? c.decodeIfPresent(LossyList<ScriptChatChange>.self, forKey: .changes))?.items
        refused = (try? c.decodeIfPresent(LossyList<ScriptChatRefusal>.self, forKey: .refused))?.items ?? []
        interrupted = (try? c.decodeIfPresent(Bool.self, forKey: .interrupted)) ?? false
        proposals = (try? c.decodeIfPresent(LossyList<ScriptChatProposal>.self, forKey: .proposals))?.items ?? []
        checked = AnswerChecked.decoded(withheld: try? c.decodeIfPresent(WithheldCounts.self, forKey: .withheld),
                                        summaryWithheld: (try? c.decodeIfPresent(Bool.self, forKey: .summaryWithheld)) ?? false)
    }
}

/// `{numbers, claims}` as the server sends `withheld`.
struct WithheldCounts: Decodable, Sendable { var numbers: Int?; var claims: Int? }

extension AnswerChecked {
    /// What the server said it held back, or nil when nothing was.
    static func decoded(withheld: WithheldCounts?, summaryWithheld: Bool) -> AnswerChecked? {
        let checked = AnswerChecked(numbers: withheld?.numbers ?? 0, claims: withheld?.claims ?? 0, summaryWithheld: summaryWithheld)
        return checked.isEmpty ? nil : checked
    }
}

/// A change the AI writer made that the user's message did not ask for: not made. "Gör det"
/// makes it (`decideScriptChatProposal(… apply: true)`), "Låt bli" puts it away.
public struct ScriptChatProposal: Decodable, Sendable, Hashable, Identifiable {
    public enum State: String, Decodable, Sendable { case pending, applied, dismissed }
    public var id: String
    public var tool: String
    public var kind: String
    /// What it names (a name, a heading, the start of a text): the model's own words.
    public var title: String
    public var state: State

    public init(id: String, tool: String, kind: String, title: String, state: State) {
        self.id = id; self.tool = tool; self.kind = kind; self.title = title; self.state = state
    }

    /// "Ändra scen: Takterrassen" as the list under the answer says it.
    public var line: String {
        let what = ScriptChatTranscript.toolTitle(tool)
        return title.isEmpty ? what : "\(what): \(title)"
    }
}

/// A list whose unreadable elements are skipped instead of failing the whole list.
struct LossyList<Element: Decodable & Sendable>: Decodable, Sendable {
    var items: [Element] = []

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        while !list.isAtEnd {
            if let item = try? list.decode(Element.self) { items.append(item) } else { _ = try? list.decode(JSONValue.self) }
        }
    }
}

/// One change the AI writer's tools made in the project during a turn. The server sends the
/// list with the answer (`changes` in the reply, in the stream's `done`, and in the history),
/// and each change as it is made (the stream's `change`).
public struct ScriptChatChange: Decodable, Sendable, Hashable {
    /// The tool that made it (`create_shot`, `update_screenplay`, …).
    public var tool: String
    /// `created` or `updated` (a server may add more: shown by its own word then).
    public var action: String
    /// `story`, `scene`, `shot`, `screenplay` or `revision`.
    public var kind: String
    public var id: String
    /// The object's name after the change.
    public var name: String
    /// For an update: the fields that were written (`name`, `dialogue`, `content`, …).
    public var fields: [String]
    /// For a screenplay whose text was replaced: the version the server saved of the text as it
    /// was before (listed under Versioner, where it can be restored). Nil when the server kept
    /// none: an older server, or there was no earlier text.
    public var previous: Previous?

    /// A saved version of a screenplay's earlier text.
    public struct Previous: Decodable, Sendable, Hashable {
        public var versionId: String
        public var label: String

        public init(versionId: String, label: String) {
            self.versionId = versionId
            self.label = label
        }
    }

    enum CodingKeys: String, CodingKey { case tool, action, kind, id, name, fields, previous }

    public init(tool: String, action: String, kind: String, id: String, name: String, fields: [String] = [], previous: Previous? = nil) {
        self.previous = previous
        self.tool = tool
        self.action = action
        self.kind = kind
        self.id = id
        self.name = name
        self.fields = fields
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decodeIfPresent(String.self, forKey: .tool) ?? ""
        action = try c.decode(String.self, forKey: .action)
        kind = try c.decode(String.self, forKey: .kind)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        fields = try c.decodeIfPresent([String].self, forKey: .fields) ?? []
        // Something else than `{versionId, label}` is not a kept version: nothing is claimed then.
        previous = try? c.decodeIfPresent(Previous.self, forKey: .previous)
    }

    /// One line for the user: "Skapade scenen ”Fyren”", "Ändrade shoten ”Kajen” (replik, längd)".
    /// A replaced screenplay text says where the earlier text is, when the server kept it:
    /// "Ändrade manuset ”Manus” (text). Den tidigare texten finns kvar under Versioner: ”Före AI-skribentens ändring 2026-11-16 14:05”".
    public var line: String {
        guard let previous else { return change }
        let label = previous.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? L("scriptChat.change.previous", change) : L("scriptChat.change.previous.named", change, label)
    }

    /// The change itself, without where the earlier text went.
    var change: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = trimmed.isEmpty ? Self.kindName(kind) : Self.kindName(kind, named: trimmed)
        let said = switch action {
        case "created": L("scriptChat.change.created", named)
        case "updated": L("scriptChat.change.updated", named)
        // What a newer server may send is shown by its own words, never dropped.
        default: L("scriptChat.change.other", String(action.prefix(1)).uppercased() + String(action.dropFirst()), named)
        }
        let changed = fields.map(Self.fieldName)
        return changed.isEmpty ? said : L("scriptChat.change.fields", said, Localization.list(changed))
    }

    /// "scenen" or "scenen ”Fyren”": the object a change line is about, in the app's language
    /// (a kind the app does not know is named by the server's word).
    static func kindName(_ kind: String, named name: String? = nil) -> String {
        switch (kind, name) {
        case ("story", nil): L("scriptChat.kind.story")
        case ("story", let n?): L("scriptChat.kind.story.named", n)
        case ("scene", nil): L("scriptChat.kind.scene")
        case ("scene", let n?): L("scriptChat.kind.scene.named", n)
        case ("shot", nil): L("scriptChat.kind.shot")
        case ("shot", let n?): L("scriptChat.kind.shot.named", n)
        case ("screenplay", nil): L("scriptChat.kind.screenplay")
        case ("screenplay", let n?): L("scriptChat.kind.screenplay.named", n)
        case ("revision", nil): L("scriptChat.kind.revision")
        case ("revision", let n?): L("scriptChat.kind.revision.named", n)
        case (_, nil): kind
        case (_, let n?): L("scriptChat.kind.other.named", kind, n)
        }
    }

    /// A changed field's name; one the app does not know is the server's word.
    static func fieldName(_ field: String) -> String {
        switch field {
        case "name": L("scriptChat.field.name")
        case "description": L("scriptChat.field.description")
        case "dialogue": L("scriptChat.field.dialogue")
        case "duration": L("scriptChat.field.duration")
        case "shotType": L("scriptChat.field.shotType")
        case "cameraMovement": L("scriptChat.field.cameraMovement")
        case "intExt": L("scriptChat.field.intExt")
        case "timeOfDay": L("scriptChat.field.timeOfDay")
        case "content": L("scriptChat.field.content")
        case "storyId": L("scriptChat.field.storyId")
        default: field
        }
    }
}

/// A deletion the model asked for and did not get: the AI writer deletes nothing.
public struct ScriptChatRefusal: Decodable, Sendable, Hashable {
    public var tool: String
    public var kind: String
    public var id: String
    /// The object's name when the id was one of the project's.
    public var name: String?

    public init(tool: String, kind: String, id: String = "", name: String? = nil) {
        self.tool = tool
        self.kind = kind
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey { case tool, kind, id, name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decode(String.self, forKey: .tool)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
}

/// How a turn's changes are shown under its answer.
public enum ScriptChatChangeList {
    /// The heading over the lines.
    public static var heading: String { L("scriptChat.changes.heading") }
    /// The heading when the answer never arrived (cancelled or failed) but changes were made.
    public static var unfinishedHeading: String { L("scriptChat.changes.unfinishedHeading") }

    /// One line per change, in the order they were made.
    public static func lines(_ changes: [ScriptChatChange]) -> [String] { changes.map(\.line) }

    /// The heading over an answer's list: an interrupted turn's says that the answer never came.
    public static func heading(interrupted: Bool) -> String { interrupted ? unfinishedHeading : heading }

    /// The changes of the turn that just ended without its answer, to keep in view from memory.
    /// Empty when the history already shows them: on the answer that ended the turn
    /// (`finished`), or on the row the server stored for the interrupted turn. That row is
    /// stored after the server notices that the app has gone, so right after a cancel it may
    /// not be there yet: then the list in memory is shown, and never both.
    public static func unfinished(_ streamed: [ScriptChatChange], finished: Bool, history: [ScriptChatMessage]?) -> [ScriptChatChange] {
        guard let history else { return streamed }
        if finished, history.last(where: { $0.role == .assistant })?.changes != nil { return [] }
        if let last = history.last, last.role == .assistant, last.interrupted, last.changes != nil { return [] }
        return streamed
    }

    /// The whole list as one sentence for VoiceOver: "Ändrade: 2 ändringar. Skapade scenen ”Fyren”. …"
    public static func spoken(_ changes: [ScriptChatChange], heading: String = heading) -> String {
        guard !changes.isEmpty else { return "" }
        return "\(heading) \(L("scriptChat.changes.count", count: changes.count)). " + lines(changes).map { $0 + "." }.joined(separator: " ")
    }
}

/// The chat as it is shown: user and assistant bubbles, with each turn's tool calls and
/// changes folded into the answer that ended it.
public enum ScriptChatTranscript {
    public struct Item: Identifiable, Sendable, Equatable {
        public let id: String
        public var role: ScriptChatMessage.Role
        public var text: String
        /// Names of the tools the turn called.
        public var tools: [String]
        /// What the turn changed (empty when nothing, or when the server sent no list).
        public var changes: [ScriptChatChange]
        /// The delete tools that were refused in the turn.
        public var refusedTools: Set<String>
        /// The turn ended without its answer (failed or cancelled): `changes` is what it had
        /// done by then, shown as "Ändrade innan svaret avbröts:".
        public var interrupted: Bool
        /// The turn's changes that were not asked for, as proposals.
        public var proposals: [ScriptChatProposal]
        /// What the checks held back of the answer.
        public var checked: AnswerChecked?

        public init(id: String, role: ScriptChatMessage.Role, text: String, tools: [String] = [],
                    changes: [ScriptChatChange] = [], refusedTools: Set<String> = [], interrupted: Bool = false,
                    proposals: [ScriptChatProposal] = [], checked: AnswerChecked? = nil) {
            self.interrupted = interrupted
            self.proposals = proposals
            self.checked = checked
            self.id = id
            self.role = role
            self.text = text
            self.tools = tools
            self.changes = changes
            self.refusedTools = refusedTools
        }
    }

    public static func items(_ messages: [ScriptChatMessage]) -> [Item] {
        var out: [Item] = []
        var pending: [String] = []
        for m in messages {
            switch m.role {
            case .user:
                if !pending.isEmpty { out.append(Item(id: "tools-\(m.id)", role: .assistant, text: "", tools: pending)); pending = [] }
                out.append(Item(id: m.id, role: .user, text: m.content))
            case .assistant:
                pending += m.toolCallNames
                let changes = m.changes ?? []
                if !m.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !changes.isEmpty || !m.proposals.isEmpty || m.checked != nil {
                    // An interrupted turn has no answer: the server's placeholder text ("Svaret
                    // avbröts …") is what the list's heading already says, so it is shown only
                    // when there is no list to put the heading over.
                    let text = m.interrupted && !changes.isEmpty ? "" : m.content
                    // The tools of an interrupted turn are not in the history; its changes name them.
                    let tools = m.interrupted && pending.isEmpty ? changes.map(\.tool) + m.refused.map(\.tool) : pending
                    out.append(Item(id: m.id, role: .assistant, text: text, tools: tools, changes: changes,
                                    refusedTools: Set(m.refused.map(\.tool)), interrupted: m.interrupted,
                                    proposals: m.proposals, checked: m.checked))
                    pending = []
                }
            case .tool, .system:
                break
            }
        }
        if !pending.isEmpty { out.append(Item(id: "tools-end", role: .assistant, text: "", tools: pending)) }
        return out
    }

    /// What a tool did, in a few words. `refused`: the delete tools that were refused in the
    /// turn. `running`: the turn is still going, so what a delete tool led to is not known yet.
    public static func toolTitle(_ name: String, refused: Set<String> = [], running: Bool = false) -> String {
        switch name {
        case "delete_story", "delete_scene", "delete_shot":
            let what = String(name.dropFirst("delete_".count))
            // An older server's delete tools did delete; this app cannot tell before the answer.
            let outcome = refused.contains(name) ? "refused" : running ? "asked" : "deleted"
            return switch (outcome, what) {
            case ("refused", "story"): L("scriptChat.tool.refused.story")
            case ("refused", "scene"): L("scriptChat.tool.refused.scene")
            case ("refused", _): L("scriptChat.tool.refused.shot")
            case ("asked", "story"): L("scriptChat.tool.asked.story")
            case ("asked", "scene"): L("scriptChat.tool.asked.scene")
            case ("asked", _): L("scriptChat.tool.asked.shot")
            case (_, "story"): L("scriptChat.tool.deleted.story")
            case (_, "scene"): L("scriptChat.tool.deleted.scene")
            default: L("scriptChat.tool.deleted.shot")
            }
        case "create_story": return L("scriptChat.tool.createStory")
        case "update_story": return L("scriptChat.tool.updateStory")
        case "create_scene": return L("scriptChat.tool.createScene")
        case "update_scene": return L("scriptChat.tool.updateScene")
        case "create_shot": return L("scriptChat.tool.createShot")
        case "update_shot": return L("scriptChat.tool.updateShot")
        case "create_screenplay": return L("scriptChat.tool.createScreenplay")
        case "update_screenplay": return L("scriptChat.tool.updateScreenplay")
        case "assemble_screenplay": return L("scriptChat.tool.assembleScreenplay")
        case "create_revision": return L("scriptChat.tool.createRevision")
        case "get_structure": return L("scriptChat.tool.getStructure")
        case "get_shot": return L("scriptChat.tool.getShot")
        case "list_screenplays": return L("scriptChat.tool.listScreenplays")
        case "get_screenplay": return L("scriptChat.tool.getScreenplay")
        case "list_attachments": return L("scriptChat.tool.listAttachments")
        case "read_attachment": return L("scriptChat.tool.readAttachment")
        default: return name
        }
    }

    /// "skapade shot ×3, ändrade scen".
    public static func toolSummary(_ names: [String], refused: Set<String> = [], running: Bool = false) -> String {
        var order: [String] = [], counts: [String: Int] = [:]
        for n in names {
            if counts[n] == nil { order.append(n) }
            counts[n, default: 0] += 1
        }
        return order.map { n in
            let title = toolTitle(n, refused: refused, running: running)
            return counts[n]! > 1 ? L("scriptChat.tool.times", title, Localization.number(Double(counts[n]!))) : title
        }.joined(separator: ", ")
    }
}

public struct ScriptChatAttachment: Decodable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Decodable, Sendable { case text, pdf, docx, rtf, image }
    public var id: String
    public var name: String
    public var kind: Kind
    public var mimeType: String
    public var sizeBytes: Int
    public var createdAt: Date
}

/// The project tree the assistant edits through its tools.
public struct StructureStory: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
    public var scenes: [StructureScene]
}

public struct StructureScene: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
    public var intExt: String?
    public var timeOfDay: String?
    public var shots: [StructureShot]
}

public struct StructureShot: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var description: String?
    public var shotType: String?
    public var duration: Double?
}

// MARK: - Server-sent events

/// One SSE frame.
public struct SSEMessage: Sendable, Equatable {
    public var event: String
    public var data: String

    public init(event: String, data: String) {
        self.event = event
        self.data = data
    }
}

/// Incremental `text/event-stream` parser. Feed raw bytes as they arrive (any chunking,
/// including split UTF-8 sequences and `\r\n`), get complete frames back.
public struct SSEParser: Sendable {
    private var buffer: [UInt8] = []
    private var event = ""
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> [SSEMessage] {
        var out: [SSEMessage] = []
        for byte in bytes {
            if byte == 0x0A {
                if buffer.last == 0x0D { buffer.removeLast() }
                if let m = line(String(decoding: buffer, as: UTF8.self)) { out.append(m) }
                buffer.removeAll(keepingCapacity: true)
            } else {
                buffer.append(byte)
            }
        }
        return out
    }

    /// Call at end of stream: dispatches a trailing frame that lacked its blank line.
    public mutating func finish() -> SSEMessage? {
        if !buffer.isEmpty {
            let pending = String(decoding: buffer, as: UTF8.self)
            buffer.removeAll()
            if let m = line(pending) { return m }
        }
        return dispatch()
    }

    /// Handles one line (without its newline).
    public mutating func line(_ line: String) -> SSEMessage? {
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil }
        let field: Substring, value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            var v = line[line.index(after: colon)...]
            if v.hasPrefix(" ") { v = v.dropFirst() }
            value = v
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": event = String(value)
        case "data": dataLines.append(String(value))
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> SSEMessage? {
        defer { event = ""; dataLines = [] }
        guard !dataLines.isEmpty else { return nil }
        return SSEMessage(event: event.isEmpty ? "message" : event, data: dataLines.joined(separator: "\n"))
    }
}

/// Events of `POST /script-chat/message/stream`.
public enum ScriptChatEvent: Sendable, Equatable {
    /// Text delta; concatenate.
    case token(String)
    /// Tools that just ran (a good moment to refetch the structure).
    case toolProgress([String])
    /// A tool changed something in the project, just now.
    case change(ScriptChatChange)
    /// Everything is persisted; refetch the history. `changes` is everything the turn changed
    /// (nil from an older server, which sends no list); `refused` the deletions it was refused.
    case done(toolCallCount: Int, changes: [ScriptChatChange]? = nil, refused: [ScriptChatRefusal] = [])
    /// Failure after the stream started.
    case error(String)

    public init?(_ message: SSEMessage) {
        let json = (try? JSONDecoder().decode(JSONValue.self, from: Data(message.data.utf8))) ?? .null
        switch message.event {
        case "token": self = .token(json["content"]?.stringValue ?? "")
        case "tool_progress":
            if case .array(let names)? = json["tools"] { self = .toolProgress(names.compactMap(\.stringValue)) } else { self = .toolProgress([]) }
        case "change":
            guard let change = try? JSONDecoder().decode(ScriptChatChange.self, from: Data(message.data.utf8)) else { return nil }
            self = .change(change)
        case "done":
            struct Done: Decodable { var changes: LossyList<ScriptChatChange>?; var refused: LossyList<ScriptChatRefusal>? }
            let lists = try? JSONDecoder().decode(Done.self, from: Data(message.data.utf8))
            self = .done(toolCallCount: Int(json["toolCallCount"]?.doubleValue ?? 0), changes: lists?.changes?.items, refused: lists?.refused?.items ?? [])
        case "error": self = .error(json["message"]?.stringValue ?? L("scriptChat.unknownError"))
        default: return nil
        }
    }
}

// MARK: - API

public extension APIClient {
    /// File types `POST /script-chat/attachments` accepts (images cost one vision call each).
    static let scriptChatAttachmentTypes: [String: String] = [
        "txt": "text/plain", "md": "text/markdown", "markdown": "text/markdown",
        "pdf": "application/pdf", "rtf": "application/rtf",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif",
    ]
    static let scriptChatAttachmentMaxBytes = 20 << 20

    func scriptChatHistory(projectId: String) async throws -> [ScriptChatMessage] {
        try await get("/api/projects/\(projectId)/script-chat/history")
    }

    /// Clears the caller's own thread.
    func clearScriptChatHistory(projectId: String) async throws {
        try await delete("/api/projects/\(projectId)/script-chat/history")
    }

    func scriptChatStructure(projectId: String) async throws -> [StructureStory] {
        try await get("/api/projects/\(projectId)/script-chat/structure")
    }

    func scriptChatAttachments(projectId: String) async throws -> [ScriptChatAttachment] {
        try await get("/api/projects/\(projectId)/script-chat/attachments")
    }

    /// Text/PDF/DOCX/RTF are free (text extraction); **images are paid** (one vision call).
    func uploadScriptChatAttachment(projectId: String, file: URL) async throws -> ScriptChatAttachment {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.scriptChatAttachmentMaxBytes else { throw ScreenplayToolError.fileTooLarge(file.lastPathComponent, maxMB: 20) }
        guard Self.scriptChatAttachmentTypes[file.pathExtension.lowercased()] != nil else {
            throw ScreenplayToolError.unsupportedFile(file.lastPathComponent, allowed: "TXT, MD, PDF, DOCX, RTF, PNG, JPEG, WebP, GIF")
        }
        return try await uploadMultipart(path: "/api/projects/\(projectId)/script-chat/attachments", fileField: "file",
                                         files: [file], fields: [:], allowedTypes: Self.scriptChatAttachmentTypes)
    }

    func deleteScriptChatAttachment(projectId: String, id: String) async throws {
        try await delete("/api/projects/\(projectId)/script-chat/attachments/\(id)")
    }

    struct ScriptChatReply: Decodable, Sendable {
        public var message: String
        public var toolCallCount: Int
        /// What the turn changed (nil from an older server).
        public var changes: [ScriptChatChange]?
        public var refused: [ScriptChatRefusal]?
    }

    /// **Paid** (LLM tool loop): non-streaming variant.
    func sendScriptChatMessage(projectId: String, message: String, imageIds: [String] = [], facts: AssistantFacts? = nil) async throws -> ScriptChatReply {
        try await post("/api/projects/\(projectId)/script-chat/message", ScriptChatBody(message: message, imageIds: imageIds.isEmpty ? nil : imageIds, facts: facts))
    }

    struct ProposalDecision: Decodable, Sendable {
        public var proposal: ScriptChatProposal
        public var changes: [ScriptChatChange]
    }

    /// "Gör det" (`apply: true`: the change is made now, and what it changed comes back) or
    /// "Låt bli" (nothing changes). Free: no model is asked. Answered once (then `proposal_settled`).
    func decideScriptChatProposal(projectId: String, proposalId: String, apply: Bool) async throws -> ProposalDecision {
        struct Body: Encodable { let decision: String }
        return try await post("/api/projects/\(projectId)/script-chat/proposals/\(proposalId)", Body(decision: apply ? "apply" : "dismiss"))
    }

    /// The request `streamScriptChatMessage` sends (exposed for tests).
    nonisolated func scriptChatStreamRequest(projectId: String, message: String, imageIds: [String], token: String, facts: AssistantFacts? = nil) throws -> URLRequest {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path = "/api/projects/\(projectId)/script-chat/message/stream"
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try Self.encoder.encode(ScriptChatBody(message: message, imageIds: imageIds.isEmpty ? nil : imageIds, facts: facts))
        return request
    }

    /// **Paid** (LLM tool loop): sends a message and streams the reply as it is generated.
    ///
    /// Cancelling the stream (or the consuming task) closes the connection; the server then
    /// drops the turn's assistant/tool messages, but tool edits to the project stay (each was
    /// reported by a `.change` before the connection closed).
    /// `session` is the URLSession to stream on (tests pass a stubbed one).
    nonisolated func streamScriptChatMessage(projectId: String, message: String, imageIds: [String] = [], facts: AssistantFacts? = nil,
                                             session: URLSession? = nil) -> AsyncThrowingStream<ScriptChatEvent, Error> {
        let session = session ?? secretSession
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var token = try await self.freshAccessToken()
                    var attempt = 0
                    while true {
                        let request = try self.scriptChatStreamRequest(projectId: projectId, message: message, imageIds: imageIds, token: token, facts: facts)
                        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
                        do { (bytes, response) = try await session.bytes(for: request) } catch {
                            throw APIError.transport(error.localizedDescription)
                        }
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if status == 401, attempt == 0 {
                            attempt += 1
                            token = try await self.freshAccessToken(forceRefresh: true)
                            continue
                        }
                        guard (200..<300).contains(status) else {
                            var body = Data()
                            for try await byte in bytes { body.append(byte) }
                            if status == 401 { throw APIError.unauthorized }
                            if let refused = Self.refusedRedirect(response) { throw refused }
                            let json = try? JSONDecoder().decode(JSONValue.self, from: body)
                            throw APIError.server(status: status, message: json?["error"]?.stringValue
                                                  ?? HTTPURLResponse.localizedString(forStatusCode: status))
                        }
                        var parser = SSEParser()
                        var chunk: [UInt8] = []
                        chunk.reserveCapacity(256)
                        func emit(_ messages: [SSEMessage]) {
                            for m in messages { if let e = ScriptChatEvent(m) { continuation.yield(e) } }
                        }
                        for try await byte in bytes {
                            chunk.append(byte)
                            // Dispatch per line so tokens show up immediately.
                            if byte == 0x0A { emit(parser.feed(chunk)); chunk.removeAll(keepingCapacity: true) }
                        }
                        emit(parser.feed(chunk))
                        if let last = parser.finish() { emit([last]) }
                        continuation.finish()
                        return
                    }
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct ScriptChatBody: Encodable, Sendable {
    let message: String
    let imageIds: [String]?
    /// The app's own figures (AssistantFacts): what the answer is checked against.
    var facts: AssistantFacts? = nil
}

/// Client-side checks of the screenplay tools.
public enum ScreenplayToolError: Error, LocalizedError, Equatable {
    case fileTooLarge(String, maxMB: Int)
    case unsupportedFile(String, allowed: String)
    case missingData(String)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let name, let max): L("error.scriptChat.fileTooLarge", name, "\(max)")
        case .unsupportedFile(let name, let allowed): L("error.scriptChat.unsupportedFile", name, allowed)
        case .missingData(let what): L("error.scriptChat.missingData", what)
        }
    }
}
