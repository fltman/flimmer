import Foundation

/// One parameter of an agent operation.
public struct AgentParam: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case string
        /// A non-empty string.
        case nonEmptyString
        case number
        case integer(ClosedRange<Int>)
        case boolean
        case array
        /// A list of strings.
        case strings
        /// The steps of a batch: a list of `{"op", "params"}` objects.
        case steps
        case object
        /// One of fixed strings.
        case oneOf([String])
        /// One of fixed strings, or null.
        case nullableOneOf([String])
        /// A string, or null to clear the value.
        case nullableString
        /// A calendar day `YYYY-MM-DD`, or null to clear it.
        case nullableDay
        /// A value with a closed JSON Schema of its own (nested objects): its top-level type is
        /// checked here, every field inside by the operation, before anything runs.
        case schema(JSONValue)

        /// How the type is written in `/api/v1/operations` and the guide.
        public var typeName: String {
            switch self {
            case .string, .nonEmptyString: "string"
            case .number: "number"
            case .integer(let range): "integer \(range.lowerBound)–\(range.upperBound)"
            case .boolean: "boolean"
            case .array: "array"
            case .strings: "array of strings"
            case .steps: "array of steps"
            case .object: "object"
            case .oneOf(let values): values.joined(separator: " | ")
            case .nullableOneOf(let values): (values + ["null"]).joined(separator: " | ")
            case .nullableString: "string | null"
            case .nullableDay: "\"YYYY-MM-DD\" | null"
            case .schema(let schema): schema["type"]?.stringValue ?? "value"
            }
        }
    }

    /// Where the parameter is sent. In a batch step every parameter sits flat in the step.
    public enum Location: String, Sendable, Hashable {
        case path, query, body
    }

    public var name: String
    public var kind: Kind
    public var required: Bool
    public var location: Location
    public var description: String

    public init(_ name: String, _ kind: Kind, required: Bool = false, in location: Location = .body, _ description: String) {
        self.name = name
        self.kind = kind
        self.required = required
        self.location = location
        self.description = description
    }
}

/// One operation of the local agent API. `AgentOperations.all` drives the router, the
/// `/api/v1/operations` listing, batches and the guide at `/flimmer`.
public struct AgentOperation: Sendable, Hashable, Identifiable {
    public enum Method: String, Sendable, Hashable, CaseIterable {
        case GET, POST, PUT, PATCH, DELETE
    }

    /// What must be true in the app for the operation to work (otherwise 409 `not_available`).
    public enum Requirement: String, Sendable, Hashable {
        case nothing, signedIn, openProject
    }

    /// A worked example for the guide: a concrete path, an optional JSON body and a response.
    public struct Example: Sendable, Hashable {
        public var path: String
        public var body: String?
        public var response: String

        public init(path: String, body: String? = nil, response: String) {
            self.path = path
            self.body = body
            self.response = response
        }
    }

    /// A stable dotted name (`canvas.addNote`), also the `op` of a batch step.
    public var name: String
    public var method: Method
    /// Path template with `{param}` segments, e.g. `/api/v1/canvas/nodes/{id}`.
    public var path: String
    public var summary: String
    public var params: [AgentParam]
    /// Calls a paid AI service: refused with 402 unless the request has `"allowPaid": true`.
    public var paid: Bool
    /// The change can be undone in Flimmer with ⌘Z (canvas edits).
    public var undoable: Bool
    public var requires: Requirement
    /// Operation-specific errors for the guide, besides the common ones.
    public var errors: [String]
    public var example: Example
    /// Batches may contain it (not the guide, nor a batch).
    public var batchable: Bool
    /// Text answers (the guide) instead of JSON.
    public var returnsMarkdown: Bool
    /// Starts a long-running job: answers 202 with `{"job": …}` at once; follow it with `jobs.get`.
    public var startsJob: Bool
    /// The body is a file, not JSON (an upload): streamed to disk, its parameters in the query.
    public var rawBody: Bool
    /// The status of a success when it is not 200/202 (201 for an upload that was created).
    public var successStatus: Int?

    /// `core` for the everyday operations an assistant with few tools takes first; `advanced`
    /// for the rest (the series' shared rules). Set in one place: `AgentOperations.core`.
    public enum Tier: String, Sendable, Hashable, CaseIterable {
        case core, advanced
    }

    public var tier: Tier { AgentOperations.core.contains(name) ? .core : .advanced }

    public var id: String { name }

    public init(_ name: String, _ method: Method, _ path: String, summary: String, params: [AgentParam] = [],
                paid: Bool = false, undoable: Bool = false, requires: Requirement = .nothing, errors: [String] = [],
                example: Example, batchable: Bool = true, returnsMarkdown: Bool = false, startsJob: Bool = false,
                rawBody: Bool = false, successStatus: Int? = nil) {
        self.rawBody = rawBody
        self.successStatus = successStatus
        self.name = name
        self.method = method
        self.path = path
        self.summary = summary
        self.params = params
        self.paid = paid
        self.undoable = undoable
        self.requires = requires
        self.errors = errors
        self.example = example
        self.batchable = batchable
        self.returnsMarkdown = returnsMarkdown
        self.startsJob = startsJob
    }

    public var pathSegments: [String] { AgentRouter.segments(path) }
    public func param(_ name: String) -> AgentParam? { params.first { $0.name == name } }

    /// The entry in `GET /api/v1/operations`, in the app family's shape (the series' shared rules):
    /// `params` is a JSON Schema and `call` says how to send it. Flimmer has no `/steps`
    /// endpoint, so every operation has a `call`.
    public var json: JSONValue {
        var object = baseJSON
        // A paid operation says what it costs, or that the list cannot say (the
        // series' shared rules). Flimmer's paid operations run on a model the request
        // chooses, so the list has no one price for them: `price` null, `priceKnown` false.
        // Whether THIS request's price is known is decided when it is made (`generate.queue`).
        if paid {
            object["price"] = .null
            object["priceKnown"] = .bool(false)
        }
        return .object(object)
    }

    private var baseJSON: [String: JSONValue] {
        [
            "name": .string(name),
            "description": .string(summary),
            "params": paramsSchema,
            "paid": .bool(paid),
            "undoable": .bool(undoable),
            "startsJob": .bool(startsJob),
            "tier": .string(tier.rawValue),
            "call": .object(["method": .string(method.rawValue), "path": .string(path)]),
            "requires": .string(requires.rawValue),
            "batchable": .bool(batchable),
        ]
    }

    /// The parameters as a JSON Schema object. A property sent in the path or the query has
    /// `"x-in": "path" | "query"`; without it the property goes in the JSON body. Unknown
    /// fields are refused, so `additionalProperties` is false (the series' shared rules: every schema is
    /// closed). `rationale` is on every operation: accepted, published, and without effect.
    public var paramsSchema: JSONValue {
        var properties: [String: JSONValue] = [:]
        for p in params { properties[p.name] = p.schema }
        properties[AgentParam.rationale] = rationaleSchema
        return .object([
            "type": "object",
            "properties": .object(properties),
            "required": .array(params.filter(\.required).map { .string($0.name) }),
            "additionalProperties": false,
        ])
    }
}

extension AgentOperation {
    /// `rationale` as this operation takes it: in the JSON body, or in the query of an
    /// operation that has no body (GET and DELETE). It is accepted in either place.
    public var rationaleSchema: JSONValue {
        var schema: [String: JSONValue] = ["type": "string", "description": .string(AgentParam.rationaleDescription)]
        if method == .GET || method == .DELETE || rawBody { schema["x-in"] = "query" }
        return .object(schema)
    }
}

extension AgentParam {
    /// A field every operation accepts, as an endpoint and as a batch step: why the caller
    /// makes the call. It is never an unknown parameter and it has no effect at all (it is not
    /// passed on to what performs the operation).
    public static let rationale = "rationale"
    public static let rationaleDescription = "Optional: why you make this call, in a sentence. Accepted on every operation and never acted on."

    /// This parameter's JSON Schema, with its description and, outside the body, `x-in`.
    public var schema: JSONValue {
        guard case .object(var fields) = kind.schema else { return kind.schema }
        fields["description"] = .string(description)
        if location != .body { fields["x-in"] = .string(location.rawValue) }
        return .object(fields)
    }
}

extension AgentParam.Kind {
    /// A batch's `steps`: each step is closed (`op`, `params`, `rationale`). A step's `params`
    /// is the one object that stays open in the published schema: its names are those of the
    /// operation the step names (`op`), each of which has its own closed schema in this same
    /// listing, and every step is checked against it before any step runs.
    static let stepsSchema: JSONValue = .object([
        "type": "array", "minItems": 1, "maxItems": .number(Double(AgentAPI.maxBatchSteps)),
        "items": .object([
            "type": "object",
            "properties": .object([
                "op": .object(["type": "string", "description": "An operation name from this listing (one with `batchable: true`)."]),
                "params": .object(["type": "object", "description": "That operation's parameters, path and query parameters too. Checked against the operation's own closed `params` schema before any step runs; an unknown name is 400 and nothing runs."]),
                AgentParam.rationale: .object(["type": "string", "description": .string(AgentParam.rationaleDescription)]),
            ]),
            "required": .array(["op"]),
            "additionalProperties": false,
        ]),
    ])

