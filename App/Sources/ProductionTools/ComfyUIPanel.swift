import SwiftUI
import Observation
import SparkKit

/// Jobs, saved workflows and the bridge status for one project.
///
/// Progress comes from `comfyui:*` events when `attach(events:)` was given a stream; jobs
/// are also polled through `history/:promptId` every few seconds, so they finish even
/// without events.
@MainActor
@Observable
final class ComfyUIController {
    private(set) var status: ComfyUIStatus?
    private(set) var workflows: [ComfyUIWorkflow] = []
    private(set) var jobs: [ComfyUIJob] = []
    var message: String?
    private(set) var busy = false

    @ObservationIgnored private weak var session: ProjectSession?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let workspaceId: String
    @ObservationIgnored private let projectId: String
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(session: ProjectSession) {
        self.session = session
        api = session.api
        workspaceId = session.project.workspaceId
        projectId = session.project.id
    }

    var isConnected: Bool { status?.connected == true }
    var activeJobs: [ComfyUIJob] { jobs.filter { !$0.isFinished } }

    /// Starts following `comfyui:*` events (idempotent).
    func attach(events: AsyncStream<ComfyUIEvent>) {
        guard eventTask == nil else { return }
        eventTask = Task { [weak self] in
            for await event in events { self?.apply(event) }
        }
    }

    func stop() {
        eventTask?.cancel(); eventTask = nil
        pollTask?.cancel(); pollTask = nil
    }

    func apply(_ event: ComfyUIEvent) {
        guard let i = jobs.firstIndex(where: { $0.promptId == event.promptId }) else { return }
        jobs[i].apply(event)
        if case .completed = jobs[i].state { Task { await refreshStatus() } }
    }

    @ObservationIgnored private var loadedOnce = false

    /// Loads status and workflows the first time something needs them (e.g. the canvas menu).
    func ensureLoaded() {
        guard !loadedOnce else { return }
        loadedOnce = true
        Task { await refresh() }
    }

