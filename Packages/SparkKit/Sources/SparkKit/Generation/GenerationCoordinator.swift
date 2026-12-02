import Foundation
import CoreGraphics
import Observation

/// Runs AI generations started from this client and places their results on the canvas.
///
/// The server never creates canvas nodes; clients do. Web clients add *every* completion in
/// the workspace to whatever canvas is open; the native client only places generations it
/// started itself, using the same node ids (`gen-<id>-<i>`, `gen-video-<id>`) so a result
/// placed by a web client in the same project is never duplicated.
@MainActor
@Observable
public final class GenerationCoordinator {
    public enum Kind: Sendable { case image, video, workflow, upscale, lipsync }

    public enum Status: Sendable, Equatable {
        /// Waiting in this client's queue; nothing has been sent to the server yet.
        case queued
        case submitting
        case processing(progress: Double?, message: String?)
        case completed
        case failed(String)
        /// Cancelled by someone (`cancel(_:)`, or another client). `mayHaveBeenCharged`: it had
        /// been sent to the AI service, which did not say that it never ran (the server's
        /// `DELETE /api/jobs/:id`). False for one cancelled while it waited in this client's queue.
        case canceled(mayHaveBeenCharged: Bool)

        public var isCanceled: Bool {
            if case .canceled = self { return true }
            return false
        }

        /// Completed, failed or cancelled: the job will not change again.
        public var isFinished: Bool {
            switch self {
            case .completed, .failed, .canceled: true
            case .queued, .submitting, .processing: false
            }
        }
    }

    /// What `cancel(_:)` did.
    public enum CancelOutcome: Sendable, Equatable {
        case canceled(mayHaveBeenCharged: Bool)
        /// It had already finished (or was storing its result): it stays as it is.
        case finished
        /// It is being sent to the server and has no id there yet. It is cancelled here at once, and
        /// at the server (`DELETE /api/jobs/:id`) as soon as the server has answered with its id.
        case notYet
        /// This kind of job cannot be cancelled (a quick action), or the server is too old.
        case unsupported
        /// The cancel could not be sent; the message says why.
        case failed(String)
    }

    public struct Job: Identifiable, Sendable {
        public let localID = UUID()
        public var generationId: String?
        public var kind: Kind
        public var prompt: String
        /// What the user typed in the prompt bar for this job, before the style and the camera
        /// were added (nil for jobs not started from the bar): a failed job gives it back.
        public var typedPrompt: String?
        public var status: Status
        public var startedAt: Date
        /// World point the results are centred on.
        public var anchor: CGPoint
        /// Requested size, used when the result doesn't report dimensions.
        public var requestedSize: CGSize
        /// Workflow: the node the results are laid out under. Upscale: the node to replace.
        public var targetNodeId: String?
        /// Once completed: the canvas nodes the result was placed as (`gen-<id>-<i>`, `gen-video-<id>`).
        public var resultNodeIds: [String] = []
        /// Once completed: the result's media URLs, as the server serves them.
        public var resultURLs: [String] = []
        /// Why the last cancel did not go through (shown under the row until the job ends).
        public var cancelProblem: String?
        /// What was selected on the board when the job started: a result that lands later
        /// selects itself only if the selection is still this (or empty) and no drag is on.
        public var selectionAtStart: Set<String> = []
        public var id: UUID { localID }
    }

    public private(set) var jobs: [Job] = []
    /// The last result that landed while the user was dragging or had selected something else,
    /// so it did not take the selection (empty: none).
    public var landedOutOfSelection: Set<String> = []
    public private(set) var eventsConnected = false
    /// When the server last answered anything: an event, a poll's answer (a refusal too), a job's id.
    @ObservationIgnored private var lastHeard = Date()
    /// How long the server may be silent before a job that is polled and gets no answer fails
    /// (`generation.serverSilent`), instead of waiting the 15 minutes of a job the server says is
    /// still running. A long generation is never cut short by it: while it
    /// runs the server answers the polls ("processing"), and every answer counts.
    @ObservationIgnored public var silenceLimit: TimeInterval = 120
    /// How often the jobs are checked (`pollStaleJobs`), and a poll's own time limit.
    @ObservationIgnored public var pollInterval: Duration = .seconds(4)
    @ObservationIgnored public var pollTimeout: TimeInterval = 20
    /// While paused, queued image and video generations are held back (see `pauseQueue()`).
    public private(set) var queuePaused = false

    /// Like the web client's queue (`processQueue` in `generationStore.ts`): at most this many
    /// prompt-bar generations of each kind are with the server at a time; the rest wait.
    public static let maxConcurrentImages = 2
    public static let maxConcurrentVideos = 1