    /// The JSON Schema of a value of this kind (what `AgentAPI.accepts` lets through).
    public var schema: JSONValue {
        switch self {
        case .string: .object(["type": "string"])
        case .nonEmptyString: .object(["type": "string", "minLength": 1])
        case .number: .object(["type": "number"])
        case .integer(let range):
            .object(["type": "integer", "minimum": .number(Double(range.lowerBound)), "maximum": .number(Double(range.upperBound))])
        case .boolean: .object(["type": "boolean"])
        case .array: .object(["type": "array"])
        case .strings: .object(["type": "array", "items": .object(["type": "string"])])
        case .steps: Self.stepsSchema
        case .object: .object(["type": "object"])
        case .oneOf(let values): .object(["type": "string", "enum": .array(values.map(JSONValue.string))])
        case .nullableOneOf(let values):
            .object(["type": .array(["string", "null"]), "enum": .array(values.map(JSONValue.string) + [.null])])
        case .nullableString: .object(["type": .array(["string", "null"])])
        case .nullableDay: .object(["type": .array(["string", "null"]), "pattern": #"^\d{4}-\d{2}-\d{2}$"#])
        case .schema(let schema): schema
        }
    }
}

/// The registry.
public enum AgentOperations {
    /// The modes of an open project, as `POST /api/v1/mode` takes them.
    public static let modes = ["canvas", "storyboard", "shotList", "timeline", "screenplay", "production"]
    public static let shotStatuses = ShotStatus.allCases.map(\.rawValue)

    public static func named(_ name: String) -> AgentOperation? { all.first { $0.name == name } }

    /// THE AGENT API NEVER REMOVES OR RESTORES A PROJECT. The operations of `list` that would:
    /// anything that is not a read and is about a project as a whole by its name
    /// (`projects.delete`, `project.trash`, `projects.restore`, `projects.purge`…) or by its
    /// path (a DELETE under `/api/v1/projects`, or any path that ends in a project's
    /// `/trash`, `/restore` or `/delete`). Must be empty for `all`; the tests fail otherwise.
    public static func projectRemovals(in list: [AgentOperation] = all) -> [AgentOperation] {
        let verbs = ["delete", "trash", "remove", "restore", "purge", "destroy", "erase", "archive"]
        return list.filter { op in
            guard op.method != .GET else { return false }
            let name = op.name.lowercased(), path = op.path.lowercased()
            let aboutProjects = name.hasPrefix("project.") || name.hasPrefix("projects.") || name.hasPrefix("workspace.trash")
            let byName = aboutProjects && verbs.contains { name.contains($0) }
            let projectPath = path.hasPrefix("/api/v1/projects") || path.hasPrefix("/api/v1/project/") || path.hasPrefix("/api/v1/trash/projects")
            let byPath = projectPath && (op.method == .DELETE || verbs.contains { path.hasSuffix("/\($0)") })
            return byName || byPath
        }
    }

    /// The operations that exist for this run of the app: the listing, the router and the
    /// guide are built from this. (Every built feature is offered: the series' provider rules.)
    public static func offered() -> [AgentOperation] { all }

    /// The operations with `tier: core` (the series' shared rules): what an assistant that can offer only a
    /// few tools takes first. Finding your way (status, projects, mode), the canvas and its notes,
    /// the shot list, the timeline's tracks and a generation with its job. Every other operation
    /// is `advanced`.
    public static let core: Set<String> = [
        "status.get", "projects.list", "projects.open", "mode.set",
        "canvas.get", "canvas.addNote", "canvas.updateNode", "canvas.deleteNode",
        "scenes.list", "shots.list", "shots.update", "tracks.list",
        "generate.queue", "jobs.get",
    ]

    public static let all: [AgentOperation] = [
        AgentOperation(
            "guide.get", .GET, "/flimmer",
            summary: "This guide, as Markdown.",
            example: .init(path: "/flimmer", response: "# Flimmer agent guide …"),
            batchable: false, returnsMarkdown: true),
        AgentOperation(
            "status.get", .GET, "/api/v1/status",
            summary: "What Flimmer shows right now: app version and bundle id (`app.bundleID`: `com.brattoo.flimmer`, `com.brattoo.flimmer.debug` in a debug build, or `com.brattoo.flimmer.debug.guest` in a guest copy of one, made for a visiting test), the answering process and its port (`app.pid`, `app.port`: integers; talk to the pid you started), how Flimmer runs (`mode`: `local` on this Mac alone with its own embedded server and no account, or `server` against a Flimmer server; `serverURL` is that server's address, and null in local mode: the embedded server answers only Flimmer itself), sign-in, workspace, the frontmost project, its mode and its format (`project.frameRate`: an exact rational, e.g. `{\"num\":24000,\"den\":1001,\"label\":\"23.976\"}`; `project.resolution`: the frame size in pixels; the timecode, frame stepping, render and exports use them; read-only here, the user changes them in Projektinställningar), what is selected in it (`selection`: the timeline's audio clip, canvas nodes, scene; read-only, so \"this clip\" can be resolved; the audio clip has `takeGroupId` (its take group, null when in none), `takeActive` (whether it is the group's active take) and `takeCount` (the group's number of takes, 1 when in none), and `clonedVoice` (`{voiceName, provider, model}` when the clip was made with a cloned voice, null when not)), the queued and running jobs (`jobs`), which AI providers have an API key (`providerKeys`: provider name → true or false, never a key; in local mode the keys the user added in Flimmer's settings, for every provider a key can be added for there: `openrouter`, `fal`, `openai`, `elevenlabs`, `anthropic`, `xai`, `google_ai`, `berget`, `grunden` and `hedra`; against a server the keys of the open project's workspace for the same providers but `elevenlabs` (offered only in local mode), where the server may have others of its own; null when not known; read-only: only the user can add or remove a key), and the frontmost project's unreturned edits (`unreturnedEdits`: `count` and `items`, the pictures and audio clips the user saved in Glimmer, Jämmer or Photoshop without the save coming back to Flimmer, for example because Flimmer was closed; each has the `app`, the `kind` (`image` with its canvas `nodeId`, or `audio` with its `clipId`), the original's `name`, when the file was last changed and whether what it belongs to is still in the project; null without an open project; read-only: only the user can fetch one in or throw it away, in Arkiv › Redigeringar som inte kom tillbaka…). `opening` is the project being opened (`projects.open`, or the user) while its window waits for the last canvas save of a window of the same project that was closed, before it reads the canvas: `{\"projectId\", \"waitingFor\": \"previous_save\", \"since\"}`; null otherwise. `closedProject` is the project that was closed because the user lost access to it, while its notice is there: `{\"projectId\", \"name\", \"reason\", \"unsaved\", \"keptOnThisMac\", \"exportOffered\"}` (the same as `closed` in a 409 `noProject`); null otherwise. `scriptJournal` is screenplay text of the frontmost project that has not been stored on the server and is kept on this Mac: `{\"waiting\": [{\"scriptId\", \"name\", \"state\", \"blocks\", \"since\"}], \"otherProjects\"}` (`state` sending, offline, waitingForChoice, scriptGone, readOnly or signedOut; `otherProjects` how many other projects have text waiting); null without a project; read-only: only the user chooses what happens to text that collides. `capabilities.mediaUrl` is true when answers carry `mediaPath` and `mediaUrl` beside a media `url` and `media.get` exists; a caller that does not find it uses `url` as before. The answer never waits for Flimmer's window, a sibling or a file: `fresh` is false when the window was busy and the status is the last one Flimmer had, made at `statusAt`; `siblings.glimmer` and `siblings.jammer` say whether the sibling answered at the last check (`reachable`, null before the first), on which `port`, and when (`checkedAt`), checked in the background at most every 10 seconds with a short timeout, and once more with 3 seconds when the sibling took the connection without answering in time (a busy sibling), never again when nothing listens; `links` is Flimmer's journal of working copies being edited in another app (`entries`, `broken`: records that cannot be read, `live`: watched by a link now, `readAt`), read in the background.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            example: .init(path: "/api/v1/status", response: #"""
            {"agentServer":{"port":9002,"url":"http://127.0.0.1:9002"},"app":{"build":"1","bundleID":"com.brattoo.flimmer","name":"Flimmer","pid":4711,"port":9002,"version":"0.1.0"},
             "capabilities":{"mediaUrl":true},"closedProject":null,"fresh":true,"jobs":[],"links":{"broken":0,"entries":1,"live":0,"readAt":"2026-11-19T12:05:10Z"},"mode":"server","opening":null,"project":{"frameRate":{"den":1,"label":"24","num":24},"frontmost":true,"id":"6f1c…","mode":"timeline","name":"QA rook test",
              "resolution":{"height":1080,"width":1920}},
             "providerKeys":{"anthropic":false,"berget":false,"fal":true,"google_ai":false,"grunden":false,"hedra":false,"openai":false,"openrouter":true,"xai":false},
             "scriptJournal":{"otherProjects":0,"waiting":[]},
             "selection":{"audioClip":{"clonedVoice":null,"id":"5c1e…","linkedShotId":null,"name":"Repliken.wav","takeActive":false,"takeCount":1,"takeGroupId":null,"timelineOffset":2.5,"trackId":"9a4c…"},"nodeIds":[],"sceneId":"c03e…"},
             "serverURL":"http://localhost:3001","signedIn":true,
             "siblings":{"glimmer":{"checkedAt":null,"port":null,"reachable":null},"jammer":{"checkedAt":"2026-11-19T12:05:10Z","port":9003,"reachable":true}},"statusAt":"2026-11-19T12:05:11Z",
             "unreturnedEdits":{"count":1,"items":[{"app":"glimmer","changedAt":"2026-11-14T20:14:00Z","clipId":null,"kind":"image","name":"Hamnen","nodeId":"3b2a…","targetExists":true}]},
             "user":{"name":"Anna Berg"},"workspace":{"id":"0b7e…","name":"Studio Nord"}}
            """#)),
        AgentOperation(
            "operations.list", .GET, "/api/v1/operations",
            summary: "Every operation of this API: its name, description, parameters as a JSON Schema, flags and how to call it (the machine-readable form of this guide, in the shape Glimmer and Jämmer use too).",  // i18n:ok: the agent API's own English, never shown in Flimmer
            example: .init(path: "/api/v1/operations", response: #"""
            {"operations":[{"batchable":true,"call":{"method":"PATCH","path":"/api/v1/canvas/nodes/{id}"},
              "description":"Changes a node's text …","name":"canvas.updateNode","paid":false,
              "params":{"additionalProperties":false,"properties":{"id":{"description":"Node id from GET /api/v1/canvas.",
                "minLength":1,"type":"string","x-in":"path"},"text":{"description":"New text.","type":"string"}},"required":["id"],"type":"object"},
              "requires":"openProject","startsJob":false,"tier":"core","undoable":true}]}
            """#)),
        AgentOperation(
            "requirements.list", .GET, "/api/v1/requirements",
            summary: "What Flimmer may need installed: every third-party model, library and tool a feature needs that does not come with Flimmer.app, in the shape Glimmer and Jämmer share (`items`: `id`, `name`, `kind`, `neededBy`, `required`, `installed` and `installedVersion`, null when Flimmer cannot tell, `sizeBytes`, `license`, `source`, `install`, and Flimmer's `where`, `remove`, `install.check`, `modes`, `on` and `debugOnly`), and `localMode`: working on this Mac needs nothing installed. A release lists only what it can use. Only reads: nothing is ever downloaded or installed through this API (see \"What Flimmer may need installed\").",  // i18n:ok: the agent API's own English, never shown in Flimmer
            example: .init(path: "/api/v1/requirements", response: #"""
            {"build":"release","items":[{"id":"ffmpeg","install":{"check":"ffmpeg -hide_banner -version | head -1   # → ffmpeg version 8.x; …","how":"by_user",
              "steps":["Ubuntu 26.04: sudo apt install ffmpeg   # sudo: installs a system package","…"]},"installed":null,"installedVersion":null,"kind":"tool",
              "license":{"note":"…","spdx":"LGPL-2.1-or-later","url":"https://ffmpeg.org/legal.html"},"modes":["server"],"name":"ffmpeg and ffprobe (server mode)",
              "neededBy":["render.timeline","audio.convert","lipsync","thumbnails.video","upload.probe"],"on":"server","required":true,"debugOnly":false,"sizeBytes":null,
              "source":{"minVersion":"8.0","publisher":"FFmpeg project (or the packager: Homebrew, the distribution)","sha256":null,"sha256Note":"not published by the source: …","url":"https://ffmpeg.org/download.html"}},
             {"id":"photoshop","installed":false,"installedVersion":null,"modes":["local","server"],"on":"mac","…":"…"}],
             "localMode":{"needsNothingInstalled":true,"…":"…"},"readOn":"2026-11-19"}
            """#)),
        AgentOperation(
            "projects.list", .GET, "/api/v1/projects",
            summary: "The projects of the workspace the user has open in Flimmer. The one in the frontmost project window has `\"frontmost\": true` (Flimmer's counterpart of a sibling's frontmost document). Each has its format: `frameRate` (an exact rational with its name) and `resolution` (read-only).",
            requires: .signedIn,
            example: .init(path: "/api/v1/projects", response: #"""
            {"projects":[{"description":null,"frameRate":{"den":1001,"label":"23.976","num":24000},"frontmost":true,"id":"6f1c…","isOpen":true,
              "name":"QA rook test","resolution":{"height":1080,"width":1920},"role":"owner","updatedAt":"2026-11-15T09:12:00Z"}],
             "workspace":{"id":"0b7e…","name":"Studio Nord"}}
            """#)),
        AgentOperation(
            "projects.open", .POST, "/api/v1/projects/{id}/open",
            summary: "Opens a project in the Flimmer window, as clicking it in the sidebar would. Waits until it has loaded everything its window loads: the project, its scenes and the shots of each, the prompt bar's models, which files are missing and the canvas changes kept on this Mac, sent; the next step sees all of it. When a window of the same project was closed with its last canvas save still on its way, the window first waits for that save (taken or refused), so that it never shows a canvas older than the server's; that time is not counted in the usual 20 seconds, and `status.get`'s `opening` says so meanwhile. The answer has the project's format (`frameRate`, `resolution`) like `status.get`.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Project id from GET /api/v1/projects.")],
            requires: .signedIn,
            errors: ["404 `not_found`: the account can reach no project with that id.",
                     "409 `not_available`, reason `other_workspace`: the project is in another workspace than the one Flimmer's window shows; `workspace` (`{\"id\", \"name\"}`, beside `error`) says which. Flimmer does not switch workspace for an agent: ask the user to.",
                     "409 `not_available` (reason `projects_loading`): Flimmer has not read the project list yet (the first seconds after launch, or just after a switch between a server and Work on This Mac). Wait a second and send it again.",
                     // Block export B2-B4: said after the requirement (the signed-in phase) and without `requirement`:
                     // nothing is missing that the user must give, the window is between two sides for a moment.
                     "409 `not_available` (reason `switching_mode`): Flimmer is switching to Work on This Mac and the helper there has not signed the user in yet. Nothing is opened; ask again in a moment.",
                     "409 `not_available` (reason `project_on_server` or `project_on_this_mac`): the project was listed on the other side before a switch of mode. Nothing is opened; ask the user, whose project list offers to switch back when that can work.",
                     "409 `not_available` (reason `not_ready`): the project opened, but its window had not finished loading within 20 seconds; `notReady` (beside `error`) names what was still loading (`structure`, `catalog`, `missingMedia`, `journalReplay`, …). Nothing was read or changed: ask again in a moment. Every operation on the open project waits the same way and can answer the same.",
                     "409 `not_available` (reason `previous_save`): the window has waited 60 seconds for the last canvas save of a window of this project that was closed, and the server has not answered it yet. Ask again in a moment, or ask the user: the window shows \"Väntar på att förra sparningen blir klar…\" with Stopp, which opens the project at once."],  // i18n:ok: the agent API's own English, quoting the window's Swedish
            example: .init(path: "/api/v1/projects/6f1c…/open", response: #"""
            {"canEdit":true,"project":{"frameRate":{"den":1,"label":"25","num":25},"frontmost":true,"id":"6f1c…","mode":"canvas","name":"QA rook test",
              "resolution":{"height":2160,"width":3840}}}
            """#)),
        AgentOperation(
            "project.exportPackage", .POST, "/api/v1/projects/{id}/package",
            summary: "Exports a project as a project package (`.flimmerproject`: one zip with the project, its stories, scenes, shots, clips, takes, canvas, screenplays, timeline, its library (characters, locations and props, with their looks, reference pictures and names in the screenplay) and media) to a file, for another Flimmer to import. Never in it: members or any other person, comments, chat, share links, keys, the trash, the generation history. The user's owners and editors export; a reader cannot. `path` must be in a folder the user approved for agents in Flimmer (Settings › Agents › Folders for Project Packages); anything else is refused before anything runs. A file already there is replaced only with `\"overwrite\": true`. The project's canvas is saved first: every open window of it sends its changes at once and a closed window's last save is waited for, so the package has the latest change. Starts a job (202): follow it with `jobs.get`; once `done`, `result` has `path` and `size`. `jobs.cancel` stops it; the file is then not written.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Project id from GET /api/v1/projects (a project of the open workspace)."),
                AgentParam("path", .nonEmptyString, required: true, "Absolute path of the file to write, ending in `.flimmerproject`, in a folder the user approved for agents."),
                AgentParam("overwrite", .boolean, "Replace a file that is already at `path`. Default false: an existing file is never written over."),
            ],
            requires: .signedIn,
            errors: ["400 `bad_request`: `path` is not absolute or does not end in `.flimmerproject`.",
                     "422 `unprocessable`, reason `folder_not_allowed`: `path` is not in a folder the user approved (symbolic links are followed; a `.` or `..` part is refused), or the file is a symbolic link.",
                     "422 `unprocessable`, reason `file_exists`: a file is already at `path` and `overwrite` is not true.",
                     "422 `unprocessable`, reason `no_such_folder`: the folder `path` is in does not exist.",
                     "404 `not_found`: no project with that id in the open workspace.",
                     "409 `not_available`, reason `read_only`: the user only reads this project; owners and editors export.",
                     "A job that fails has `error.code` `unprocessable` with the server's code in `error.message` (`not_enough_space` when the disk has too little room).",
                     "A job that fails with `error.code` `not_available` and `(canvas_refused)` at the end of `error.message`: the server refused a canvas change of the project (the node named points at a file the user cannot reach); it is kept on this Mac, not on the server, so nothing was exported. `(canvas_not_saved)`: the canvas changes could not be sent; try again when the server answers."],
            example: .init(path: "/api/v1/projects/6f1c…/package", body: #"{"path":"/Users/anna/Movies/Packages/QA rook test.flimmerproject"}"#,
                           response: #"{"job":{"id":"job-41a0…","kind":"projectExport","progress":0,"status":"running"}}"#),
            batchable: false, startsJob: true),
        AgentOperation(
            "project.importPackage", .POST, "/api/v1/projects/import-package",
            summary: "Imports a project package (`.flimmerproject`) as a NEW project in the workspace open in Flimmer's window, with new ids: nothing is written over, and the importer owns the new project. The package is checked before the job starts (a file that is not a package, or one written by a newer Flimmer, is 400 and nothing runs). `path` must be in a folder the user approved for agents in Flimmer (Settings › Agents › Folders for Project Packages). Starts a job (202): follow it with `jobs.get`; once `done`, `result` has the new `projectId`, its `name`, `ignoredFields` (fields a newer Flimmer wrote that this one left out) and `listed`: the job is done only after the project list has been read again, and `listed` true means `projects.list` has the project and `projects.open` opens it at once (false: the list could not be read again; the project was made, and the user's list shows it once it is read). `jobs.cancel` stops it; a canceled or failed import leaves no project and no file.",
            params: [AgentParam("path", .nonEmptyString, required: true, "Absolute path of the `.flimmerproject` file, in a folder the user approved for agents.")],
            requires: .signedIn,
            errors: ["400 `bad_request`: `path` is not absolute or does not end in `.flimmerproject`, or the file is not a Flimmer project package, or it was written by a newer Flimmer (reason `newer_format`).",
                     "422 `unprocessable`, reason `folder_not_allowed`: `path` is not in a folder the user approved (symbolic links are followed; a `.` or `..` part is refused), or the file is a symbolic link.",
                     "404 `not_found`: no file at `path`.",
                     "409 `not_available`: no workspace is open in Flimmer's window, or the user only reads it (reason `read_only`).",
                     "A job that fails has `error.code` `bad_request` (the server refused the package: its reason in `error.message`) or `unprocessable` (`not_enough_space`, a media file that is not what the manifest says)."],
            example: .init(path: "/api/v1/projects/import-package", body: #"{"path":"/Users/anna/Movies/Packages/QA rook test.flimmerproject"}"#,
                           response: #"{"job":{"id":"job-7d21…","kind":"projectImport","progress":0,"status":"running"}}"#),
            batchable: false, startsJob: true),
        AgentOperation(
            "mode.set", .POST, "/api/v1/mode",
            summary: "Switches the open project's view (the mode switcher in the toolbar, ⌘1–⌘6).",
            params: [AgentParam("mode", .oneOf(modes), required: true, "The view to show.")],
            requires: .openProject,
            example: .init(path: "/api/v1/mode", body: #"{"mode":"storyboard"}"#, response: #"{"mode":"storyboard"}"#)),
        AgentOperation(
            "timeline.seek", .POST, "/api/v1/timeline/seek",
            summary: "Moves the timeline's playhead, as a click on the ruler does: give exactly one of `seconds`, `timecode` (`HH:MM:SS:FF`, non-drop, in the project's frame rate; the window's `M:SS:FF` is taken too) or `frame` (the frame index from 0). The playhead goes to the nearest whole frame, within the timeline's start and end; the view does not change (`mode.set` shows the timeline), and with `reveal` (default true) the timeline scrolls to the playhead when it is shown. It never starts playback, and while the timeline plays it is refused (409 `not_available`, reason `playing`): Flimmer never moves the playhead for an agent during a performance. The answer is where the playhead is now, with the shot and the scene under it. View state only: no undo step.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            params: [
                AgentParam("seconds", .number, "Where to put the playhead, in seconds from the start."),
                AgentParam("timecode", .nonEmptyString, "Where to put the playhead, as HH:MM:SS:FF in the project's frame rate."),
                AgentParam("frame", .integer(0...10_000_000), "Where to put the playhead, as a frame index from 0."),
                AgentParam("reveal", .boolean, "Scroll the timeline to the playhead when it is shown (default true)."),
            ],
            requires: .openProject,
            errors: ["400 `bad_request`: none or more than one of seconds, timecode and frame, or a timecode that is not one at the project's frame rate.",
                     "409 `not_available`, reason `playing`: the timeline is playing; nothing was moved."],
            example: .init(path: "/api/v1/timeline/seek", body: #"{"timecode":"00:00:12:12"}"#,
                           response: #"{"frame":300,"playhead":12.5,"playing":false,"sceneId":"c03e…","shotId":"a91d…","timecode":"00:00:12:12"}"#)),
        AgentOperation(
            "canvas.get", .GET, "/api/v1/canvas",
            summary: "The nodes on the canvas the user is looking at (the root canvas or the sub-canvas they entered). A node that has a file (a picture, a film, a sound, a 3D model) also carries where it is and whether the server still has it: `url` (as stored), `mediaPath` and `mediaUrl` (fetch the bytes from `mediaUrl`, see `media.get`; both null when the address is not one of the server's own files), `fileMissing` (true or false) and, when it is missing, `state` (`thumbnailOnly` or `gone`, see `media.missing`). A missing file's `mediaUrl` answers 404. A node without a file (a note, a text, a frame) carries none of the five.",
            requires: .openProject,
            example: .init(path: "/api/v1/canvas", response: #"""
            {"canvasId":null,"nodes":[{"height":150,"id":"3b2a…","text":"Wide shot at dawn","type":"sticky_note",
              "width":200,"x":120,"y":80},
             {"fileMissing":false,"height":360,"id":"upload-4f0c…","mediaPath":"/uploads/user/4f0c….png",
              "mediaUrl":"http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fuser%2F4f0c%E2%80%A6.png","text":null,"type":"image",
              "url":"/uploads/user/4f0c….png","width":640,"x":400,"y":80},
             {"fileMissing":true,"height":360,"id":"gen-77aa…","mediaPath":"/uploads/generated/77aa….mp4",
              "mediaUrl":"http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F77aa%E2%80%A6.mp4","state":"gone","text":null,"type":"video",
              "url":"/uploads/generated/77aa….mp4","width":640,"x":1080,"y":80}]}
            """#)),
        AgentOperation(
            "canvas.addNote", .POST, "/api/v1/canvas/notes",
            summary: "Adds a yellow sticky note to the canvas. Without `x` and `y` it gets the free spot nearest the middle of the user's view, so it covers no node that is already there; with either, it is put exactly there. The user can undo it with ⌘Z.",
            params: [
                AgentParam("text", .string, required: true, "The note's text."),
                AgentParam("x", .number, "Top-left x in canvas points. Default: the middle of the user's view."),
                AgentParam("y", .number, "Top-left y in canvas points. Default: the middle of the user's view."),
            ],
            undoable: true, requires: .openProject,
            errors: ["409 `not_available`: the project is read-only for this user, or offline."],
            example: .init(path: "/api/v1/canvas/notes", body: #"{"text":"Wide shot at dawn","x":120,"y":80}"#, response: #"""
            {"node":{"height":150,"id":"3b2a…","text":"Wide shot at dawn","type":"sticky_note","width":200,"x":120,"y":80},
             "undo":{"method":"DELETE","path":"/api/v1/canvas/nodes/3b2a…"}}
            """#)),
        AgentOperation(
            "canvas.updateNode", .PATCH, "/api/v1/canvas/nodes/{id}",
            summary: "Changes a node's text (notes and text labels; the label of frames and portals) or position. Undoable with ⌘Z.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Node id from GET /api/v1/canvas."),
                AgentParam("text", .string, "New text."),
                AgentParam("x", .number, "New top-left x."),
                AgentParam("y", .number, "New top-left y."),
            ],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no node with that id.", "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `nothing_to_change` (none of text, x, y given), `node_locked` (the user has to unlock it), or `no_text` (text for a node without text, such as an image)."],
            example: .init(path: "/api/v1/canvas/nodes/3b2a…", body: #"{"text":"Wide shot at dusk"}"#, response: #"""
            {"node":{"height":150,"id":"3b2a…","text":"Wide shot at dusk","type":"sticky_note","width":200,"x":120,"y":80}}
            """#)),
        AgentOperation(
            "canvas.deleteNode", .DELETE, "/api/v1/canvas/nodes/{id}",
            summary: "Removes a node from the canvas. The user can bring it back with ⌘Z.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Node id from GET /api/v1/canvas.")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no node with that id.", "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `node_locked` (the user has to unlock it first)."],
            example: .init(path: "/api/v1/canvas/nodes/3b2a…", response: #"{"deleted":"3b2a…"}"#)),
        AgentOperation(
            "shots.list", .GET, "/api/v1/shots",
            summary: "Every shot of the open project, scene by scene, in story order. A shot whose shown take is a file the server no longer has carries `fileMissing: true` and `state` (`thumbnailOnly` or `gone`, see `media.missing`); other shots carry neither. `films`: for each of the shot's clips whose shown take is a film, `clipId` (null for a shot of one clip) and the film's `assetId`, which `assets.getTranscript` and `assets.setTranscript` take.",
            requires: .openProject,
            example: .init(path: "/api/v1/shots", response: #"""
            {"shots":[{"assigneeId":null,"description":"Anna steps onto the pier","dueDate":"2026-12-01","duration":4,
              "films":[{"assetId":"5c0d…","clipId":null}],"id":"a91d…","name":"1A","priority":2,"sceneId":"c03e…","sceneName":"Harbour, dawn","shotType":"wide",
              "status":"in_progress"}]}
            """#)),
        AgentOperation(
            "shots.update", .PATCH, "/api/v1/shots/{id}",
            summary: "Changes fields of a shot, as editing it in the shot list does. Not undoable with ⌘Z, so tell the user what you changed. A new `duration` moves the shots after it in time, and the audio linked to them: a linked clip that would then overlap another clip in its track goes to the first track with room, or a new track. The response's `linkedAudio` (only when `duration` was given) says which clips changed track (`retracked`) and which tracks were made (`createdTracks`). A length that would move linked audio in a locked track is refused and nothing changes.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Shot id from GET /api/v1/shots."),
                AgentParam("name", .nonEmptyString, "Shot name."),
                AgentParam("duration", .number, "Length in seconds (greater than 0). The shots after it move; see `linkedAudio` in the response."),
                AgentParam("description", .string, "What happens in the shot."),
                AgentParam("status", .oneOf(shotStatuses), "Workflow status."),
                AgentParam("priority", .integer(0...3), "0 none, 1 low, 2 medium, 3 high."),
                AgentParam("dueDate", .nullableDay, "Due day, or null to clear it."),
                AgentParam("assigneeId", .nullableString, "A project member's user id, or null for nobody."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no shot with that id in the open project.",
                     "422 `unprocessable`: reason `nothing_to_change` (no field given) or `track_locked` (the new `duration` would move audio linked to a later shot that is in a locked track: the user has to unlock it first; nothing changed).",
                     "400 `bad_request`: the server refused the value."],
            example: .init(path: "/api/v1/shots/a91d…", body: #"{"status":"needs_review","duration":5}"#, response: #"""
            {"linkedAudio":{"createdTracks":[],"retracked":[{"clipId":"5c1e…","fromTrackId":"5d0b…","toTrackId":"9a4c…"}]},
             "shot":{"assigneeId":null,"description":"Anna steps onto the pier","dueDate":null,"duration":5,"id":"a91d…",
             "name":"1A","priority":2,"sceneId":"c03e…","sceneName":"Harbour, dawn","shotType":"wide","status":"needs_review"}}
            """#)),
        AgentOperation(
            "shots.move", .POST, "/api/v1/shots/{id}/move",
            summary: "Moves a shot to another place in its scene, or into another scene of the same project, also an empty one (the timeline follows). Audio linked to the shot moves with it; a linked clip that would then overlap another clip in its track goes to the first track with room, or a new track (`linkedAudio` says which). The user can undo it in the timeline only when they made it there, so tell them what you moved.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Shot id from GET /api/v1/shots."),
                AgentParam("sceneId", .nonEmptyString, "The scene to move it to (a sceneId from GET /api/v1/shots or GET /api/v1/scenes; a scene without shots is fine). Default: its own scene."),
                AgentParam("position", .integer(0...9999), "0-based place among that scene's shots. Default: last."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no shot or scene with that id in the open project.",
                     "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `nothing_to_change` (it is already there) or `track_locked` (audio linked to the shot is in a locked track: the user has to unlock it first; nothing moved)."],
            example: .init(path: "/api/v1/shots/a91d…/move", body: #"{"sceneId":"c03e…","position":0}"#, response: #"""
            {"linkedAudio":{"createdTracks":[],"retracked":[{"clipId":"5c1e…","fromTrackId":"5d0b…","toTrackId":"9a4c…"}]},
             "shot":{"assigneeId":null,"description":"Anna steps onto the pier","dueDate":null,"duration":4,"id":"a91d…",
             "name":"1A","priority":0,"sceneId":"c03e…","sceneName":"Harbour, dawn","shotType":"wide","status":"none"}}
            """#)),
        AgentOperation(
            "shots.delete", .DELETE, "/api/v1/shots/{id}",
            summary: "Deletes a shot from the open project. It is kept on the server: `shots.restore` brings it back in its place, with the audio that followed it linked again. Audio linked to it stays where it is on the timeline, unlinked.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Shot id from GET /api/v1/shots.")],
            requires: .openProject,
            errors: ["404 `not_found`: no shot with that id in the open project.", "409 `not_available`: the project is read-only."],
            example: .init(path: "/api/v1/shots/a91d…", response: #"{"deleted":"a91d…","restore":{"method":"POST","path":"/api/v1/shots/a91d…/restore"}}"#)),
        AgentOperation(
            "shots.restore", .POST, "/api/v1/shots/{id}/restore",
            summary: "Brings back a shot deleted with `shots.delete` (or in Flimmer), in its place, with its audio linked to it again. Only a shot that was deleted on its own: one that went to the trash with its scene or story comes back with `scenes.restore` or `stories.restore`. In Flimmer the user can undo it with ⌘Z (the shot goes back to the trash).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The deleted shot's id (from GET /api/v1/trash, or the id `shots.delete` was given).")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no deleted shot with that id.",
                     "409 `not_available`: the shot's scene is in the trash (restore the scene, or its story, and the shot comes back with it; nothing was restored), or the project is read-only."],
            example: .init(path: "/api/v1/shots/a91d…/restore", response: #"""
            {"shot":{"assigneeId":null,"description":"Anna steps onto the pier","dueDate":null,"duration":4,"id":"a91d…",
             "name":"1A","priority":0,"sceneId":"c03e…","sceneName":"Harbour, dawn","shotType":"wide","status":"none"}}
            """#)),
        AgentOperation(
            "trash.list", .GET, "/api/v1/trash",
            summary: "What the open project has in its trash and can restore: the stories, and the scenes and shots that were deleted on their own (a scene or shot that went with its story or scene is not listed: it comes back with it). Newest first. `storyInTrash` / `sceneInTrash` say that the outer one must be restored first. Nothing in the trash is removed automatically; there is no operation that deletes a story or a scene (the user does that in Flimmer). `projects`: the whole projects in the trash of the open project's workspace that the user may see (their own; every one for a workspace administrator), with who put each there, when, and what it holds. They are listed only: no operation puts a project in the trash or takes one out, a person does that in Flimmer. A project in the trash cannot be opened, and its share links were revoked for good when it went there.",
            requires: .openProject,
            errors: ["409 `not_available`: the server has no trash for stories and scenes (it is older than this version of Flimmer)."],
            example: .init(path: "/api/v1/trash", response: #"""
            {"scenes":[{"deletedAt":"2026-11-16T08:00:00.000Z","id":"d17a…","name":"Kitchen, night","shotCount":2,"storyId":"7e21…",
              "storyInTrash":false,"storyName":"Episode 1"}],
             "shots":[{"deletedAt":"2026-11-14T08:00:00.000Z","id":"a91d…","name":"1A","sceneId":"c03e…","sceneInTrash":false,
              "sceneName":"Harbour, dawn"}],
             "stories":[{"deletedAt":"2026-11-16T09:00:00.000Z","id":"9b40…","name":"Episode 2","sceneCount":1,"shotCount":4}],
             "projects":[{"contents":{"assets":214,"members":3,"scenes":12,"shareLinks":0,"shots":41,"stories":3},
              "deletedAt":"2026-11-16T21:04:00.000Z","deletedByName":"Anna Berg","id":"4c1d…","name":"Old pilot"}]}
            """#)),
        AgentOperation(
            "stories.restore", .POST, "/api/v1/stories/{id}/restore",
            summary: "Takes a story out of the open project's trash and puts it back in its place, with the scenes and shots that went to the trash with it. In Flimmer the user can undo it with ⌘Z (the story goes back to the trash).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The trashed story's id from GET /api/v1/trash.")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no story with that id in the trash of the open project.",
                     "409 `not_available`: the project is read-only, or the server has no trash for stories and scenes."],
            example: .init(path: "/api/v1/stories/9b40…/restore", response: #"{"kind":"story","restored":"9b40…"}"#)),
        AgentOperation(
            "scenes.restore", .POST, "/api/v1/scenes/{id}/restore",
            summary: "Takes a scene out of the open project's trash and puts it back in its place in its story, with the shots that went to the trash with it. Only a scene that was deleted on its own: one that went with its story comes back with `stories.restore`. In Flimmer the user can undo it with ⌘Z (the scene goes back to the trash).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The trashed scene's id from GET /api/v1/trash.")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no scene with that id in the trash of the open project.",
                     "409 `not_available`: the scene's story is in the trash (`storyInTrash` in the listing: restore the story first; nothing was restored), the project is read-only, or the server has no trash for stories and scenes."],
            example: .init(path: "/api/v1/scenes/d17a…/restore", response: #"{"kind":"scene","restored":"d17a…"}"#)),
        AgentOperation(
            "scenes.list", .GET, "/api/v1/scenes",
            summary: "The scenes of the open project, story by story, in order (with how many shots each has).",
            requires: .openProject,
            example: .init(path: "/api/v1/scenes", response: #"""
            {"stories":[{"id":"7e21…","name":"Episode 1","scenes":[{"id":"c03e…","name":"Harbour, dawn","shotCount":3},
              {"id":"d17a…","name":"Kitchen, night","shotCount":2}]}]}
            """#)),
        AgentOperation(
            "scenes.reorder", .POST, "/api/v1/stories/{id}/scene-order",
            summary: "Puts a story's scenes in a new order (and with them their shots on the timeline). Audio linked to the shots of the scenes that move follows them, as in `shots.move`.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Story id from GET /api/v1/scenes."),
                AgentParam("sceneIds", .strings, required: true, "Every scene id of that story, each once, in the new order."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no story with that id in the open project.",
                     "400 `bad_request`: `sceneIds` is not exactly the story's scenes.",
                     "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `nothing_to_change` (already in that order) or `track_locked` (audio linked to a shot of a moving scene is in a locked track: the user has to unlock it first; nothing moved)."],
            example: .init(path: "/api/v1/stories/7e21…/scene-order", body: #"{"sceneIds":["d17a…","c03e…"]}"#,
                           response: #"{"linkedAudio":{"createdTracks":[],"retracked":[]},"sceneIds":["d17a…","c03e…"],"storyId":"7e21…"}"#)),
        AgentOperation(
            "tracks.list", .GET, "/api/v1/timeline/tracks",
            summary: "The open project's timeline tracks in order, with their shared settings (mute, lock, volume, which apply to the render) and how many audio clips each has. `soloed` is this user's local preview solo: it never reaches the render or other users. A project without audio has no tracks (an empty list) until its first clip or `tracks.add`.",
            requires: .openProject,
            example: .init(path: "/api/v1/timeline/tracks", response: #"""
            {"tracks":[{"clipCount":2,"id":"5d0b…","locked":false,"muted":false,"name":"Dialog","position":0,"soloed":false,"volume":1},
              {"clipCount":1,"id":"9a4c…","locked":true,"muted":false,"name":"Musik","position":1,"soloed":false,"volume":0.6}]}
            """#)),
        AgentOperation(
            "tracks.add", .POST, "/api/v1/timeline/tracks",
            summary: "Adds a track at the end of the timeline.",
            params: [AgentParam("name", .nonEmptyString, "Its name. Default: the name Flimmer gives a new track, with the first free number, in the language the user runs Flimmer in. Give a name to decide it.")],
            requires: .openProject,
            errors: ["409 `not_available`: the project is read-only."],
            example: .init(path: "/api/v1/timeline/tracks", body: #"{"name":"Effekter"}"#, response: #"""
            {"track":{"clipCount":0,"id":"e2f8…","locked":false,"muted":false,"name":"Effekter","position":2,"soloed":false,"volume":1}}
            """#)),
        AgentOperation(
            "tracks.update", .PATCH, "/api/v1/timeline/tracks/{id}",
            summary: "Changes a track for everyone: its name, its place (the others are renumbered), mute, lock or volume. Mute and volume apply to the render. Solo is local to the user and cannot be set here.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Track id from GET /api/v1/timeline/tracks."),
                AgentParam("name", .nonEmptyString, "New name."),
                AgentParam("position", .integer(0...999), "0-based place among the tracks."),
                AgentParam("muted", .boolean, "Silence the track (in the preview for everyone, and in the render)."),
                AgentParam("locked", .boolean, "Lock the track: its clips cannot be moved, trimmed or deleted."),
                AgentParam("volume", .number, "0 to 1; multiplies the volume of every clip in the track."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no track with that id in the open project.",
                     "400 `bad_request`: a value out of range.", "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `nothing_to_change` (no field given)."],
            example: .init(path: "/api/v1/timeline/tracks/9a4c…", body: #"{"muted":true,"volume":0.5}"#, response: #"""
            {"track":{"clipCount":1,"id":"9a4c…","locked":false,"muted":true,"name":"Musik","position":1,"soloed":false,"volume":0.5}}
            """#)),
        AgentOperation(
            "tracks.delete", .DELETE, "/api/v1/timeline/tracks/{id}",
            summary: "Removes a track. Its clips are never deleted: a track with clips needs `moveClipsTo`, the track they move to.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Track id from GET /api/v1/timeline/tracks."),
                AgentParam("moveClipsTo", .nonEmptyString, in: .query, "The track its clips move to (required when it has clips)."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no such track (or `moveClipsTo` is not a track of the open project).",
                     "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `track_has_clips` (give `moveClipsTo`) or `track_locked` (the track or the target is locked: the user has to unlock it first)."],
            example: .init(path: "/api/v1/timeline/tracks/e2f8…?moveClipsTo=5d0b…", response: #"{"deleted":"e2f8…","movedClipsTo":"5d0b…"}"#)),
        AgentOperation(
            "audio.move", .PATCH, "/api/v1/audio/{id}",
            summary: "Moves an audio clip of the timeline to another track and/or another time (seconds from the start; a clip linked to a shot is unlinked and stays at that time).",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Audio clip id (`selection.audioClip.id` in GET /api/v1/status)."),
                AgentParam("trackId", .nonEmptyString, "Track id from GET /api/v1/timeline/tracks."),
                AgentParam("timelineOffset", .number, "Where it starts on the timeline, in seconds (0 or more)."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no clip or track with that id in the open project.",
                     "409 `not_available`: the project is read-only.",
                     "422 `unprocessable`: reason `track_locked` (its track or the target track is locked), `overlaps` (it would overlap a clip in that track) or `nothing_to_change`."],
            example: .init(path: "/api/v1/audio/5c1e…", body: #"{"trackId":"9a4c…","timelineOffset":12.5}"#,
                           response: #"{"audioClip":{"id":"5c1e…","linkedShotId":null,"name":"Repliken.wav","timelineOffset":12.5,"trackId":"9a4c…"}}"#)),
        AgentOperation(
            "share.list", .GET, "/api/v1/share/links",
            summary: "The open project's share links (the links a client reviews the storyboard through): for the project's owner every link, for an editor the ones they made. Each has an `id`, when it was made and by whom, when it runs out, whether it has a password, and whether the user may revoke it (`revocable`). The answer NEVER has the link itself or its token, under any parameter: a link is its token, and whoever holds it can open the project's share page. Flimmer no longer makes or shows links (the sheet that did was removed with the web client); the user can take every link of a workspace back at once in its settings (Inställningar för arbetsytan…, Dra tillbaka alla länkar…). There is no operation that creates a link.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            requires: .openProject,
            errors: ["409 `not_available`: the user may only view the project (only its owner and editors see its share links), or the server cannot list links (it is older than this version of Flimmer)."],
            example: .init(path: "/api/v1/share/links", response: #"""
            {"canSeeAll":true,"links":[{"createdAt":"2026-11-16T19:17:02Z","createdByName":"Anna Berg","expired":false,
              "expiresAt":"2026-11-23T19:17:02Z","hasPassword":true,"id":"6ce110e9","mine":true,"revocable":true}]}
            """#)),
        AgentOperation(
            "share.revoke", .DELETE, "/api/v1/share/links/{id}",
            summary: "Revokes ONE share link of the open project. THIS CANNOT BE UNDONE: the link stops working at once for everybody who has it, and a new link has a new address that must be sent to the client again. Ask the user first, every time. `confirm` must be the same `id` again; one link per call (there is no \"all\", and a batch may not contain it). Only the person who made the link and the project's owner may revoke it. Flimmer shows the user that a link was revoked and who asked (\"Requested by …\"), also for a caller that names no app.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The link's `id` from GET /api/v1/share/links (the start of its token, never the token)."),
                     AgentParam("confirm", .nonEmptyString, required: true, "The same `id` again: says that you mean to revoke this link, which cannot be undone.")],
            requires: .openProject,
            errors: ["400 `bad_request`: `confirm` is missing or is not the same as `id`. Nothing was revoked.",
                     "404 `not_found`: no link with that id among the open project's links that the user can see.",
                     "409 `not_available`: the user may not revoke it (another editor's link and not the project's owner, or a viewer). Nothing was revoked."],
            example: .init(path: "/api/v1/share/links/6ce110e9", body: #"{"confirm":"6ce110e9"}"#,
                           response: #"{"revoked":{"createdAt":"2026-11-16T19:17:02Z","createdByName":"Anna Berg","hasPassword":true,"id":"6ce110e9"}}"#),
            batchable: false),
        AgentOperation(
            "assets.delete", .DELETE, "/api/v1/assets/{id}",
            summary: "Puts an asset (an uploaded or generated image or video of the workspace) in the server's trash: it disappears from Flimmer's lists, search and version histories, but its file stays and `assets.restore` brings it back. Nothing is ever removed for good by this; the server's owner empties the trash. Refused while anything uses the asset (a canvas node, a take, a shot reference, the project picture, the library, a mood board, another image's version history…): remove those uses first. The asset id is a canvas node's `data.assetId` (GET /api/v1/canvas). Free.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The asset id.")],
            requires: .signedIn,
            errors: ["404 `not_found`: no asset with that id outside the trash.",
                     "422 `unprocessable`: reason `asset_in_use`; `usedBy` lists what uses it (`kind`: canvasNode, take, shotReference, projectImage, shot, character, location, prop, entityState, moodBoard, sceneCostume, scoutReport, radioPlay, animatic or assetVersion, with its `id`). Nothing changed.",
                     "409 `not_available`: the user may only view the workspace, or the server has no asset trash (it is older than this version of Flimmer)."],
            example: .init(path: "/api/v1/assets/3f9c…", response: #"{"deleted":"3f9c…","restore":{"method":"POST","path":"/api/v1/assets/3f9c…/restore"}}"#)),
        AgentOperation(
            "assets.restore", .POST, "/api/v1/assets/{id}/restore",
            summary: "Takes an asset out of the server's trash (put there with `assets.delete`, or in Flimmer), so it shows again everywhere. It does not put it back where it was used: add it again if needed. Like `assets.delete`, it answers after the open project's missing files have been read again, so `shots.list` and `canvas.get` say `fileMissing` as it is now.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "The trashed asset's id.")],
            requires: .signedIn,
            errors: ["404 `not_found`: no asset with that id in the trash.",
                     "409 `not_available`: the user may only view the workspace, or the server has no asset trash."],
            example: .init(path: "/api/v1/assets/3f9c…/restore", response: #"{"restored":"3f9c…"}"#)),
        AgentOperation(
            "media.missing", .GET, "/api/v1/projects/current/media/missing",
            summary: "The files of the open project that the server no longer has, each with `state`: `thumbnailOnly` (the original is gone, its thumbnail is left: it can be shown small, not rendered or played) or `gone` (nothing is left: do not try to use it). `assetId` for a file of the asset library, `nodeId` for a canvas node's own file (a film or picture generated onto the canvas, a sound, a 3D model). `usedIn` says where: canvas nodes, takes (with shot and scene) and timeline clips. Nothing can be fetched back: generate the file again or replace it. Read only. The same state is on listed nodes (`canvas.get`) and shots (`shots.list`) as `fileMissing: true` and `state`; a file that is there has neither field.",
            requires: .openProject,
            errors: ["409 `not_available`: the server cannot say which files are missing (it is older than this version of Flimmer)."],
            example: .init(path: "/api/v1/projects/current/media/missing", response: #"""
            {"checkedAt":"2026-11-16T12:00:00.000Z","files":[{"assetId":"5c0d…","createdAt":"2026-11-03T09:10:00.000Z","kind":"image",
              "name":"Image","nodeId":null,"prompt":"A lighthouse at dusk, seen from the sea","state":"thumbnailOnly",
              "thumbnailUrl":"/uploads/thumbs/5c0d….webp","url":"/uploads/generated/5c0d….png",
              "usedIn":{"canvasNodes":["3b2a…"],"takes":[{"sceneName":"Harbour, dawn","selected":true,"shotId":"a91d…","shotName":"1A","takeId":"77aa…"}],
               "timelineClips":[]}}],
             "gone":0,"missing":1,"thumbnailOnly":1}
            """#)),
        AgentOperation(
            "media.get", .GET, "/api/v1/media",
            summary: "The bytes of one of the open project's own media files, by its path (`mediaPath` in an answer; the answer's `mediaUrl` is this request ready-made). Flimmer fetches the file in the user's session and passes it on, so it works the same against a server and on this Mac alone. A `Range` header (one range of bytes) is honoured: 206 with `Content-Range`. One answer carries at most 64 MB (67108864 bytes): a larger file is fetched in parts with `Range` (`bytes=0-67108863`, then `bytes=67108864-…`), each at most that large. Only a file the open project shows is served; the answer is the file itself, not JSON. Free.",
            params: [AgentParam("path", .nonEmptyString, required: true, in: .query, "The file's path, `/uploads/…`, exactly as `mediaPath` gives it.")],
            requires: .openProject,
            errors: ["400 `bad_request`: the path is not `/uploads/…`, has `..`, a query or another host; or the `Range` header is not one range of bytes (416 when the file has no such range).",
                     "404 `not_found`: the open project shows no such file, or the server does not have it (no hint of which).",
                     "422 `unprocessable`: reason `too_large`: the file is larger than 64 MB and no `Range` was sent, or the `Range` asks for more than 64 MB; the message says the file's size in bytes and to use `Range`."],
            example: .init(path: "/api/v1/media?path=%2Fuploads%2Fgenerated%2F9d4b….png", response: #""(not JSON: the file's bytes, with the file's own Content-Type)""#),
            batchable: false),
        AgentOperation(
            "scripts.list", .GET, "/api/v1/scripts",
            summary: "The screenplays of the open project (without their text). `pending` is true when text of it waits on this Mac, not yet stored on the server (`scripts.get` says what).",
            requires: .openProject,
            example: .init(path: "/api/v1/scripts", response: #"""
            {"scripts":[{"id":"e44f…","name":"Morning draft","pending":false,"updatedAt":"2026-11-14T16:40:00Z"}]}
            """#)),
        AgentOperation(
            "scripts.get", .GET, "/api/v1/scripts/{id}",
            summary: "One screenplay's text, as Fountain or as the editor's blocks: the text the server has. `pending` is null, or what of it waits on this Mac and is not stored yet: `{state, blocks, since}` (`state` sending, offline, waitingForChoice, scriptGone, readOnly or signedOut; `blocks` how many blocks differ). Text that waits for the user's choice is the user's to decide; the agent never discards it, and can keep it as a branch (`scripts.saveAsBranch`) or a new script (`scripts.saveAsNewScript`) when the user asks.",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Script id from GET /api/v1/scripts."),
                AgentParam("format", .oneOf(["fountain", "blocks"]), in: .query, "fountain (default) or blocks."),
            ],
            requires: .openProject,
            errors: ["404 `not_found`: no script with that id in the open project."],
            example: .init(path: "/api/v1/scripts/e44f…?format=blocks", response: #"""
            {"blocks":[{"text":"EXT. HARBOUR - DAWN","type":"sceneHeading"},{"text":"Gulls. Anna walks the pier.","type":"action"}],
             "format":"blocks","id":"e44f…","name":"Morning draft"}
            """#)),
        AgentOperation(
            "scripts.saveAsBranch", .POST, "/api/v1/scripts/{id}/pending/branch",
            summary: "Saves the screenplay text that waits on this Mac for the user's choice (`scripts.get`'s `pending.state` waitingForChoice: it collided with the server's text, or the server's document was replaced) as a new branch of the script, reads the branch back, and only then lets the text go on this Mac. Nothing is discarded: the server's text stays as it is, and the user's is in the branch (Grenar in Flimmer's Manus). Do it when the user asks to keep their text without choosing between the two. A failed save or read-back keeps the text on this Mac, unchanged.",  // i18n:ok: the agent API's own English, naming the window's Swedish tab
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Script id from GET /api/v1/scripts whose text waits."),
                AgentParam("name", .string, "The branch's name. Default: \"My text from this Mac\" in the user's language."),
            ],
            requires: .openProject,
            errors: ["409 `not_available`: the user can only view the project, or it is offline.",
                     "422 `unprocessable`: reason `nothing_waiting` (no text of that script waits for a choice on this Mac), `script_gone` (the script is no longer on the server: use `scripts.saveAsNewScript`) or `read_back_failed` (the branch did not read back the same; the text is still on this Mac).",
                     "500 `internal`: the server refused the branch; the text is still on this Mac."],
            example: .init(path: "/api/v1/scripts/e44f…/pending/branch", body: #"{"name":"Anna's lines from the train"}"#, response: #"""
            {"branch":{"id":"b71c…","name":"Anna's lines from the train","scriptId":"e44f…"},"pending":null,"readBack":true}
            """#),
            batchable: false),
        AgentOperation(
            "scripts.saveAsNewScript", .POST, "/api/v1/scripts/{id}/pending/new-script",
            summary: "Saves the screenplay text that waits on this Mac for the user's choice as a new script of the open project, reads it back, and only then lets the text go on this Mac. For a script the server no longer has (`pending.state` scriptGone) its journal goes whole; for one that is still there only the held text goes, and anything still on its way is sent as before. Nothing is discarded. Text of a project the server no longer has is rescued by the user in the project list (Spara som nytt projekt), not here. A failed save or read-back keeps the text on this Mac, unchanged.",  // i18n:ok: the agent API's own English, naming the window's Swedish button
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "The id of the script whose text waits (status.get's scriptJournal.waiting; the script may be gone from GET /api/v1/scripts)."),
                AgentParam("name", .string, "The new script's name. Default: the old name with \"(recovered)\" in the user's language."),
            ],
            requires: .openProject,
            errors: ["409 `not_available`: the user can only view the project, or it is offline.",
                     "422 `unprocessable`: reason `nothing_waiting` (no text of that script waits for a choice on this Mac) or `read_back_failed` (the new script did not read back the same; the text is still on this Mac).",
                     "500 `internal`: the server refused the new script; the text is still on this Mac."],
            example: .init(path: "/api/v1/scripts/e44f…/pending/new-script", body: #"{"name":"Morning draft (recovered)"}"#, response: #"""
            {"pending":null,"readBack":true,"script":{"id":"5a90…","name":"Morning draft (recovered)"}}
            """#),
            batchable: false),
        AgentOperation(
            "commands.list", .GET, "/api/v1/commands",
            summary: "Commands from Flimmer's own command catalogue (menus, ⌘K palette) that an agent may run, and those it may not. `title` and `group` are fixed English names for the API: they are the same whatever language Flimmer shows its menus in, so match on `name`, and do not expect `title` to be the menu item's text.",
            requires: .signedIn,
            example: .init(path: "/api/v1/commands", response: #"""
            {"commands":[{"available":true,"group":"View","name":"zoomToFit","needsProject":true,"title":"Zoom to Fit"},
                         {"available":false,"group":"Tools","name":"newStickyNote","needsProject":true,"reason":"read-only: the user can only view this project","reasonCode":"read_only","title":"New Sticky Note"}],
             "excluded":[{"name":"group","pendingOperation":"canvas.group","reason":"pending: not in the agent API yet; canvas.group will do it","reasonCode":"pending"},
                         {"name":"timelineToStart","operation":"timeline.seek","reason":"operation: an agent does it with timeline.seek","reasonCode":"operation"}]}
            """#)),
        AgentOperation(
            "commands.run", .POST, "/api/v1/commands/{name}",
            summary: "Runs a command as choosing it in the menu or palette would (opens a panel or sheet, switches view, …). It answers when what the command started has landed: after `refreshComments` the pins are loaded, after `newShot` the shot is made.",
            params: [AgentParam("name", .nonEmptyString, required: true, in: .path, "Command name from GET /api/v1/commands.")],
            requires: .signedIn,
            errors: ["404 `not_found`: no such command, or it is excluded for agents.",
                     "409 `not_available`: the command cannot run now; `reason` is the code of commands.list's `reasonCode` (`no_project`, `read_only`, `other_view`, …), asked again when it runs."],
            example: .init(path: "/api/v1/commands/zoomToFit", response: #"{"ran":"zoomToFit"}"#)),
        AgentOperation(
            "batch.run", .POST, "/api/v1/batch",
            summary: "Runs several operations in order. Stops at the first failing step.",
            params: [
                AgentParam("steps", .steps, required: true,
                           "Steps, each `{\"op\": \"<operation name>\", \"params\": {…}}`; `params` holds the operation's parameters, path parameters too. At most 50. Every step is checked before any runs: an unknown operation or parameter, a wrong type or a missing one is 400 `bad_request` with `error.step`, and nothing runs."),
                AgentParam("allowPaid", .boolean, "Applies to every step; must be true if any step is paid."),
                AgentParam("allowUnknownPrice", .boolean, "Applies to every paid step: must be true for a paid step whose price Flimmer does not know. The prices are checked before anything runs: without it, a batch with such a step is refused whole. Never remembered: send it in each batch that needs it."),
            ],
            errors: ["400 `bad_request`: a step is malformed (unknown operation or parameter, wrong type, a missing parameter); `error.step` is its index and nothing ran.",
                     "422 `step_failed`: a step failed while it ran; `error.step` is its index, `completed` lists the steps that ran.",
                     "402 `paid_not_allowed`: a step is paid and `allowPaid` is not true (nothing ran).",
                     "422 `unprocessable`, reason `unknown_price`: a step is paid, Flimmer does not know its price, and `allowUnknownPrice` is not true. Found BEFORE anything runs: `error.step` is the step's index, `completed` is empty, `model` names the model, and no step of the batch has started."],
            example: .init(path: "/api/v1/batch", body: #"""
            {"steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"canvas.addNote","params":{"text":"Scene 1","x":0,"y":0}}],
             "allowPaid":false}
            """#, response: #"""
            {"results":[{"index":0,"op":"mode.set","result":{"mode":"canvas"},"status":200},
                        {"index":1,"op":"canvas.addNote","result":{"node":{"id":"3b2a…"},"undo":{"method":"DELETE","path":"/api/v1/canvas/nodes/3b2a…"}},"status":200}]}
            """#),
            batchable: false),
        AgentOperation(
            "generate.queue", .POST, "/api/v1/generate",
            summary: "PAID. Queues an image or video generation through the prompt bar, with its current settings. Costs the user money. `allowPaid` does not mean \"whatever it costs\": when Flimmer does not know the price of the model that will run, the request is refused (422, reason `unknown_price`) unless it also has `\"allowUnknownPrice\": true`. The answer says the price in the family's shape: `\"price\": {\"amount\", \"currency\": \"USD\", \"per\", \"source\", \"asOf\"}` with `\"priceKnown\": true` (`amount` is for one `per`: an `image`, a `second` of film or a `clip`), and beside it `\"quantity\"` (how many of `per`: the number of images, the film's seconds, or 1 for a clip) and `\"total\": {\"amount\", \"currency\"}` (what they come to: `price.amount` × `quantity`, with its own currency); or `\"price\": null, \"priceKnown\": false`, and then no `quantity` and no `total` (nothing is summed that has no price). A number without a currency is never a price. The price is the one Flimmer's register states: the provider's own price page, read word for word (`\"source\"` the page's address, `asOf` the day it was read), the provider's own price list (`\"source\": \"fal-api\"` or `\"openrouter-api\"`, `asOf` the day the list was read) or the server operator's own entry (`\"source\": \"environment\"`, `\"asOf\": null`); any other price is unknown, and so is one the provider works out from tokens, compute time or an estimate. A price read on the provider's page also has `\"reckoning\": {\"rule\", \"parameters\"}` beside `total`: the provider's own words for how it bills, and what the price was worked out from (`unitPrice`, and as the rule needs `images`, `width`, `height`, `megapixels`, `billedMegapixels`, `seconds`, `includedSeconds`, `extraSeconds`, `extraPerSecond`, `upToSeconds`, `thenPerSecond`, `audio`, `resolution`, `referencePictures`); `per` can then also be `megapixel` (every started megapixel of the size asked for, a megapixel counted as 10^6 pixels: FLUX, Qwen, SD 3.5; fal does not define a megapixel, so `total` and `reckoning` then have `\"bound\": \"atMost\"`: the most it can cost, and the real price may be lower; where the page says nothing of rounding, SD 3.5, `reckoning` also has `\"unrounded\"`, the amount without rounding, while `total` is the bound) or a `clip` whose price covers its first seconds with each second after them extra (Kling: `total` is not `price.amount` × a quantity, and there is no `quantity`). A model whose page is for one way of calling it is priced only that way: FLUX Dev and Nano Banana without reference pictures, FLUX Kontext with one; the other way its price is unknown. Starts a job (202): poll it with `jobs.get`; once `done`, `result` has the new canvas nodes (`nodeIds`) and media `urls`. It can be canceled only while it waits in Flimmer's own queue (status `queued`).",
            params: [
                AgentParam("prompt", .nonEmptyString, required: true, "What to generate."),
                AgentParam("model", .nonEmptyString, "A model id the prompt bar offers; default: the one selected there."),
                AgentParam("generateAudio", .boolean, "Sound on (true) or off (false) for a video model whose sound can be turned off (Veo 3: `audioChoice` in the prompt bar's catalogue); default: the prompt bar's \"With Audio\", on unless the user turned it off. The price follows it ($0.40 or $0.20 a second for Veo 3: `reckoning.parameters.audio`). For any other model it is refused (400)."),
                AgentParam("allowPaid", .boolean, required: true, "Must be true. Only set it when the user asked for this generation."),
                AgentParam("allowUnknownPrice", .boolean, "Must be true when the price is not known in advance. Only set it when the user has accepted a price nobody can say beforehand. It applies to this request only: nothing is remembered for an agent."),
            ],
            paid: true, requires: .openProject,
            errors: ["402 `paid_not_allowed`: `allowPaid` is not true.",
                     "422 `unprocessable`: reason `unknown_price`: Flimmer does not know what the model costs (the server lists no price for it, or the prices are not read yet) and `allowUnknownPrice` is not true. Nothing was sent; `model` (beside `error`) names the model.",
                     "422 `unprocessable`: reason `missing_key`: the model's provider has no API key, so nothing was sent; `provider` (beside `error`) names it and `providers` lists every provider whose key would do. Only the user can add a key (`status.get` shows which there are).",
                     "409 `not_available`: the prompt bar cannot send (no model, read-only project).",
                     "400 `bad_request`: unknown model."],
            example: .init(path: "/api/v1/generate", body: #"{"prompt":"Foggy harbour at dawn","allowPaid":true}"#,
                           response: #"""
            {"job":{"id":"job-7c0e…","kind":"image","progress":0,"status":"running"},"mode":"image","model":"fal-ai/flux/dev",
             "price":{"amount":0.025,"currency":"USD","per":"image","source":"table","asOf":null},"priceKnown":true,
             "quantity":1,"total":{"amount":0.025,"currency":"USD"}}
            """#),
            startsJob: true),
        AgentOperation(
            "uploads.create", .POST, "/api/v1/uploads",
            summary: "Uploads a WAV file for a sibling plan (`audio.applySiblingPlan`): raw bytes in, an upload id out. WAV only: integer PCM, 16 or 24 bit, mono or stereo, 44.1 or 48 kHz, decided by the content, not the name (anything else: 415 `unsupported_media`). Send the file itself as the body (`Content-Type: audio/wav`) when it is at most `uploads.maxChunkBytes` (beside the list in GET /api/v1/operations); the answer is 201 with the upload `complete`. A larger file goes in chunks: this call with `bytes=<total>` and NO body opens an upload (201, `status: \"open\"`), `uploads.append` adds each chunk, `uploads.complete` closes it. Bodies are streamed to disk, never held in memory. An upload no plan has used is removed an hour after it was last written, and when Flimmer quits. Nothing is added to the project until a plan uses it.",
            params: [
                AgentParam("name", .nonEmptyString, required: true, in: .query, "The file's name, e.g. `berattare-jammer.wav`. Without the extension it is the new clip's name when the plan gives none."),
                AgentParam("bytes", .integer(1...Int(Int32.max) * 2), in: .query, "The file's whole size, to upload it in chunks: send no body with it."),
            ],
            requires: .openProject,
            errors: ["413 `too_large`: the body is over `uploads.maxChunkBytes` (send it in chunks), or `bytes` is over `uploads.maxBytes`.",
                     "415 `unsupported_media`: the body is not a WAV Flimmer takes.",
                     "507 `no_space`: the disk Flimmer writes uploads to is too full.",
                     "403 `forbidden`: the user only reads the open project."],
            example: .init(path: "/api/v1/uploads?name=berattare-jammer.wav", body: "<the WAV file's bytes, Content-Type: audio/wav>", response: #"""
            {"upload":{"bytes":555268,"expiresAt":"2026-11-17T21:04:00Z","format":{"bitDepth":24,"channels":1,"duration":3.85,"sampleRate":48000},
             "id":"up_7c2d9e0b41f84a6c9d3e5f10","name":"berattare-jammer.wav","received":555268,"sha256":"9f2c…","status":"complete"}}
            """#),
            batchable: false, rawBody: true, successStatus: 201),
        AgentOperation(
            "uploads.append", .PUT, "/api/v1/uploads/{id}",
            summary: "Adds the next chunk of an open upload: the body is the bytes (at most `uploads.maxChunkBytes`), `offset` the bytes received so far. A chunk at another offset is refused and changes nothing (reason `wrong_offset`, with `error.expected`).",
            params: [
                AgentParam("id", .nonEmptyString, required: true, in: .path, "Upload id from `uploads.create`."),
                AgentParam("offset", .integer(0...Int(Int32.max) * 2), required: true, in: .query, "Where the chunk goes: the bytes received so far."),
            ],
            errors: ["404 `not_found`: no such upload (or it expired).", "413 `too_large`: the chunk is too large, or would go past `bytes`.",
                     "422 `unprocessable`: reason `wrong_offset` (`error.expected` has the offset) or `upload_not_open`.",
                     "507 `no_space`: the disk is too full."],
            example: .init(path: "/api/v1/uploads/up_7c2d…?offset=0", body: "<up to maxChunkBytes of the file>", response: #"""
            {"upload":{"bytes":1036800044,"expiresAt":"2026-11-17T21:04:00Z","id":"up_7c2d…","name":"mix-jammer.wav","received":67108864,"sha256":null,"status":"open"}}
            """#),
            batchable: false, rawBody: true),
        AgentOperation(
            "uploads.complete", .POST, "/api/v1/uploads/{id}/complete",
            summary: "Closes an upload in chunks once every byte is there, and checks it is a WAV Flimmer takes (else 415 `unsupported_media`, and the upload is removed). The answer has its `sha256` and `format`.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Upload id from `uploads.create`.")],
            errors: ["404 `not_found`: no such upload.", "415 `unsupported_media`: not a WAV Flimmer takes.",
                     "422 `unprocessable`, reason `upload_incomplete`: bytes are missing (`error.received`, `error.expected`)."],
            example: .init(path: "/api/v1/uploads/up_7c2d…/complete", response: #"""
            {"upload":{"bytes":1036800044,"format":{"bitDepth":24,"channels":2,"duration":3600,"sampleRate":48000},"id":"up_7c2d…","status":"complete","sha256":"…"}}
            """#),
            batchable: false),
        AgentOperation(
            "uploads.get", .GET, "/api/v1/uploads/{id}",
            summary: "An upload: `status` (`open`, `complete`, or `used` by a plan), its bytes, `sha256` and `format` once complete, and when it is removed (`expiresAt`).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Upload id from `uploads.create`.")],
            errors: ["404 `not_found`: no such upload (or it expired)."],
            example: .init(path: "/api/v1/uploads/up_7c2d…", response: #"{"upload":{"bytes":555268,"id":"up_7c2d…","status":"complete"}}"#)),
        AgentOperation(
            "uploads.delete", .DELETE, "/api/v1/uploads/{id}",
            summary: "Removes an upload and its file (a plan can no longer use it).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Upload id from `uploads.create`.")],
            errors: ["404 `not_found`: no such upload."],
            example: .init(path: "/api/v1/uploads/up_7c2d…", response: #"{"deleted":"up_7c2d…"}"#),
            batchable: false),
        AgentOperation(
            "audio.applySiblingPlan", .POST, "/api/v1/audio/sibling-plan",
            summary: "Sound back from a sibling app (Jämmer's Send to Flimmer), as one plan. `mode: \"takes\"`: each `take` item becomes a new audio clip, a take of `clipId`: the uploaded file's own length, in-point 0, volume 1, fades 0, at the original's place unless `position` says otherwise, ON THE ORIGINAL'S TRACK and linked to it (`sourceTrackId`); the original is muted with its own flag, its volume, fades and trim untouched, and stays on the timeline. On a Flimmer server with take groups (collapsed takes), each take joins its line's take group instead: the whole chain of takes back to the root original (older takes too, also ones still heard) becomes one group named after that root (or keeps the group it has), the new take is its ACTIVE take and heard, and every other take of the line is muted with its flag, so only one take is heard; `clipId` may be any take of the line. `wouldMute` and `muted` then list the original AND every other take of the line that was heard (the group's previous active take may be another clip than `clipId`), and each take in `wouldCreate` and `created` has `takeGroupId` and `active: true` (two takes of one line in one plan: the last is active, the others `active: false` and muted). ⌘Z writes the group back exactly as it was before the plan (every take's mute and which one was active); when someone changed that group in Flimmer since, ⌘Z writes nothing at all, the step leaves the user's history and the job's `result.history` says `{\"state\":\"undoFailed\",\"reason\":\"stale\"}`. A cancel takes the group back too. A `new` item is a new free clip at `position.timelineOffset`, on `trackId` or a new track named after it. `trackSettings` set tracks' shared volume and mute. `listed` is shown to the user and changes nothing. `mode: \"mix\"`: one `mix` item, a new free clip at 0 on a new track (\"Jämmer-mix\"), nothing else changed. The WHOLE plan is checked before anything is written: the first problem refuses it with 422 and a `reason`, plus `error.item` (the index into `items`). `\"dryRun\": true` answers 200 at once with what would be made (`wouldCreate`, `wouldMute`, `wouldSetTracks`, `overlaps`: a new clip that would reach into another on its track, a warning only, with `\"sameTakeGroup\": true` when the other clip is a take of the same line, in the take group the new take joins, which is expected; `listed`, `warnings`), writes nothing and keeps the uploads. Otherwise 202 with a job (`jobs.get`; `jobs.cancel`): all or nothing. A failure or a cancel at any point takes back everything the plan had made, the way the user's ⌘Z takes a plan back (new clips and tracks removed, each original's mute and each track's settings as they were), and adds no undo step for it. The request under way when you cancel is finished first, so `jobs.cancel` answers once the plan is taken back: the job `canceled` (`failed` for a failure, with `error`) and `result` `{\"dryRun\":false,\"rolledBack\":true,\"nothingLeft\":true,\"left\":{\"created\":[],\"createdTracks\":[],\"muted\":[],\"setTracks\":[]}}`. When Flimmer's server refuses to take something back, `nothingLeft` is false, `left` names it in the shape of a finished plan (`created` with `clipId`, `createdTracks`, `muted`, `setTracks`), and `leftUndoStep: true` says it is one undo step in Flimmer (\"Requested by Jämmer\"), which the user's ⌘Z removes; Flimmer's window says so too. Nothing a plan made is ever left without an undo step. Nothing here is paid, so there is no `mayHaveBeenCharged`. Done, the job's `result` has `created` (with the new clips' `clipId`), `muted`, `setTracks`, `overlaps`, `listed`, `warnings`; the uploads are used up. It is ONE undo step in Flimmer, named after the sibling in the Edit menu (\"Undo Requested by Jämmer\", \"Ångra Begärt av Jämmer\" in the Swedish app): ⌘Z removes every new clip, puts each original's mute back as it was just before THIS plan (an original an earlier plan muted stays muted) and puts the track settings back as they were; ⇧⌘Z carries the plan out again with the SAME clip ids and the same ids for the tracks it made, each such track at the place it had (also when other tracks were added meanwhile). The redo does not need your uploads: at ⌘Z Flimmer's server keeps each new clip's sound for as long as the redo can happen (until the user does something else, closes the project or the history is cleared), so you may delete your uploads as soon as the job is `done`. What the user then did with the step is in the job's `result.history` while the job is kept: `{\"state\":\"undone\"}`, `{\"state\":\"redone\"}`, or, when it could not be done, `{\"state\":\"redoFailed\",\"reason\":\"file_not_kept\",\"message\":…}` (`state` also `undoFailed`, `reason` also `redo_failed` or `undo_failed`); the user is shown the reason in Flimmer too, and nothing was put back. Only the FIRST transcript you store with `audio.setTranscript` for each clip the plan made belongs to that step, and only when it comes with the same `X-Sibling` as the plan and nothing has happened in the user's undo history since the plan (no other change, undo or redo there). It does not depend on time; the job is `done` only once the step is there, so send the transcripts after `done`. ⌘Z then takes the clips and those first transcripts away together, and ⇧⌘Z puts both back on the same ids. A second transcript for the same clip, a transcript for a clip the plan did not make, and a transcript that comes after any other undo step are each an undo step of their own, also named after you (\"Undo Requested by Jämmer\"): one ⌘Z takes back exactly one of them. So send each clip's transcript once, right after `done`; a later correction is a separate step the user can undo on its own. The project and story ids come from the FCPXML export (exportVersion 2: `com.brattoo.flimmer.projectId`, `…storyId` on the sequence); there is never a fallback to whatever is open.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            params: [
                AgentParam("projectId", .nonEmptyString, required: true, "The project's id from the export (`com.brattoo.flimmer.projectId`); must be the project open in Flimmer."),
                AgentParam("storyId", .nonEmptyString, required: true, "The story the export was made from (`com.brattoo.flimmer.storyId`)."),
                AgentParam("exportVersion", .integer(1...99), required: true, "The export's `com.brattoo.flimmer.exportVersion`: 2."),
                AgentParam("mode", .oneOf(SiblingPlanRequest.Mode.allCases.map(\.rawValue)), required: true, "`takes` or `mix`."),
                AgentParam("dryRun", .boolean, "Check and answer what would happen, writing nothing (200)."),
                AgentParam("items", .schema(SiblingPlanRequest.itemsSchema), "The new clips (only changed clips are sent)."),
                AgentParam("trackSettings", .schema(SiblingPlanRequest.trackSettingsSchema), "Shared volume (0…1) and mute per track."),
                AgentParam("listed", .schema(SiblingPlanRequest.listedSchema), "What the sibling did that is not carried out (track changes, deleted clips, a video's own sound): shown to the user."),
            ],
            undoable: true, requires: .openProject,
            errors: ["422 `unprocessable` with `reason` and `error.item`: `wrong_project`, `wrong_story`, `unknown_clip`, `unknown_track` (`error.trackSetting` for a track setting), `clip_deleted` (removed in Flimmer after the export), `unknown_upload`, `upload_open`, `upload_used`, `duplicate_clip`, `wrong_position_kind` (clipRelativeOffset for a clip linked to a shot, timelineOffset for a free one), `locked_track`, `nothing_to_change` (no items and no trackSettings); `server_too_old` (the Flimmer server cannot take the files yet: it must be updated).",
                     "400 `bad_request`: an unknown field anywhere in the plan (named, with `error.item`), a wrong type, or an exportVersion other than 2.",
                     "403 `forbidden`: the user only reads the open project. 409 `not_available`: nobody signed in or no project open."],
            example: .init(path: "/api/v1/audio/sibling-plan", body: /* i18n:ok: the agent API's own English, never shown in Flimmer */ #"""
            {"projectId":"6f1c…","storyId":"7e21…","exportVersion":2,"mode":"takes","dryRun":true,
             "items":[{"kind":"take","clipId":"302b7fe1-…","uploadId":"up_a"},{"kind":"new","uploadId":"up_d","name":"Ny stråke","position":{"timelineOffset":3.0}}],
             "trackSettings":[{"trackId":"7d83…","volume":0.7,"muted":false}],"listed":[{"kind":"deleted","clipId":"…"}]}
            """#, response: /* i18n:ok: the agent API's own English, never shown in Flimmer */ #"""
            {"dryRun":true,"listed":[{"clipId":"…","kind":"deleted"}],"overlaps":[],"warnings":[],
             "wouldCreate":[{"active":true,"clipRelativeOffset":0.5,"duration":6.31,"item":0,"kind":"take","linkedShotId":"8a1f…","name":"berattare-jammer","newTrack":false,"takeGroupId":"302b7fe1-…","takeOf":"302b7fe1-…","timelineOffset":4.5,"trackId":"95563013-…","trackName":"Dialog"},
                            {"duration":12,"item":1,"kind":"new","name":"Ny stråke","newTrack":true,"takeOf":null,"timelineOffset":3,"trackId":null,"trackName":"Ny stråke"}],
             "wouldMute":["302b7fe1-…","a91c40d2-…"],"wouldSetTracks":[{"muted":false,"trackId":"7d83…","trackName":"Musik","volume":0.7}]}
            """#),
            batchable: false, startsJob: true),
        AgentOperation(
            "audio.getTranscript", .GET, "/api/v1/audio/{clipId}/transcript",
            summary: "The transcript stored for an audio clip of the open project: its words with times in seconds in the clip's own FILE (never on the timeline), its speakers, its `source` (who made it, and whether the sound left the Mac, `local`, and to which `provider`), whether a person corrected it in Flimmer (`edited`) and the file length it was made for (`media.duration`).",
            params: [AgentParam("clipId", .nonEmptyString, required: true, in: .path, "Audio clip id (com.brattoo.flimmer.clipId of the export, or `selection.audioClip.id`).")],
            requires: .openProject,
            errors: ["404 `not_found`: no such clip, or it has no transcript."],
            example: .init(path: "/api/v1/audio/302b7fe1-…/transcript", response: /* i18n:ok: the agent API's own English, never shown in Flimmer */ #"""
            {"transcript":{"edited":false,"language":"sv-SE","media":{"duration":6.31},"source":{"engine":"whisper","local":true,"model":"kb-whisper-large"},
             "speakers":[{"id":"s1","name":"Berättaren"}],"text":"God morgon.","words":[{"end":0.61,"speaker":"Berättaren","start":0.42,"text":"God"},{"end":1.1,"start":0.62,"text":"morgon."}]}}
            """#)),
        AgentOperation(
            "audio.setTranscript", .PUT, "/api/v1/audio/{clipId}/transcript",
            summary: "Stores the transcript of an audio clip's file (a sibling hands one over, e.g. after Send to Flimmer). `timeBase` must be `file`: seconds in the file Flimmer holds for the clip (convert from your own timeline first). `media.duration` must be within 0.05 s of Flimmer's file. `source` must say whether the sound left the Mac (`local`) and, when it did, to which `provider`: Flimmer shows it beside the transcript. A transcript a person corrected in Flimmer is replaced only with `replaceEdited: true`, and the user is told. One undo step in Flimmer (\"Requested by Jämmer\", \"Begärt av Jämmer\" in the Swedish app): ⌘Z puts the previous transcript back. Except right after your `audio.applySiblingPlan`: the FIRST transcript for each of the plan's new clips, with the same `X-Sibling`, while nothing else has happened in the user's undo history, is part of the plan's undo step; a second one for the same clip is a step of its own (see there). Nothing costs.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            params: [
                AgentParam("clipId", .nonEmptyString, required: true, in: .path, "Audio clip id."),
                AgentParam("projectId", .nonEmptyString, "The project's id (com.brattoo.flimmer.projectId); must be the open one."),
                AgentParam("timeBase", .string, required: true, "`file`: the times are seconds in the clip's own file (anything else is 422 `wrong_time_base`)."),
                AgentParam("language", .string, "BCP 47, e.g. `sv-SE`."),
                AgentParam("words", .schema(AgentTranscript.wordsSchema), required: true, "The words in order, each with `text`, `start`, `end` (seconds in the file), optional `confidence` and `speaker` (a name)."),
                AgentParam("speakers", .schema(AgentTranscript.speakersSchema), "The speakers' names."),
                AgentParam("text", .string, "The whole text; default: the words joined."),
                AgentParam("source", .schema(AgentTranscript.sourceSchema), required: true, "Who made it, and whether the sound left the Mac (`local`) and to which `provider`."),
                AgentParam("media", .schema(AgentTranscript.mediaSchema), required: true, "The file the words belong to: its `duration` (and `bytes`)."),
                AgentParam("edited", .boolean, "A person corrected these words in the sibling."),
                AgentParam("replaceEdited", .boolean, "Replace a transcript a person corrected in Flimmer (else 409 `not_available`, reason `edited_exists`)."),
            ],
            undoable: true, requires: .openProject,
            errors: ["422 `unprocessable`, reason `wrong_project`, `unknown_clip`, `clip_deleted`, `wrong_time_base`, `duration_mismatch` (`error.expected` is Flimmer's length), `words_out_of_range` or `words_not_ordered` (`error.word`).",
                     "409 `not_available`, reason `edited_exists`: a corrected transcript is stored and `replaceEdited` is not true.",
                     "413 `too_large`: more than `transcripts.maxWords` words (beside the list in GET /api/v1/operations).",
                     "400 `bad_request`: the words, speakers, source or media are not in the documented form, or `source.provider` is missing for sound that left the Mac.",
                     "403 `forbidden`: the user only views the project; 422 `server_too_old`: the Flimmer server has no transcripts."],
            example: .init(path: "/api/v1/audio/302b7fe1-…/transcript", body: #"""
            {"projectId":"6f1c…","timeBase":"file","language":"sv-SE","words":[{"text":"God","start":0.42,"end":0.61},{"text":"morgon.","start":0.62,"end":1.1}],
             "source":{"app":"jammer","engine":"whisper","model":"kb-whisper-large","local":true},"media":{"duration":6.31}}
            """#, response: #"{"transcript":{"id":"9c0d…","language":"sv-SE","replaced":false,"replacedEdited":false,"words":2}}"#),
            batchable: false),
        AgentOperation(
            "audio.deleteTranscript", .DELETE, "/api/v1/audio/{clipId}/transcript",
            summary: "Removes an audio clip's transcript. One undo step in Flimmer: ⌘Z puts it back.",
            params: [AgentParam("clipId", .nonEmptyString, required: true, in: .path, "Audio clip id.")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no such clip, or it has no transcript.", "403 `forbidden`: the user only views the project."],
            example: .init(path: "/api/v1/audio/302b7fe1-…/transcript", response: #"{"deleted":"9c0d…"}"#),
            batchable: false),
        AgentOperation(
            "assets.getTranscript", .GET, "/api/v1/assets/{assetId}/transcript",
            summary: "The transcript of a film's own sound: the same as `audio.getTranscript`, for a take's video (its asset). Times are seconds in the film's own FILE. The asset id is `films[].assetId` in `shots.list`.",
            params: [AgentParam("assetId", .nonEmptyString, required: true, in: .path, "The film's asset id (`films[].assetId` in `shots.list`).")],
            requires: .openProject,
            errors: ["404 `not_found`: no such film among the open project's takes, or it has no transcript."],
            example: .init(path: "/api/v1/assets/5c0d…/transcript", response: /* i18n:ok: the agent API's own English, never shown in Flimmer */ #"""
            {"transcript":{"assetId":"5c0d…","edited":false,"language":"sv-SE","media":{"duration":4.2},"source":{"engine":"whisper","local":true},
             "speakers":[],"text":"Vi går nu.","words":[{"end":0.5,"start":0.2,"text":"Vi"},{"end":0.8,"start":0.55,"text":"går"},{"end":1.2,"start":0.85,"text":"nu."}]}}
            """#)),
        AgentOperation(
            "assets.setTranscript", .PUT, "/api/v1/assets/{assetId}/transcript",
            summary: "Stores the transcript of a film's own sound (a take's video): the same body, checks and answer as `audio.setTranscript`. `timeBase` must be `file`: seconds in the film. `media.duration` must be within 0.05 s of the film's length. One undo step in Flimmer (\"Begärt av Jämmer\"). Nothing costs.",  // i18n:ok: the agent API's own English, never shown in Flimmer
            params: [
                AgentParam("assetId", .nonEmptyString, required: true, in: .path, "The film's asset id (`films[].assetId` in `shots.list`)."),
                AgentParam("projectId", .nonEmptyString, "The project's id; must be the open one."),
                AgentParam("timeBase", .string, required: true, "`file`: the times are seconds in the film's own file."),
                AgentParam("language", .string, "BCP 47, e.g. `sv-SE`."),
                AgentParam("words", .schema(AgentTranscript.wordsSchema), required: true, "The words in order, each with `text`, `start`, `end` (seconds in the film), optional `confidence` and `speaker`."),
                AgentParam("speakers", .schema(AgentTranscript.speakersSchema), "The speakers' names."),
                AgentParam("text", .string, "The whole text; default: the words joined."),
                AgentParam("source", .schema(AgentTranscript.sourceSchema), required: true, "Who made it, and whether the sound left the Mac (`local`) and to which `provider`."),
                AgentParam("media", .schema(AgentTranscript.mediaSchema), required: true, "The film the words belong to: its `duration` (and `bytes`)."),
                AgentParam("edited", .boolean, "A person corrected these words in the sibling."),
                AgentParam("replaceEdited", .boolean, "Replace a transcript a person corrected in Flimmer (else 409 `not_available`, reason `edited_exists`)."),
            ],
            undoable: true, requires: .openProject,
            errors: ["422 `unprocessable`, reason `wrong_project`, `unknown_asset` (no such film among the open project's takes), `no_video_audio` (the film has no sound), `wrong_time_base`, `duration_mismatch` (`error.expected` is the film's length), `words_out_of_range` or `words_not_ordered` (`error.word`).",
                     "409 `not_available`, reason `edited_exists`: a corrected transcript is stored and `replaceEdited` is not true.",
                     "413 `too_large`: more than `transcripts.maxWords` words.",
                     "400 `bad_request`: the words, speakers, source or media are not in the documented form.",
                     "403 `forbidden`: the user only views the project; 422 `server_too_old`: the Flimmer server has no transcripts."],
            example: .init(path: "/api/v1/assets/5c0d…/transcript", body: #"""
            {"timeBase":"file","language":"sv-SE","words":[{"text":"Vi","start":0.2,"end":0.5}],"source":{"app":"jammer","engine":"whisper","local":true},"media":{"duration":4.2}}
            """#, response: #"{"transcript":{"assetId":"5c0d…","id":"7e21…","language":"sv-SE","replaced":false,"replacedEdited":false,"words":1}}"#),
            batchable: false),
        AgentOperation(
            "assets.deleteTranscript", .DELETE, "/api/v1/assets/{assetId}/transcript",
            summary: "Removes the transcript of a film's own sound. One undo step in Flimmer: ⌘Z puts it back.",
            params: [AgentParam("assetId", .nonEmptyString, required: true, in: .path, "The film's asset id.")],
            undoable: true, requires: .openProject,
            errors: ["404 `not_found`: no such film, or it has no transcript.", "403 `forbidden`: the user only views the project."],
            example: .init(path: "/api/v1/assets/5c0d…/transcript", response: #"{"deleted":"7e21…"}"#),
            batchable: false),
        AgentOperation(
            "jobs.list", .GET, "/api/v1/jobs",
            summary: "Every job Flimmer still keeps, newest first: the queued and running ones, and the finished ones (`done` with `result`, `failed` with `error`, `canceled`) for 30 minutes after they finished, at most the 50 most recent. Read a result afterwards here when you do not have the job's id (`jobs.get` needs it), e.g. what a sibling plan made: its `result.created` with each new clip's `clipId`. Each job as `jobs.get` answers it, with `createdAt` and, once finished, `finishedAt` (ISO 8601).",
            errors: [],
            example: .init(path: "/api/v1/jobs", response: #"""
            {"jobs":[{"id":"job-7c0e…","kind":"siblingPlan","progress":1,"status":"done","createdAt":"2026-11-18T07:31:40Z","finishedAt":"2026-11-18T07:31:52Z",
             "result":{"dryRun":false,"created":[{"item":0,"kind":"take","clipId":"58f3bc93-…","takeOf":"469e1bae-…","trackName":"Dialog"}],
              "muted":["469e1bae-…"],"setTracks":[],"overlaps":[],"listed":[],"warnings":[]}}]}
            """#)),
        AgentOperation(
            "jobs.get", .GET, "/api/v1/jobs/{id}",
            summary: "The state of a job started by a 202 answer: `queued`, `running`, `done` (with `result`), `failed` (with `error`) or `canceled`. Poll it every 2 seconds or so. Beside a result's `urls` (each as it is stored) stands `media`: one object per address, in the same order, with `url` (the same stored address), `mediaPath` (the own file's path, or null for a file that is not the server's own) and `mediaUrl` (where `media.get` returns its bytes; null exactly when the path is).",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Job id from the 202 answer (`job.id`).")],
            errors: ["404 `not_found`: no job with that id, or it finished more than 30 minutes ago (at most the last 50 finished jobs are kept)."],
            example: .init(path: "/api/v1/jobs/job-7c0e…", response: #"""
            {"job":{"id":"job-7c0e…","kind":"image","progress":1,"status":"done",
             "result":{"generationId":"9d4b…","nodeIds":["gen-9d4b…-0"],"urls":["http://localhost:3001/uploads/generated/9d4b….png"],
              "media":[{"url":"http://localhost:3001/uploads/generated/9d4b….png","mediaPath":"/uploads/generated/9d4b….png",
                        "mediaUrl":"http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F9d4b….png"}]}}}
            """#)),
        AgentOperation(
            "jobs.cancel", .DELETE, "/api/v1/jobs/{id}",
            summary: "Cancels a queued or running job and answers it with status `canceled`. A generation waiting in Flimmer's own queue is never sent. One already with the AI service is canceled by Flimmer's server, which asks the service to stop where the service has a way (fal's queue) and otherwise stops waiting; nothing that arrives after the cancel becomes a result. A canceled generation's `result.mayHaveBeenCharged` says whether it may have been charged (true unless it never reached the service, or the service said it never ran). A sibling plan (`audio.applySiblingPlan`) is taken back before the answer: everything it had made goes, the way ⌘Z takes a plan back, with no undo step for it, and `result` says `rolledBack: true` with `nothingLeft` and `left` (what Flimmer's server refused to take back, then one undo step of its own, `leftUndoStep: true`); see there.",
            params: [AgentParam("id", .nonEmptyString, required: true, in: .path, "Job id from the 202 answer (`job.id`).")],
            errors: ["404 `not_found`: no job with that id (or it has expired).",
                     "409 `not_available`: the job has already finished (its final state is under `job`), or its work cannot be stopped (now): a generation that is storing its result, or a server too old to cancel one (also with `job`). A generation being sent this very moment is canceled: Flimmer sends the cancel as soon as its server has the job."],
            example: .init(path: "/api/v1/jobs/job-7c0e…", response: #"""
            {"job":{"id":"job-7c0e…","kind":"image","progress":0.4,"status":"canceled","result":{"mayHaveBeenCharged":true}}}
            """#)),
    ]
}
