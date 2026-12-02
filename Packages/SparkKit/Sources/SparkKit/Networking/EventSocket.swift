import Foundation

/// Payload of `generation:completed`.
public struct GenerationCompleted: Decodable, Sendable {
    public struct Image: Decodable, Sendable {
        public var url: String
        public var width: Double?
        public var height: Double?
        public var seed: JSONValue?
        /// Step label for workflow images ("Wide shot", …).
        public var label: String?

        public init(url: String, width: Double?, height: Double?, seed: JSONValue?, label: String? = nil) {
            self.url = url
            self.width = width
            self.height = height
            self.seed = seed
            self.label = label
        }
    }
    public struct Video: Decodable, Sendable {
        public var url: String
        public var width: Double?
        public var height: Double?
        public var duration: Double?
        public var thumbnailUrl: String?
    }

    public var generationId: String
    public var generationType: String?
    public var assets: [String]?
    public var images: [Image]?
    public var video: Video?
    public var model: String?
    public var provider: String?
    public var prompt: String?
    public var negativePrompt: String?
    public var stylePreset: String?
    public var seed: JSONValue?
    public var referenceImageUrls: [String]?
    public var cost: Double?
    public var userId: String?
    public var userName: String?
    public var createdAt: String?
    public var isWorkflow: Bool?
    public var workflowType: String?
    public var groupLabel: String?
    public var sourceNodeId: String?

    public init(generationId: String, generationType: String? = nil, assets: [String]? = nil,
                images: [Image]? = nil, video: Video? = nil, model: String? = nil, provider: String? = nil,
                prompt: String? = nil) {
        self.generationId = generationId
        self.generationType = generationType
        self.assets = assets
        self.images = images
        self.video = video
        self.model = model
        self.provider = provider
        self.prompt = prompt
    }
}

public enum ServerEvent: Sendable {
    case generationStarted(id: String)
    case generationProgress(id: String, progress: Double?, message: String?)
    case generationCompleted(GenerationCompleted)
    case generationFailed(id: String, error: String)
    case shotCreated(Shot)
    case shotUpdated(Shot)
    case presence([PresenceUser])
    case upscaleCompleted(jobId: String, url: String, width: Double?, height: Double?, originalUrl: String?)
    case upscaleFailed(jobId: String, error: String)
    /// `generation:canceled` (`generationId`) or `upscale:canceled` (`jobId`): someone cancelled
    /// the job (`DELETE /api/jobs/:id`). `mayHaveBeenCharged`: the provider had been sent it and
    /// did not say that it never ran; nil from a server that does not say.
    case jobCanceled(id: String, mayHaveBeenCharged: Bool?)
    case notification(AppNotification)
    case teamChat(TeamChatMessage)
    case connectionChanged(isConnected: Bool)
    /// `comfyui:*` progress/completion events from the ComfyUI bridge.
    case comfyUI(ComfyUIEvent)
    /// `comment:created|updated|resolved|deleted` for comments in the user's projects.
    case comment(CommentEvent)
    /// `asset:analyzed`: the server described an image (vision analysis); canvas nodes that
    /// show `imageURL` get `aiDescription` / `aiKeywords`.
    case assetAnalyzed(imageURL: String, description: String, keywords: [String])
    /// `render:progress|complete|error` from a timeline render.
    case render(RenderEvent)
    /// `audio:changed`: someone added, moved, trimmed, mixed or removed an audio clip.
    case audioChanged(projectId: String)
    /// `clips:changed`: a shot's clips or takes changed (split, slip, length, takes).
    case clipsChanged(projectId: String, shotId: String, sceneId: String)
    /// The project's timeline tracks changed (added, removed, renamed, reordered, muted,
    /// locked, volume); clips may have moved between them.
    case tracksChanged(projectId: String)
    /// Shots moved (also between scenes), were deleted or restored, or scenes were reordered.
    case shotsChanged(projectId: String, sceneIds: [String])
    /// `assets:changed`: assets of the workspace went to the trash or came back
    /// (`change`: `trashed` | `restored`).
    case assetsChanged(workspaceId: String, assetIds: [String], change: String)
    /// `project:updated`: the project's name, description or format changed. `format` is nil
    /// when the event carries none (a server from before the setting).
    case projectUpdated(projectId: String, format: ProjectFormat?)
    /// `structure:trashed` / `structure:restored`: a story or a scene went to the project's
    /// trash, or came back, and who did it (sent beside `shots:changed`).
    case structureTrash(StructureTrashChange)
    /// `project:trashed` / `project:restored`: the whole project went to the arbetsyta's
    /// trash, or came back, and who did it (`ProjectTrashChange`).
    case projectTrash(ProjectTrashChange)
    /// `project:access-removed` (block 403→404): the signed-in user was taken out of a project,
    /// sent to them alone, at once (`ProjectAccessRemoved`). An older server never sends it.
    case projectAccessRemoved(ProjectAccessRemoved)
    case other(type: String)
}