    func refresh() async {
        loadedOnce = true
        await refreshStatus()
        do { workflows = try await api.comfyUIWorkflows(workspaceId: workspaceId).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        catch { message = UserFacingError.message(for: error) }
    }

    func refreshStatus() async {
        do { status = try await api.comfyUIStatus() } catch { message = UserFacingError.message(for: error) }
    }

    func connect(url: String) async {
        busy = true; defer { busy = false }
        do { status = try await api.connectComfyUI(url: url); message = nil }
        catch { message = Self.explain(error) }
    }

    func disconnect() async {
        busy = true; defer { busy = false }
        do { status = try await api.disconnectComfyUI(); message = nil }
        catch { message = Self.explain(error) }
    }

    static func explain(_ error: Error) -> String {
        if case APIError.server(403, let m, _) = error {
            return m.contains("SERVER_ADMIN_EMAILS is not set")
                ? ComfyUIStatus.BridgeChange.setOnServer.reason!
                : L("comfyUI.adminsOnly")
        }
        // On the server's code; on its words only for a server older than the codes.
        if case APIError.server(400, let m, let answer) = error,
           answer?.code == "comfyui_host_not_allowed" || (answer == nil && m.contains("not allowed")) { // i18n:ok the server's own English words
            return L("comfyUI.hostNotAllowed")
        }
        return UserFacingError.message(for: error)
    }

    // MARK: Workflows

    func saveWorkflow(id: String?, name: String, description: String, json: [String: JSONValue]) async -> Bool {
        do {
            let saved = try await api.saveComfyUIWorkflow(workspaceId: workspaceId, id: id, name: name, description: description, workflow: json)
            workflows.removeAll { $0.id == saved.id }
            workflows.append(saved)
            workflows.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return true
        } catch {
            message = UserFacingError.message(for: error)
            return false
        }
    }

    func deleteWorkflow(_ wf: ComfyUIWorkflow) async {
        do { try await api.deleteComfyUIWorkflow(wf.id); workflows.removeAll { $0.id == wf.id } }
        catch { message = UserFacingError.message(for: error) }
    }

    // MARK: Jobs

    /// Sends a canvas image through `workflow` (nil = the server's default img2img).
    func send(_ node: CanvasNode, workflow: ComfyUIWorkflow?) {
        guard let path = node.url, let url = api.resolveMediaURL(path)?.absoluteString else { return }
        Task {
            do {
                let queued = try await api.sendToComfyUI(imageURL: url, nodeId: node.id, workspaceId: workspaceId, workflowId: workflow?.id)
                jobs.insert(ComfyUIJob(promptId: queued.promptId, canvasNodeId: node.id,
                                       label: workflow?.name ?? L("comfyUI.defaultWorkflow")), at: 0)
                message = nil
                startPolling()
            } catch {
                // On the server's code; on its own English words only for a server older than the codes.
                if case APIError.server(400, let m, let answer) = error, answer?.code == "comfyui_not_connected" || (answer == nil && m.contains("not connected")) { // i18n:ok the server's own English words
                    message = L("comfyUI.notConnected")
                } else {
                    message = L("comfyUI.error", UserFacingError.message(for: error))
                }
            }
        }
    }

    /// Queues raw workflow JSON (no image).
    func queue(_ workflow: ComfyUIWorkflow) async {
        do {
            let queued = try await api.queueComfyUI(workflow: workflow.workflow, workspaceId: workspaceId)
            jobs.insert(ComfyUIJob(promptId: queued.promptId, canvasNodeId: nil, label: workflow.name), at: 0)
            startPolling()
        } catch { message = L("comfyUI.error", UserFacingError.message(for: error)) }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                let open = self.activeJobs
                if open.isEmpty { self.pollTask = nil; return }
                for job in open {
                    guard let history = try? await self.api.comfyUIHistory(promptId: job.promptId),
                          let i = self.jobs.firstIndex(where: { $0.id == job.id }) else { continue }
                    self.jobs[i].apply(history)
                }
                await self.refreshStatus()
            }
        }
    }

    func removeJob(_ job: ComfyUIJob) { jobs.removeAll { $0.id == job.id } }

    /// Imports the outputs as workspace assets and places them on the canvas next to the
    /// source node. Current servers save the images under /uploads and return their asset
    /// ids, so they are placed directly; older servers return `data:` URLs, which are
    /// uploaded as files instead (that creates a second asset and a paid image analysis).
    func importResults(_ job: ComfyUIJob) async {
        guard let session else { return }
        busy = true; defer { busy = false }
        do {
            let result = try await api.importComfyUI(promptId: job.promptId, workspaceId: workspaceId, projectId: projectId)
            guard result.imported > 0 else { message = L("comfyUI.noImages"); return }
            if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i].importedAssetIds = result.assets.map(\.id) }
            let point: CGPoint = job.canvasNodeId.flatMap { session.canvas.nodesByID[$0] }
                .map { CGPoint(x: $0.x + $0.width + 40, y: $0.y) } ?? session.canvas.visibleCenter

            var x = point.x
            var inline: [ComfyUIImport.ImportedAsset] = []
            for asset in result.assets {
                guard asset.isStoredFile else { inline.append(asset); continue }
                let width = 300.0
                let ratio = (asset.width ?? 0) > 0 && (asset.height ?? 0) > 0 ? asset.height! / asset.width! : 1
                let node = CanvasNode(id: "comfyui-\(UUID().uuidString.lowercased())", type: .image,
                                      x: x, y: point.y, width: width, height: width * ratio,
                                      data: ["url": .string(asset.url), "filename": .string(asset.filename),
                                             "assetId": .string(asset.id), "source": .string("comfyui")])
                // A finished job: a step of its own, also when it lands mid-drag.
                session.canvas.separateStep { session.canvas.add(node) }
                x += width + 20
            }
            if !inline.isEmpty { try uploadInline(inline, promptId: job.promptId, at: CGPoint(x: x, y: point.y)) }
            message = L("comfyUI.importedImages", count: result.imported)
        } catch {
            message = L("comfyUI.importFailed", UserFacingError.message(for: error))
        }
    }

    /// Fallback for servers that return `data:` URLs.
    private func uploadInline(_ assets: [ComfyUIImport.ImportedAsset], promptId: String, at point: CGPoint) throws {
        guard let session else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SparkComfyUI/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The folder is removed after the upload; when nothing is uploaded (a write failed,
        // or no asset was a picture) it is removed here.
        var handedOver = false
        defer { if !handedOver { try? FileManager.default.removeItem(at: dir) } }
        var files: [URL] = []
        for (i, asset) in assets.enumerated() {
            guard let image = asset.decodedImage else { continue }
            let file = dir.appendingPathComponent("comfyui-\(promptId.prefix(8))-\(i + 1).\(image.fileExtension)")
            try image.data.write(to: file)
            files.append(file)
        }
        guard !files.isEmpty else { return }
        handedOver = true
        session.uploadFiles(files, at: point, extraData: ["source": .string("comfyui")]) { _ in
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

/// Side panel (or sheet) for the ComfyUI bridge. Wire `events` once EventSocket forwards
/// `comfyui:*` frames (see `ComfyUIEvent.decode`); without it jobs are polled.
struct ComfyUIPanel: View {
    let session: ProjectSession
    var events: AsyncStream<ComfyUIEvent>? = nil
    @State private var url = "ws://localhost:8188/ws"
    @State private var editing: WorkflowDraft?
    @State private var workflowToDelete: ComfyUIWorkflow?
    @State private var sendWorkflowId: String = ""
    @State private var confirmDisconnect = false

    init(session: ProjectSession, events: AsyncStream<ComfyUIEvent>? = nil) {
        self.session = session
        self.events = events
    }

    private var controller: ComfyUIController { ProductionToolsState.of(session).comfyUI }

    struct WorkflowDraft: Identifiable {
        var id: String?
        var name = ""
        var description = ""
        var json = ""
        var identity = UUID()
    }

    var body: some View {
        let c = controller
        Form {
            Section(L("comfyUI.connection")) {
                HStack {
                    StatusDot(kind: c.isConnected ? .success : .info, filled: c.isConnected)
                    Text(c.isConnected ? L("comfyUI.connected") : L("comfyUI.disconnected"))
                    Spacer()
                    if let s = c.status, c.isConnected {
                        Text(L("comfyUI.queue", Localization.number(Double(s.queueRemaining ?? 0)))).monospacedDigit().foregroundStyle(.secondary)
                    }
                    // action: sheets.comfyuiUppdateraStatusOchArbetsfloden
                    Button(L("changes.refresh"), systemImage: "arrow.clockwise") { Task { await c.refresh() } }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("changes.refresh"))
                }
                // Only a server administrator may change the shared bridge; anyone else sees
                // where it points and why there is nothing to press.
                let change = c.status?.bridgeChange ?? .allowed
                if let current = c.status?.url, c.isConnected {
                    LabeledContent(L("comfyUI.address"), value: current).textSelection(.enabled)
                    if change == .allowed {
                        // action: sheets.comfyuiKopplaFran
                        Button(L("comfyUI.disconnect"), role: .destructive) { confirmDisconnect = true }.disabled(c.busy)
                    }
                } else if change == .allowed {
                    FormTextField(L("comfyUI.webSocket"), text: $url, prompt: "ws://localhost:8188/ws", width: nil)
                    // action: sheets.comfyuiAnslut
                    Button(L("comfyUI.connect")) { Task { await c.connect(url: url) } }.disabled(c.busy)
                }
                Text(change.reason ?? L("comfyUI.shared"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("comfyUI.sendSelected")) {
                let image = session.canvas.selectedImages.first { $0.type == .image }
                // action: sheets.comfyuiSkickaMarkeradBild
                Picker(L("comfyUI.workflow"), selection: $sendWorkflowId) {
                    Text(L("comfyUI.defaultWorkflow")).tag("")
                    ForEach(c.workflows) { Text($0.name).tag($0.id) }
                }
                // action: sheets.comfyuiSkickaMarkeradBild
                Button(L("comfyUI.send"), systemImage: "paperplane") {
                    if let image { c.send(image, workflow: c.workflows.first { $0.id == sendWorkflowId }) }
                }
                .disabled(image == nil || !c.isConnected || !session.canEdit)
                if image == nil {
                    Text(L("comfyUI.send.hint"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section(L("comfyUI.jobs")) {
                if c.jobs.isEmpty {
                    Text(L("comfyUI.noJobs")).foregroundStyle(.secondary)
                }
                ForEach(c.jobs) { job in jobRow(job, c) }
            }

            Section(L("comfyUI.savedWorkflows")) {
                ForEach(c.workflows) { wf in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(wf.name)
                            if let d = wf.description, !d.isEmpty { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer()
                        Menu {
                            // action: sheets.comfyuiNyttEllerRedigeratArbetsflode
                            Button(L("comfyUI.edit")) { editing = draft(from: wf) }
                            // action: sheets.comfyuiKoaUtanBild
                            Button(L("comfyUI.queueWithoutImage")) { Task { await c.queue(wf) } }.disabled(!c.isConnected || !session.canEdit)
                            Divider()
                            // action: sheets.comfyuiRaderaArbetsflode
                            Button(L("assetVersions.delete"), role: .destructive) { workflowToDelete = wf }
                        } label: { Label(L("comfyUI.more.spoken", wf.name), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help(L("shotInspector.more"))
                    }
                }
                // action: sheets.comfyuiNyttEllerRedigeratArbetsflode
                Button(L("comfyUI.newWorkflow"), systemImage: "plus") { editing = WorkflowDraft() }
                    .disabled(!session.canEdit)
            }
            if let message = c.message {
                Section { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .task {
            if let events { c.attach(events: events) }
            await c.refresh()
            if let current = c.status?.url { url = current }
        }
        .appSheet(item: $editing) { draft in
            WorkflowEditor(draft: draft) { saved in
                guard let json = JSONValue.object(parsing: saved.json) else { return false }
                return await c.saveWorkflow(id: saved.id, name: saved.name, description: saved.description, json: json)
            }
        }
        .confirmDelete($workflowToDelete, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.workflow")) }) { wf in
            Task { await c.deleteWorkflow(wf) }
        }
        .confirmDestructive(L("comfyUI.disconnect.title"), isPresented: $confirmDisconnect,
                            message: L("comfyUI.disconnect.message"),
                            actionTitle: L("comfyUI.disconnect.action")) {
            Task { await c.disconnect() }
        }
    }

    private func draft(from wf: ComfyUIWorkflow) -> WorkflowDraft {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(wf.workflow)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return WorkflowDraft(id: wf.id, name: wf.name, description: wf.description ?? "", json: json)
    }

    @ViewBuilder
    private func jobRow(_ job: ComfyUIJob, _ c: ComfyUIController) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(job.label)
                Spacer()
                Text(job.queuedAt.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            switch job.state {
            case .queued:
                ProgressView().controlSize(.small)
                Text(L("comfyUI.queued")).font(.caption).foregroundStyle(.secondary)
            case .running:
                if let f = job.fraction { ProgressView(value: f) } else { ProgressView().controlSize(.small) }
                if let node = job.currentNode { Text(L("comfyUI.runningNode", node)).font(.caption).foregroundStyle(.secondary) }
            case .completed:
                HStack {
                    StatusLabel(.success, job.importedAssetIds.isEmpty ? L("common.done") : L("comfyUI.imported", Localization.number(Double(job.importedAssetIds.count))))
                    Spacer()
                    // action: sheets.comfyuiImporteraResultat
                    Button(L("comfyUI.import")) { Task { await c.importResults(job) } }
                        .disabled(c.busy || !session.canEdit)
                    // action: sheets.comfyuiTaBortJobbUr
                    Button(L("comfyUI.removeJob"), systemImage: "xmark") { c.removeJob(job) }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("comfyUI.removeJob.help"))
                }
            case .failed(let error):
                HStack {
                    StatusLabel(.error, UserFacingError.message(for: error)).lineLimit(3)
                    Spacer()
                    // action: sheets.comfyuiTaBortJobbUr
                    Button(L("comfyUI.removeJob"), systemImage: "xmark") { c.removeJob(job) }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("comfyUI.removeJob.help"))
                }
            }
        }
    }
}

private struct WorkflowEditor: View {
    @State var draft: ComfyUIPanel.WorkflowDraft
    let save: (ComfyUIPanel.WorkflowDraft) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    private var jsonValid: Bool { JSONValue.object(parsing: draft.json) != nil }

    var body: some View {
        Form {
            Section {
                FormTextField(L("common.name"), text: $draft.name, prompt: L("comfyUI.name.prompt"), width: nil)
                FormTextArea(L("nameSheet.description"), text: $draft.description, prompt: L("comfyUI.description.prompt"), lines: 1...3)
            }
            Section {
                TextEditor(text: $draft.json)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 200)
                    .editorBorder()
                    .accessibilityLabel(L("comfyUI.json.spoken"))
            } header: {
                Text(L("comfyUI.json.header"))
            } footer: {
                if jsonValid {
                    Text(L("comfyUI.json.hint")).foregroundStyle(.secondary)
                } else {
                    StatusLabel(.error, L("comfyUI.json.invalid"))
                }
            }
        }
        .formStyle(.grouped)
        .toolSheetForm(draft.id == nil ? L("comfyUI.newWorkflow.title") : L("comfyUI.editWorkflow.title"), size: .medium) {
            // action: sheets.comfyuiNyttEllerRedigeratArbetsflode
            ToolSheetFormActions(isDisabled: draft.name.trimmingCharacters(in: .whitespaces).isEmpty || !jsonValid,
                                 isWorking: saving) {
                saving = true
                Task {
                    if await save(draft) { dismiss() }
                    saving = false
                }
            }
        }
    }
}