    private typealias Send = @Sendable () async throws -> GenerationStarted
    /// The request of each queued job, sent when it gets a slot.
    @ObservationIgnored private var queuedSends: [UUID: Send] = [:]
    /// Jobs that went through the queue; only these occupy its slots.
    @ObservationIgnored private var queueStarted: Set<UUID> = []

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let canvas: CanvasModel
    @ObservationIgnored private let events: EventSocket?
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Completions that arrived before our POST returned their generation id.
    /// Called with the shot id when a lipsync this client started has finished (the server
    /// has added the result as a take).
    @ObservationIgnored public var onLipsyncCompleted: ((String?) -> Void)?
    @ObservationIgnored private var early: [String: (ServerEvent, Date)] = [:]
    /// The open project: its jobs are re-attached after an app or server restart.
    @ObservationIgnored private let projectId: String?
    @ObservationIgnored private var reattachTask: Task<Void, Never>?

    /// Whether the server cancels a running job (`ServerInfo.jobCancel`). Replaced in tests.
    @ObservationIgnored public var serverCancelsJobs: @MainActor () async -> Bool
    /// Whether the server cancels a running workflow (`ServerRunFlags.workflowCancel`).
    /// Replaced in tests.
    @ObservationIgnored public var serverCancelsWorkflows: @MainActor () async -> Bool

    public init(api: APIClient, canvas: CanvasModel, events: EventSocket?, projectId: String? = nil) {
        self.serverCancelsJobs = { (try? await api.account())?.server?.jobCancel == true }
        self.serverCancelsWorkflows = { await api.serverRunFlags()?.workflowCancel == true }
        self.api = api
        self.canvas = canvas
        self.events = events
        self.projectId = projectId
    }