/// The user was taken out of a project (`project:access-removed`): which, in which workspace, its
/// name, and who did it. The user knew the project and its owner, so the names say nothing new.
public struct ProjectAccessRemoved: Sendable, Equatable {
    public var projectId: String
    public var workspaceId: String
    public var name: String
    public var byUserId: String
    public var byName: String

    public init(projectId: String, workspaceId: String = "", name: String = "", byUserId: String = "", byName: String = "") {
        self.projectId = projectId
        self.workspaceId = workspaceId
        self.name = name
        self.byUserId = byUserId
        self.byName = byName
    }
}

/// A story or a scene that someone put in the project's trash, or restored from it.
public struct StructureTrashChange: Sendable, Equatable {
    public enum Kind: String, Sendable, Decodable { case story, scene }
    public var projectId: String
    /// False: it went to the trash. True: it came back.
    public var restored: Bool
    public var kind: Kind
    public var id: String
    public var name: String
    /// The scene itself, or the story's scenes that went (or came back) with it.
    public var sceneIds: [String]
    public var byUserId: String
    /// The name of who did it; empty when the server did not say.
    public var byName: String

    public init(projectId: String, restored: Bool = false, kind: Kind, id: String, name: String = "", sceneIds: [String],
                byUserId: String = "", byName: String = "") {
        self.projectId = projectId
        self.restored = restored
        self.kind = kind
        self.id = id
        self.name = name
        self.sceneIds = sceneIds
        self.byUserId = byUserId
        self.byName = byName
    }

    /// What the user who had it open is told: "Scenen togs bort av Anna. Den ligger i papperskorgen."
    public var removedText: String {
        let who = byName.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .story { return who.isEmpty ? L("structure.removed.story.bySomeone") : L("structure.removed.story.by", who) }
        return who.isEmpty ? L("structure.removed.scene.bySomeone") : L("structure.removed.scene.by", who)
    }
}

/// Workspace event stream (`/ws/events`). Reconnects with jittered backoff (the web client
/// never does), refreshes the access token when the server closes with 4001, and pings so a
/// silently dead connection is noticed. One socket fans out to any number of subscribers.
///
/// Events sent while the socket was down are lost, so every subscriber gets
/// `.connectionChanged(isConnected: true)` after each (re)connect and should refresh the
/// state it keeps from events.
public final class EventSocket: @unchecked Sendable {
    private var subscribers: [UUID: AsyncStream<ServerEvent>.Continuation] = [:]
    private var isConnected = false
    private let api: APIClient
    private let workspaceId: String
    private let session: URLSession
    private let lock = NSLock()
    private var loop: Task<Void, Never>?
    /// Seconds between pings; a ping that isn't answered within the same time reconnects
    /// (`WebSocketKeepAlive.Timing.events`).
    static let pingInterval: Double = 25

    public init(api: APIClient, workspaceId: String, session: URLSession? = nil) {
        self.api = api
        self.workspaceId = workspaceId
        self.session = session ?? api.secretSession
    }

    public func start() {
        lock.withLock {
            guard loop == nil else { return }
            loop = Task { [weak self] in await self?.run() }
        }
    }

    public func stop() {
        let subs = lock.withLock {
            loop?.cancel()
            loop = nil
            defer { subscribers = [:] }
            return subscribers.values
        }
        subs.forEach { $0.finish() }
    }

    /// A new stream of events. It starts with the current connection state and finishes
    /// when the socket is stopped or the consumer stops iterating.
    public func subscribe() -> AsyncStream<ServerEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: ServerEvent.self, bufferingPolicy: .unbounded)
        let id = UUID()
        let connected = lock.withLock {
            subscribers[id] = continuation
            return isConnected
        }
        continuation.yield(.connectionChanged(isConnected: connected))
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { _ = self?.subscribers.removeValue(forKey: id) }
        }
        return stream
    }

    private func emit(_ event: ServerEvent) {
        let subs = lock.withLock {
            if case .connectionChanged(let c) = event { isConnected = c }
            return Array(subscribers.values)
        }
        subs.forEach { $0.yield(event) }
    }

    private func run() async {
        var attempt = 0
        var forceRefresh = false
        while !Task.isCancelled {
            var task: URLSessionWebSocketTask?
            var keepAlive: Task<Void, Never>?
            var connectedAt: ContinuousClock.Instant?
            defer { keepAlive?.cancel() }
            do {
                let token = try await api.freshAccessToken(forceRefresh: forceRefresh)
                forceRefresh = false
                guard var comps = api.webSocketURL(path: "/ws/events").flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
                else { return }
                // The events socket only accepts the token as a query parameter.
                comps.queryItems = [URLQueryItem(name: "token", value: token), URLQueryItem(name: "workspaceId", value: workspaceId)]
                var request = URLRequest(url: comps.url!)
                api.prepare(&request)
                let ws = session.webSocketTask(with: request)
                task = ws
                ws.resume()
                try await ws.send(.string(#"{"type":"subscribe","workspaceId":"\#(workspaceId)"}"#))
                emit(.connectionChanged(isConnected: true))
                connectedAt = .now
                keepAlive = Task { await Self.keepAlive(ws) }
                while !Task.isCancelled {
                    let message = try await ws.receive()
                    attempt = 0     // a connection that delivers resets the backoff
                    let data: Data
                    switch message {
                    case .string(let s): data = Data(s.utf8)
                    case .data(let d): data = d
                    @unknown default: continue
                    }
                    if let event = Self.decode(data) { emit(event) }
                }
            } catch let error as APIError where error == .unauthorized {
                emit(.connectionChanged(isConnected: false))
                return
            } catch {
                if task?.closeCode.rawValue == 4001 { forceRefresh = true }
            }
            keepAlive?.cancel()
            task?.cancel(with: .goingAway, reason: nil)
            emit(.connectionChanged(isConnected: false))
            guard !Task.isCancelled else { return }
            // So does one that stayed up for a while (a quiet workspace sends nothing). A
            // socket the server closes straight away keeps backing off.
            if let connectedAt, ContinuousClock.now - connectedAt > .seconds(30) { attempt = 0 }
            attempt += 1
            await ReconnectBackoff.sleep(attempt: attempt)
        }
    }

    /// Pings until cancelled (`WebSocketKeepAlive`, every `pingInterval`): a failed or unanswered ping
    /// cancels the socket, which makes the pending `receive()` throw and the run loop reconnect.
    private static func keepAlive(_ ws: URLSessionWebSocketTask) async {
        await WebSocketKeepAlive.run(ws, .events)
    }

    static func decode(_ data: Data) -> ServerEvent? {
        struct Frame: Decodable { let type: String }
        struct Payload<T: Decodable>: Decodable { let payload: T }
        struct IDPayload: Decodable {
            let generationId: String; let progress: Double?; let message: String?; let error: String?
            /// With a failure: the server's code for it, and the provider of a provider's error.
            let code: String?; let provider: String?
            let completedSteps: Double?; let totalSteps: Double?; let stepLabel: String?
        }
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data) else { return nil }
        func ids() -> IDPayload? { (try? JSONDecoder().decode(Payload<IDPayload>.self, from: data))?.payload }
        switch frame.type {
        case "generation:started":
            return ids().map { .generationStarted(id: $0.generationId) }
        case "generation:progress":
            return ids().map { p in
                // Workflows report steps instead of a fraction.
                if let done = p.completedSteps, let total = p.totalSteps, total > 0 {
                    return .generationProgress(id: p.generationId, progress: done / total,
                                               message: p.stepLabel.map { "\(Int(done))/\(Int(total)) · \($0)" } ?? "\(Int(done))/\(Int(total))")
                }
                return .generationProgress(id: p.generationId, progress: p.progress, message: p.message)
            }
        case "generation:completed":
            return (try? JSONDecoder().decode(Payload<GenerationCompleted>.self, from: data)).map { .generationCompleted($0.payload) }
        case "generation:failed":
            // Looked up on the code, like an HTTP error; the server's words when it sends none.
            return ids().map { .generationFailed(id: $0.generationId, error: ServerErrorText.jobFailure(error: $0.error ?? L("eventSocket.unknownError"), code: $0.code, provider: $0.provider)) }
        case "upscale:completed":
            struct U: Decodable { let jobId: String; let url: String; let width: Double?; let height: Double?; let originalUrl: String? }
            return (try? JSONDecoder().decode(Payload<U>.self, from: data)).map {
                .upscaleCompleted(jobId: $0.payload.jobId, url: $0.payload.url, width: $0.payload.width,
                                  height: $0.payload.height, originalUrl: $0.payload.originalUrl)
            }
        case "upscale:failed":
            struct F: Decodable { let jobId: String; let error: String? }
            return (try? JSONDecoder().decode(Payload<F>.self, from: data)).map { .upscaleFailed(jobId: $0.payload.jobId, error: $0.payload.error ?? L("eventSocket.upscaleFailed")) }
        case "generation:canceled", "upscale:canceled":
            struct C: Decodable { let generationId: String?; let jobId: String?; let mayHaveBeenCharged: Bool? }
            guard let c = (try? JSONDecoder().decode(Payload<C>.self, from: data))?.payload, let id = c.generationId ?? c.jobId else { return nil }
            return .jobCanceled(id: id, mayHaveBeenCharged: c.mayHaveBeenCharged)
        case "asset:analyzed":
            struct A: Decodable { let imageUrl: String; let aiDescription: String; let aiKeywords: [String]? }
            return (try? JSONDecoder().decode(Payload<A>.self, from: data)).map {
                .assetAnalyzed(imageURL: $0.payload.imageUrl, description: $0.payload.aiDescription,
                               keywords: $0.payload.aiKeywords ?? [])
            }
        case "presence:update":
            struct P: Decodable { let users: [PresenceUser] }
            return (try? JSONDecoder().decode(Payload<P>.self, from: data)).map { .presence($0.payload.users) }
        case "shot:created", "shot:updated":
            struct ShotPayload: Decodable { let shot: Shot }
            guard let shot = (try? APIClient.decoder.decode(Payload<ShotPayload>.self, from: data))?.payload.shot else { return nil }
            return frame.type == "shot:created" ? .shotCreated(shot) : .shotUpdated(shot)
        case "audio:changed":
            struct A: Decodable { let projectId: String }
            return (try? JSONDecoder().decode(Payload<A>.self, from: data)).map { .audioChanged(projectId: $0.payload.projectId) }
        case "clips:changed":
            struct C: Decodable { let projectId: String; let shotId: String; let sceneId: String }
            return (try? JSONDecoder().decode(Payload<C>.self, from: data)).map {
                .clipsChanged(projectId: $0.payload.projectId, shotId: $0.payload.shotId, sceneId: $0.payload.sceneId)
            }
        case "tracks:changed":
            struct T: Decodable { let projectId: String }
            return (try? JSONDecoder().decode(Payload<T>.self, from: data)).map { .tracksChanged(projectId: $0.payload.projectId) }
        case "shots:changed":
            struct C: Decodable { let projectId: String; let sceneIds: [String]? }
            return (try? JSONDecoder().decode(Payload<C>.self, from: data)).map {
                .shotsChanged(projectId: $0.payload.projectId, sceneIds: $0.payload.sceneIds ?? [])
            }
        case "structure:trashed", "structure:restored":
            struct By: Decodable { let userId: String?; let name: String? }
            struct C: Decodable { let projectId: String; let kind: StructureTrashChange.Kind; let id: String; let name: String?; let sceneIds: [String]?; let by: By? }
            let restored = frame.type == "structure:restored"
            return (try? JSONDecoder().decode(Payload<C>.self, from: data)).map { decoded in
                let c = decoded.payload
                return .structureTrash(StructureTrashChange(projectId: c.projectId, restored: restored, kind: c.kind, id: c.id,
                                                            name: c.name ?? "", sceneIds: c.sceneIds ?? [], byUserId: c.by?.userId ?? "", byName: c.by?.name ?? ""))
            }
        case "project:trashed", "project:restored":
            struct By: Decodable { let userId: String?; let name: String? }
            struct C: Decodable { let projectId: String; let name: String?; let by: By? }
            let restored = frame.type == "project:restored"
            return (try? JSONDecoder().decode(Payload<C>.self, from: data)).map { decoded in
                let c = decoded.payload
                return .projectTrash(ProjectTrashChange(projectId: c.projectId, restored: restored, name: c.name ?? "",
                                                        byUserId: c.by?.userId ?? "", byName: c.by?.name ?? ""))
            }
        case "project:access-removed":
            struct By: Decodable { let userId: String?; let name: String? }
            struct C: Decodable { let projectId: String; let workspaceId: String?; let name: String?; let by: By? }
            return (try? JSONDecoder().decode(Payload<C>.self, from: data)).map { decoded in
                let c = decoded.payload
                return .projectAccessRemoved(ProjectAccessRemoved(projectId: c.projectId, workspaceId: c.workspaceId ?? "", name: c.name ?? "",
                                                                  byUserId: c.by?.userId ?? "", byName: c.by?.name ?? ""))
            }
        case "assets:changed":
            struct A: Decodable { let workspaceId: String; let assetIds: [String]?; let change: String? }
            return (try? JSONDecoder().decode(Payload<A>.self, from: data)).map {
                .assetsChanged(workspaceId: $0.payload.workspaceId, assetIds: $0.payload.assetIds ?? [], change: $0.payload.change ?? "")
            }
        case "project:updated":
            struct Row: Decodable { let fpsNum: Int?; let fpsDen: Int?; let frameWidth: Int?; let frameHeight: Int? }
            struct P: Decodable { let projectId: String; let project: Row? }
            return (try? JSONDecoder().decode(Payload<P>.self, from: data)).map { frame in
                let row = frame.payload.project
                let format = row.flatMap { r in
                    r.fpsNum != nil && r.frameWidth != nil
                        ? ProjectFormat(fpsNum: r.fpsNum, fpsDen: r.fpsDen, frameWidth: r.frameWidth, frameHeight: r.frameHeight) : nil
                }
                return .projectUpdated(projectId: frame.payload.projectId, format: format)
            }
        case "notification:new":
            return (try? APIClient.decoder.decode(Payload<AppNotification>.self, from: data)).map { .notification($0.payload) }
        case "chat:message", "chat:alert":
            return (try? APIClient.decoder.decode(Payload<TeamChatMessage>.self, from: data)).map { .teamChat($0.payload) }
        case let t where t.hasPrefix("comment:"):
            return CommentEvent.decode(type: t, data: data).map { .comment($0) } ?? .other(type: t)
        case let t where t.hasPrefix("render:"):
            return RenderEvent.decode(type: t, data: data).map { .render($0) } ?? .other(type: t)
        case let t where t.hasPrefix("comfyui:"):
            return ComfyUIEvent.decode(data).map { .comfyUI($0) } ?? .other(type: t)
        default:
            return .other(type: frame.type)
        }
    }
}