    public func start() {
        guard listenTask == nil else { return }
        if let events {
            events.start()
            let stream = events.subscribe()
            listenTask = Task { [weak self] in
                for await event in stream { self?.handle(event) }
            }
        }
        let interval = pollInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                await self?.pollStaleJobs()
            }
        }
    }

    public func stop() {
        listenTask?.cancel()
        pollTask?.cancel()
        reattachTask?.cancel()
        listenTask = nil
        pollTask = nil
        reattachTask = nil
        events?.stop()
    }

    public var activeCount: Int {
        jobs.filter { !$0.status.isFinished }.count
    }

    // MARK: Starting

    /// Returns the job's id in `jobs` (it may still be queued, or already have failed).
    @discardableResult
    public func generateImage(_ request: ImageGenerationRequest, anchor: CGPoint, typed: String? = nil) async -> Job.ID {
        await submit(kind: .image, prompt: request.prompt, typed: typed, anchor: anchor,
                     size: CGSize(width: request.width, height: request.height)) { [api] in
            try await api.generateImage(request)
        }
    }

    /// Returns the job's id in `jobs` (it may still be queued, or already have failed).
    @discardableResult
    public func generateVideo(_ request: VideoGenerationRequest, anchor: CGPoint, typed: String? = nil) async -> Job.ID {
        await submit(kind: .video, prompt: request.prompt, typed: typed, anchor: anchor,
                     size: CGSize(width: request.width, height: request.height)) { [api] in
            try await api.generateVideo(request)
        }
    }

    /// Images and videos go through the queue; this returns once the request has been sent,
    /// or at once if the job has to wait (it is then sent when a slot frees up or the queue
    /// is resumed). Other kinds are sent straight away.
    @discardableResult
    private func submit(kind: Kind, prompt: String, typed: String? = nil, anchor: CGPoint, size: CGSize,
                        _ send: @escaping @Sendable () async throws -> GenerationStarted) async -> Job.ID {
        let queues = kind == .image || kind == .video
        var job = Job(kind: kind, prompt: prompt, typedPrompt: typed, status: queues ? .queued : .submitting, startedAt: .now, anchor: anchor,
                      requestedSize: size, targetNodeId: nil)
        job.selectionAtStart = canvas.selection
        jobs.insert(job, at: 0)
        guard queues else {
            await run(job.localID, send)
            return job.localID
        }
        queuedSends[job.localID] = send
        var own: Send?
        for (id, next) in claimStartable() {
            if id == job.localID { own = next } else { Task { [weak self] in await self?.run(id, next) } }
        }
        if let own { await run(job.localID, own) }
        return job.localID
    }

    private func run(_ id: UUID, _ send: Send) async {
        do {
            let started = try await send()
            lastHeard = Date()
            update(id) {
                $0.generationId = started.generationId
                // (Cancelled while its request was on its way: it stays cancelled, and the server's
                // cancel is sent now that the id is known: `sendPendingCancel`.)
                if !$0.status.isFinished { $0.status = .processing(progress: nil, message: nil) }
            }
            await sendPendingCancel(id)
            if let (event, _) = early.removeValue(forKey: started.generationId) { handle(event) }
        } catch {
            // Stopped while it was on its way and then refused: it stays stopped (nothing ran).
            cancelWhenStarted.remove(id)
            update(id) { if !$0.status.isCanceled { $0.status = .failed(error.localizedDescription) } }
            processQueue()
        }
    }

    // MARK: Queue

    public var queuedCount: Int { jobs.filter { $0.status == .queued }.count }

    /// Holds back queued generations; ones already sent to the server keep running.
    public func pauseQueue() { queuePaused = true }

    public func resumeQueue() {
        queuePaused = false
        processQueue()
    }

    /// Marks the queued jobs that may start now (oldest first, within the limits) as
    /// submitting and hands back their requests.
    private func claimStartable() -> [(UUID, Send)] {
        guard !queuePaused else { return [] }
        var claimed: [(UUID, Send)] = []
        for job in jobs.reversed() where job.status == .queued {
            guard let send = queuedSends[job.localID] else { continue }
            let running = jobs.filter { other in
                guard other.kind == job.kind, queueStarted.contains(other.localID) else { return false }
                if case .processing = other.status { return true }
                return other.status == .submitting
            }.count
            guard running < (job.kind == .video ? Self.maxConcurrentVideos : Self.maxConcurrentImages) else { continue }
            queuedSends[job.localID] = nil
            queueStarted.insert(job.localID)
            update(job.localID) { $0.status = .submitting; $0.startedAt = .now }
            claimed.append((job.localID, send))
        }
        return claimed
    }

    private func processQueue() {
        guard !queuedSends.isEmpty else { return }
        for (id, send) in claimStartable() {
            Task { [weak self] in await self?.run(id, send) }
        }
    }

    public func generateLipsync(_ request: LipsyncRequest, shotName: String) async {
        await submit(kind: .lipsync, prompt: L("generation.job.lipsync", shotName), anchor: .zero, size: .zero) { [api] in
            try await api.generateLipsync(request)
        }
        if let i = jobs.firstIndex(where: { $0.kind == .lipsync && $0.targetNodeId == nil }) { jobs[i].targetNodeId = request.shotId }
    }

    /// A talking portrait (Hedra): followed like a lip sync, whose completion reloads the shot
    /// (the server makes the new take).
    public func generateTalkingPortrait(_ request: TalkingPortraitRequest, shotName: String) async {
        await submit(kind: .lipsync, prompt: L("portrait.job", shotName), anchor: .zero, size: .zero) { [api] in
            try await api.generateTalkingPortrait(request)
        }
        if let i = jobs.firstIndex(where: { $0.kind == .lipsync && $0.targetNodeId == nil }) { jobs[i].targetNodeId = request.shotId }
    }

    /// Runs a one-click workflow on a canvas image; results land in a group under it.
    public func runWorkflow(_ request: WorkflowRequest, source: CanvasNode) async {
        var job = Job(kind: .workflow, prompt: request.type.title, status: .submitting, startedAt: .now,
                      anchor: CGPoint(x: source.x, y: source.y + source.height + 60),
                      requestedSize: CGSize(width: 16, height: 9), targetNodeId: source.id)
        job.selectionAtStart = canvas.selection
        jobs.insert(job, at: 0)
        do {
            let started = try await api.runWorkflow(request)
            job.generationId = started.workflowId
            update(job.localID) {
                $0.generationId = started.workflowId
                // (Stopped while its request was on its way: it stays stopped, and the server's
                // cancel is sent now that the id is known.)
                if !$0.status.isFinished { $0.status = .processing(progress: 0, message: started.totalSteps.map { "0/\($0)" }) }
            }
            await sendPendingCancel(job.localID)
            if let (event, _) = early.removeValue(forKey: started.workflowId) { handle(event) }
        } catch {
            cancelWhenStarted.remove(job.localID)
            update(job.localID) { if !$0.status.isCanceled { $0.status = .failed(error.localizedDescription) } }
        }
    }

    /// The factor of the upscale running for each node, written to the node when it lands.
    @ObservationIgnored private var upscaleScales: [String: Int] = [:]

    /// Upscales a canvas image 2× or 4×; the node's URL is swapped when done.
    public func upscale(_ node: CanvasNode, scale: Int, imageURL: String, workspaceId: String, projectId: String?) async {
        upscaleScales[node.id] = scale
        let job = Job(kind: .upscale, prompt: L("generation.job.upscale", Localization.number(Double(scale))), status: .submitting, startedAt: .now,
                      anchor: .zero, requestedSize: .zero, targetNodeId: node.id)
        jobs.insert(job, at: 0)
        do {
            let started = try await api.upscale(imageUrl: imageURL, scale: scale, workspaceId: workspaceId,
                                                projectId: projectId, nodeId: node.id)
            update(job.localID) {
                $0.generationId = started.jobId
                if !$0.status.isFinished { $0.status = .processing(progress: nil, message: nil) }
            }
            await sendPendingCancel(job.localID)
        } catch {
            cancelWhenStarted.remove(job.localID)
            update(job.localID) { if !$0.status.isCanceled { $0.status = .failed(error.localizedDescription) } }
        }
    }

    /// Removes a job from the strip. A queued one is thereby cancelled: it is never sent.
    public func dismiss(_ id: Job.ID) {
        jobs.removeAll { $0.id == id }
        queuedSends[id] = nil
        queueStarted.remove(id)
        processQueue()
    }

    public func dismissFinished() {
        jobs.removeAll { $0.status.isFinished }
    }

    // MARK: Cancelling

    /// Jobs cancelled while their request was on its way to the server.
    @ObservationIgnored private var cancelWhenStarted: Set<UUID> = []

    /// Whether `cancel(_:)` can stop the job now: one waiting in this client's queue, or a
    /// picture, a film, an upscale, a lip sync, a talking portrait or a workflow that is on its
    /// way to the server or that the server is running. (A server too old to cancel it is said
    /// when the stop is pressed: `cancelProblem`.)
    public func canCancel(_ job: Job) -> Bool {
        switch job.status {
        case .queued, .submitting, .processing: true
        case .completed, .failed, .canceled: false
        }
    }

    /// The running upscale of a canvas node, if any (its menu offers to cancel it).
    public func runningUpscale(of nodeId: String) -> Job? {
        jobs.first { $0.kind == .upscale && $0.targetNodeId == nodeId && !$0.status.isFinished }
    }

    /// Cancels a job. One waiting in this client's queue is removed and never sent. One the
    /// server runs is cancelled there (`DELETE /api/jobs/:id`): the server asks the AI service
    /// to stop where it can and drops whatever comes after; the row then says cancelled, and
    /// whether it may have been charged. The prompt bar's job strip, the canvas node's menu and
    /// the agent API's `jobs.cancel` all come here.
    @discardableResult
    public func cancel(_ id: Job.ID) async -> CancelOutcome {
        guard let job = jobs.first(where: { $0.id == id }) else { return .finished }
        switch job.status {
        case .completed, .failed, .canceled:
            return .finished
        case .queued:
            dismiss(id)
            return .canceled(mayHaveBeenCharged: false)
        case .submitting, .processing:
            guard job.generationId != nil else {
                // On its way, with no id at the server yet: stopped here at once, and
                // the server's cancel is sent as soon as the server has answered with the id
                // (`run`, `runWorkflow`, `upscale`). It may have reached the service by then.
                cancelWhenStarted.insert(id)
                update(id) { $0.status = .canceled(mayHaveBeenCharged: true) }
                processQueue()
                return .notYet
            }
            // From a task of its own (the Stop rule): the task that pressed Stop may be cancelled
            // (a closed panel, an agent's request that ended), and what it asks never arrives:
            // neither the question whether the server can cancel nor the DELETE.
            return await Task { [weak self] in await self?.cancelAtServer(id, provisional: false) ?? .finished }.value
        }
    }

    /// The server's cancel of a job that was stopped while its request was on its way, sent now
    /// that the server has answered with its id. From a task of its own: the task that sent the
    /// request may itself be cancelled, and a request from a cancelled task never arrives.
    private func sendPendingCancel(_ id: Job.ID) async {
        guard cancelWhenStarted.remove(id) != nil else { return }
        await Task { [weak self] in _ = await self?.cancelAtServer(id, provisional: true) }.value
    }

    /// `DELETE /api/jobs/:id` for a job with its id at the server. Always run in a task of its own
    /// (`cancel`, `sendPendingCancel`), never in the caller's.
    /// `provisional`: the job was shown stopped while its request was on its way; when the server
    /// cannot stop it after all, it is shown running again with the reason under it.
    private func cancelAtServer(_ id: Job.ID, provisional: Bool) async -> CancelOutcome {
        guard let job = jobs.first(where: { $0.id == id }), let generationId = job.generationId else { return .finished }
        let undo: (inout Job) -> Void = { if provisional, $0.status.isCanceled { $0.status = .processing(progress: nil, message: nil) } }
        let cancels = job.kind == .workflow ? await serverCancelsWorkflows() : await serverCancelsJobs()
        guard cancels else {
            update(id) { undo(&$0); $0.cancelProblem = L("generation.cancel.unsupported") }
            return .unsupported
        }
        do {
            let answer = try await api.cancelJob(generationId)
            update(id) {
                $0.cancelProblem = nil
                if !$0.status.isFinished || $0.status.isCanceled { $0.status = .canceled(mayHaveBeenCharged: answer.mayHaveBeenCharged) }
            }
            processQueue()
            return .canceled(mayHaveBeenCharged: answer.mayHaveBeenCharged)
        } catch let APIError.server(status, _, answer) where status == 409 && answer?.code == ServerErrorCode.jobFinished.rawValue {
            update(id, undo)
            return .finished
        } catch {
            update(id) { undo(&$0); $0.cancelProblem = L("generation.cancel.failed", error.localizedDescription) }
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Events

    public func handle(_ event: ServerEvent) {
        defer { processQueue() }   // a finished job frees a slot
        // Anything from the server is an answer; the socket going down is not.
        if case .connectionChanged(isConnected: false) = event {} else { lastHeard = Date() }
        switch event {
        case .connectionChanged(let connected):
            eventsConnected = connected
            // Events sent while we were away are gone: ask the server what is running (and
            // what finished meanwhile) every time the socket comes up.
            if connected, projectId != nil {
                reattachTask?.cancel()
                reattachTask = Task { [weak self] in await self?.reattachJobs() }
            }
        case .generationStarted:
            break
        case .generationProgress(let id, let progress, let message):
            guard let index = index(of: id), !jobs[index].status.isFinished else { return }
            jobs[index].status = .processing(progress: progress, message: message)
        case .generationCompleted(let payload):
            guard let index = index(of: payload.generationId) else { return rememberEarly(payload.generationId, event) }
            guard jobs[index].status != .completed, !jobs[index].status.isCanceled else { return }
            if jobs[index].kind == .lipsync {
                jobs[index].status = .completed
                onLipsyncCompleted?(jobs[index].targetNodeId)
                return
            }
            jobs[index].resultNodeIds = place(payload, for: jobs[index])
            jobs[index].resultURLs = (payload.video.map { [$0.url] } ?? payload.images?.map(\.url) ?? [])
                .map { api.resolveMediaURL($0)?.absoluteString ?? $0 }
            jobs[index].status = .completed
        case .generationFailed(let id, let error):
            guard let index = index(of: id) else { return rememberEarly(id, event) }
            guard !jobs[index].status.isCanceled else { return }
            jobs[index].status = .failed(Self.readableError(error))
        case .upscaleCompleted(let jobId, let url, _, _, let originalUrl):
            guard let index = index(of: jobId), jobs[index].status != .completed, !jobs[index].status.isCanceled else { return }
            if let nodeId = jobs[index].targetNodeId { applyUpscale(nodeId: nodeId, url: url, originalUrl: originalUrl) }
            jobs[index].status = .completed
        case .upscaleFailed(let jobId, let error):
            guard let index = index(of: jobId), !jobs[index].status.isCanceled else { return }
            jobs[index].status = .failed(Self.readableError(error))
        case .jobCanceled(let id, let mayHaveBeenCharged):
            guard let index = index(of: id), !jobs[index].status.isFinished else { return }
            jobs[index].status = .canceled(mayHaveBeenCharged: mayHaveBeenCharged ?? true)
            jobs[index].cancelProblem = nil
        case .other, .shotCreated, .shotUpdated, .presence, .notification, .teamChat, .comfyUI, .comment, .assetAnalyzed, .render,
             .audioChanged, .clipsChanged, .tracksChanged, .shotsChanged, .assetsChanged, .projectUpdated, .structureTrash, .projectTrash,
             .projectAccessRemoved:
            break
        }
    }

    // MARK: Re-attaching

    /// How far back finished jobs are picked up after the app was away.
    public static let reattachWindow = 15 * 60

    /// Asks the server for this user's jobs in the project and folds them into `jobs`:
    /// running ones this client doesn't know (started before an app restart) get a row in
    /// the strip, and ones that finished while we weren't listening are completed.
    public func reattachJobs() async {
        guard let projectId, let remote = try? await api.jobs(projectId: projectId, recentSeconds: Self.reattachWindow) else { return }
        guard !Task.isCancelled else { return }
        apply(serverJobs: remote)
    }

    /// See `reattachJobs()`. Separate so it can be tested without a server.
    public func apply(serverJobs: [ServerJob]) {
        for remote in serverJobs {
            let kind: Kind
            switch remote.kind {
            case "upscale": kind = .upscale
            case "image": kind = .image
            case "video": kind = .video
            default: continue      // world3d is followed by its own sheet
            }
            if index(of: remote.id) == nil {
                if remote.isRunning {
                    // One of our own submissions may be this very job (its POST hasn't
                    // returned the id yet); it is picked up on the next pass if not.
                    guard !jobs.contains(where: { $0.status == .submitting }) else { continue }
                    let size = remote.requestedSize.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
                    jobs.insert(Job(generationId: remote.id, kind: kind,
                                    prompt: kind == .upscale ? (remote.scale.map { L("generation.job.upscale", Localization.number(Double($0))) } ?? L("generation.job.upscale.unknown")) : (remote.prompt ?? ""),
                                    status: .processing(progress: remote.progress.map { $0 / 100 }, message: nil),
                                    startedAt: remote.createdAt, anchor: canvas.visibleCenter, requestedSize: size,
                                    targetNodeId: remote.nodeId), at: 0)
                    if kind == .upscale, let nodeId = remote.nodeId { upscaleScales[nodeId] = remote.scale }
                } else if kind == .upscale, remote.status == "completed", let url = remote.resultUrl, let nodeId = remote.nodeId {
                    // Finished while the app was closed: swap the image if the node still shows
                    // the one that was sent (so this is applied once, and never over a newer edit).
                    guard let node = canvas.nodesByID[nodeId], let current = node.url, let sent = remote.sourceImageUrl,
                          current == sent || api.resolveMediaURL(current)?.absoluteString == sent else { continue }
                    upscaleScales[nodeId] = remote.scale
                    applyUpscale(nodeId: nodeId, url: url, originalUrl: sent)
                }
                continue
            }
            // A job in the strip whose outcome we missed.
            guard kind == .upscale else { continue }   // generations are caught by pollStaleJobs
            if remote.status == "completed", let url = remote.resultUrl {
                handle(.upscaleCompleted(jobId: remote.id, url: url, width: nil, height: nil, originalUrl: remote.sourceImageUrl))
            } else if remote.status == "failed" {
                handle(.upscaleFailed(jobId: remote.id, error: remote.error ?? L("generation.upscale.failed")))
            } else if remote.status == "canceled" {
                handle(.jobCanceled(id: remote.id, mayHaveBeenCharged: remote.metadata?["canceled"]?["mayHaveBeenCharged"]?.boolValue))
            }
        }
    }

    /// Swaps the node's picture and marks it the way the web client does (`originalUrl`,
    /// `upscaled`, `upscaleScale`), so both clients offer the before/after comparison.
    private func applyUpscale(nodeId: String, url: String, originalUrl: String?) {
        let scale = upscaleScales.removeValue(forKey: nodeId)
        // A finished job, not the user's gesture: a step of its own.
        canvas.separateStep { canvas.update(nodeId) { $0.applyUpscale(url: url, sentURL: originalUrl, scale: scale) } }
    }

    private func rememberEarly(_ id: String, _ event: ServerEvent) {
        // Only buffer while one of our submissions is in flight; drop stale entries.
        guard jobs.contains(where: { $0.status == .submitting }) else { return }
        early = early.filter { $0.value.1.timeIntervalSinceNow > -60 }
        early[id] = (event, .now)
    }

    private func index(of generationId: String) -> Int? {
        jobs.firstIndex { $0.generationId == generationId }
    }

    private func update(_ id: UUID, _ change: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.localID == id }) else { return }
        change(&jobs[index])
    }

    // MARK: Polling fallback

    /// Checks jobs whose push event may have been missed (socket down, or just slow).
    private func pollStaleJobs() async {
        let stale = jobs.filter { job in
            guard case .processing = job.status, job.generationId != nil else { return false }
            let age = -job.startedAt.timeIntervalSinceNow
            return (!eventsConnected && age > 8) || age > 90
        }
        for job in stale {
            guard let id = job.generationId else { continue }
            if job.kind == .upscale {
                // Upscales aren't in the generation log; they have their own (persisted) status.
                let timeout = pollTimeout
                guard let status = await poll(job, { try await self.api.upscaleStatus(id, timeout: timeout) }) else { continue }
                switch status.status {
                case "completed":
                    if let result = status.result {
                        handle(.upscaleCompleted(jobId: id, url: result.url, width: result.width, height: result.height, originalUrl: nil))
                    }
                case "failed":
                    handle(.upscaleFailed(jobId: id, error: status.error ?? L("generation.upscale.failed")))
                case "canceled":
                    handle(.jobCanceled(id: id, mayHaveBeenCharged: nil))
                default:
                    if let p = status.progress, let i = index(of: id) { jobs[i].status = .processing(progress: p / 100, message: nil) }
                    if -job.startedAt.timeIntervalSinceNow > 15 * 60 {
                        handle(.upscaleFailed(jobId: id, error: L("generation.timeout")))
                    }
                }
                continue
            }
            let timeout = pollTimeout
            guard let log = await poll(job, { try await self.api.generation(id, timeout: timeout) }) else { continue }
            switch log.status {
            case "completed":
                var assets: [Asset] = []
                for assetId in log.resultAssetIds ?? [] {
                    if let asset = try? await api.asset(assetId) { assets.append(asset) }
                }
                let isVideo = job.kind == .video
                var payload = GenerationCompleted(generationId: id, generationType: isVideo ? "video" : nil,
                                                  assets: log.resultAssetIds, model: log.model,
                                                  provider: log.provider, prompt: log.prompt)
                if isVideo, let a = assets.first {
                    payload.video = .init(url: a.url, width: a.width.map(Double.init), height: a.height.map(Double.init),
                                          duration: nil, thumbnailUrl: a.thumbnailUrl)
                } else {
                    payload.images = assets.map { .init(url: $0.url, width: $0.width.map(Double.init), height: $0.height.map(Double.init), seed: nil) }
                }
                handle(.generationCompleted(payload))
            case "failed":
                handle(.generationFailed(id: id, error: log.failureText ?? L("generation.failed.generic")))
            case "canceled":
                handle(.jobCanceled(id: id, mayHaveBeenCharged: log.metadata?["canceled"]?["mayHaveBeenCharged"]?.boolValue))
            default:
                if -job.startedAt.timeIntervalSinceNow > 15 * 60 {
                    handle(.generationFailed(id: id, error: L("generation.timeout")))
                }
            }
        }
    }

    /// One poll for `job`: the server's answer, or nil. A refusal is an answer too (the server is
    /// there). No answer at all (the request failed or ran out of time) fails the job once the
    /// server has been silent for `silenceLimit`.
    private func poll<T>(_ job: Job, _ ask: () async throws -> T) async -> T? {
        do {
            let answer = try await ask()
            lastHeard = Date()
            return answer
        } catch is CancellationError {
            return nil
        } catch APIError.transport {
            failIfSilent(job)
            return nil
        } catch {
            lastHeard = Date()
            return nil
        }
    }

    /// Fails `job` when the server has said nothing for `silenceLimit`. Set here, not through
    /// `handle`, which would count the failure as the server's answer.
    private func failIfSilent(_ job: Job) {
        guard -lastHeard.timeIntervalSinceNow > silenceLimit else { return }
        update(job.localID) { if !$0.status.isFinished { $0.status = .failed(Self.silenceMessage(silenceLimit)) } }
        processQueue()
    }

    /// "Servern har inte svarat på 2 minuter, så Flimmer slutade vänta …"
    public nonisolated static func silenceMessage(_ limit: TimeInterval) -> String {
        L("generation.serverSilent", count: max(1, Int((limit / 60).rounded())))
    }

    /// Provider errors arrive as e.g. `OpenRouter error (404): {"error":{"message":"…"}}`.
    /// Keeps the prefix and the innermost `message`, dropping the raw JSON.
    public nonisolated static func readableError(_ raw: String) -> String {
        guard let brace = raw.firstIndex(of: "{"),
              let data = raw[brace...].data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return raw }
        func message(in value: JSONValue) -> String? {
            if let m = value["message"]?.stringValue { return m }
            if let e = value["error"] { return e.stringValue ?? message(in: e) }
            return nil
        }
        guard let inner = message(in: json) else { return raw }
        let prefix = raw[..<brace].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ":")))
        return prefix.isEmpty ? inner : "\(prefix): \(inner)"
    }

    // MARK: Placement

    /// Adds the result to the canvas (unless a node with its id is already there) and returns
    /// the ids of the result's nodes.
    /// Each result is a step of its own (`CanvasModel.separateStep`), also when it lands in the
    /// middle of the user's drag.
    @discardableResult
    private func place(_ payload: GenerationCompleted, for job: Job) -> [String] {
        // Before the result's own step: is the user in the middle of a drag?
        let dragging = canvas.isInGesture
        return canvas.separateStep {
            canvas.beginGesture(.newResult)
            defer { canvas.endGesture() }
            return placeNodes(payload, for: job, dragging: dragging)
        }
    }

    private func placeNodes(_ payload: GenerationCompleted, for job: Job, dragging: Bool) -> [String] {
        if payload.isWorkflow == true || job.kind == .workflow {
            let nodes = Self.workflowNodes(for: payload, anchor: job.anchor)
            for node in nodes where canvas.nodesByID[node.id] == nil { canvas.add(node) }
            select(Set(nodes.filter { $0.type != .group }.map(\.id)), for: job, dragging: dragging)
            return nodes.map(\.id)
        }
        let nodes = Self.nodes(for: payload, anchor: job.anchor, requestedSize: job.requestedSize)
        for node in nodes where canvas.nodesByID[node.id] == nil {
            canvas.add(node)
        }
        select(Set(nodes.map(\.id)), for: job, dragging: dragging)
        return nodes.map(\.id)
    }

    /// A result that lands selects itself only when the user is not in the middle of a drag
    /// and has not selected something else since the job started (post 73): otherwise
    /// the rest of a drag would move the new pictures. Then `landedOutOfSelection` says where
    /// they are.
    private func select(_ ids: Set<String>, for job: Job, dragging: Bool) {
        if !dragging, canvas.selection.isEmpty || canvas.selection == job.selectionAtStart {
            canvas.selection = ids
            landedOutOfSelection = []
        } else {
            landedOutOfSelection = ids
        }
    }

    /// Workflow results: a 3-column grid of 300 pt images under `anchor`, wrapped in a group
    /// named after the workflow (ids `gen-<id>-<i>` like the web client, group `wfgroup-<id>`).
    public nonisolated static func workflowNodes(for payload: GenerationCompleted, anchor: CGPoint) -> [CanvasNode] {
        let images = payload.images ?? []
        guard !images.isEmpty else { return [] }
        let width = 300.0, gap = 20.0, pad = 20.0, header = 44.0, cols = 3
        let heights = images.map { img -> Double in
            guard let w = img.width, let h = img.height, w > 0, h > 0 else { return width * 9 / 16 }
            return width * h / w
        }
        let rows = (images.count + cols - 1) / cols
        var rowHeights = Array(repeating: 0.0, count: rows)
        for (i, h) in heights.enumerated() { rowHeights[i / cols] = max(rowHeights[i / cols], h) }
        let groupId = "wfgroup-\(payload.generationId)"
        let origin = CGPoint(x: anchor.x, y: anchor.y)
        var nodes: [CanvasNode] = []
        var y = origin.y + header
        for row in 0..<rows {
            for col in 0..<cols {
                let i = row * cols + col
                guard i < images.count else { break }
                var data: [String: JSONValue] = ["url": .string(images[i].url), "generationId": .string(payload.generationId),
                                                 "createdAt": .string(payload.createdAt ?? Date.now.ISO8601Format())]
                if let l = images[i].label { data["prompt"] = .string(l); data["label"] = .string(l) }
                if let t = payload.workflowType { data["workflowType"] = .string(t) }
                if let g = payload.groupLabel { data["groupLabel"] = .string(g) }
                if let s = payload.sourceNodeId { data["sourceNodeId"] = .string(s) }
                nodes.append(CanvasNode(id: "gen-\(payload.generationId)-\(i)", type: .image,
                                        x: origin.x + pad + Double(col) * (width + gap), y: y,
                                        width: width, height: heights[i], groupId: groupId, data: data))
            }
            y += rowHeights[row] + gap
        }
        let groupWidth = pad * 2 + Double(min(cols, images.count)) * width + Double(min(cols, images.count) - 1) * gap
        let group = CanvasNode(id: groupId, type: .group, x: origin.x, y: origin.y,
                               width: groupWidth, height: y - origin.y + pad - gap,
                               data: ["label": .string(payload.groupLabel ?? L("generation.quickAction.group"))])
        return [group] + nodes
    }

    /// Canvas nodes for a completed generation, laid out like the web client: images 300 pt
    /// wide in a row centred on the anchor, videos 400 pt wide centred on it.
    public nonisolated static func nodes(for payload: GenerationCompleted, anchor: CGPoint, requestedSize: CGSize) -> [CanvasNode] {
        let fallbackAspect = requestedSize.height > 0 ? requestedSize.width / requestedSize.height : 1
        func aspect(_ w: Double?, _ h: Double?) -> Double {
            guard let w, let h, w > 0, h > 0 else { return fallbackAspect }
            return w / h
        }
        var meta: [String: JSONValue] = ["generationId": .string(payload.generationId)]
        if let v = payload.prompt { meta["prompt"] = .string(v) }
        if let v = payload.model { meta["model"] = .string(v) }
        if let v = payload.provider { meta["provider"] = .string(v) }
        if let v = payload.userId { meta["generatedBy"] = .string(v) }
        if let v = payload.userName { meta["generatedByName"] = .string(v) }
        meta["createdAt"] = .string(payload.createdAt ?? Date.now.ISO8601Format())

        if let video = payload.video {
            let width = 400.0
            let height = width / aspect(video.width, video.height)
            var data = meta
            data["url"] = .string(video.url)
            if let t = video.thumbnailUrl { data["thumbnailUrl"] = .string(t) }
            if let d = video.duration { data["duration"] = .number(d) }
            return [CanvasNode(id: "gen-video-\(payload.generationId)", type: .video,
                               x: anchor.x - width / 2, y: anchor.y - height / 2, width: width, height: height, data: data)]
        }

        let images = payload.images ?? []
        let width = 300.0, gap = 20.0
        let startX = anchor.x - Double(images.count) * 320 / 2
        let startY = anchor.y - 100
        return images.enumerated().map { i, image in
            var data = meta
            data["url"] = .string(image.url)
            if let v = payload.negativePrompt { data["negativePrompt"] = .string(v) }
            if let v = payload.stylePreset { data["stylePreset"] = .string(v) }
            if let seed = image.seed ?? payload.seed { data["seed"] = seed }
            if let refs = payload.referenceImageUrls { data["referenceImageUrls"] = .array(refs.map(JSONValue.string)) }
            return CanvasNode(id: "gen-\(payload.generationId)-\(i)", type: .image,
                              x: startX + Double(i) * (width + gap), y: startY,
                              width: width, height: width / aspect(image.width, image.height), data: data)
        }
    }
}
