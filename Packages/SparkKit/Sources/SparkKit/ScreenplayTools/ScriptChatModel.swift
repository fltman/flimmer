import Foundation
import Observation

/// AI Script Writer thread (private per user + project). Sending streams the reply; the
/// assistant's tools create and change stories/scenes/shots directly on the server (they
/// delete nothing), and every change is listed under the answer that made it.
///
/// In SparkKit now (it was the app's, in ScriptChatPanel.swift), as CopilotModel
/// moved now: a test now shows that Avbryt ends the stream (the request is stopped) and that
/// the history is read afterwards from a task that is not cancelled.
@MainActor
@Observable
public final class ScriptChatModel {
    public typealias Item = ScriptChatTranscript.Item

    public private(set) var messages: [ScriptChatMessage] = []
    public private(set) var attachments: [ScriptChatAttachment] = []
    public private(set) var structure: [StructureStory] = []
    public private(set) var isStreaming = false
    public private(set) var streamingText = ""
    public private(set) var streamingTools: [String] = []
    /// What the running turn has changed so far (each change arrives as it is made).
    public private(set) var streamingChanges: [ScriptChatChange] = []
    /// Changes of a turn whose answer never arrived (cancelled or failed): the history has no
    /// answer to show them under, so they stay here until the next message.
    public private(set) var unfinishedChanges: [ScriptChatChange] = []
    public private(set) var pendingUserText: String?
    public var selectedImageIds: Set<String> = []
    /// The field's text, in the session's `DraftBook` (it outlives a switch of tools, and stays
    /// until the server took the message).
    public var draft: String {
        get { drafts[draftTarget] }
        set { drafts[draftTarget] = newValue }
    }
    @ObservationIgnored public let drafts: DraftBook
    @ObservationIgnored public let draftTarget: DraftTarget
    public var error: String?
    public var notice: String?
    @ObservationIgnored public let api: APIClient
    @ObservationIgnored public let projectId: String
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored public var onProjectChanged: (() -> Void)?
    /// The app's own figures, read when a message is sent.
    @ObservationIgnored public var facts: @MainActor () -> AssistantFacts? = { nil }
    /// What the user is told for an error text the stream sent (the app sets its own wording).
    @ObservationIgnored public var describeText: @MainActor (String) -> String = { $0 }
    /// The URLSession the answer is streamed on (nil: the API's own; tests pass a stubbed one).
    @ObservationIgnored public var streamSession: URLSession?
    /// A proposal being decided ("Gör det" / "Låt bli"), so it is not sent twice.
    public private(set) var deciding: Set<String> = []

    public init(api: APIClient, projectId: String, drafts: DraftBook = DraftBook()) {
        self.api = api
        self.projectId = projectId
        self.drafts = drafts
        // The writer's thread is the project's (private per user), whatever script is open.
        draftTarget = .scriptWriter(scriptId: projectId)
    }

    public func load() async {
        async let h = api.scriptChatHistory(projectId: projectId)
        async let a = api.scriptChatAttachments(projectId: projectId)
        async let s = api.scriptChatStructure(projectId: projectId)
        do {
            (messages, attachments, structure) = try await (h, a, s)
        } catch {
            self.error = drafts.describe(error)
        }
    }

    public func refreshStructure() async {
        if let s = try? await api.scriptChatStructure(projectId: projectId) { structure = s }
    }

    /// User and assistant bubbles; each turn's tool calls and changes are folded into its answer.
    public var items: [Item] { ScriptChatTranscript.items(messages) }

    /// **Paid.** Sends the draft and streams the answer. The text stays in the field until the
    /// server has taken it: the first event of the stream (a token, a tool, a change or `done`),
    /// or a history that ends with it (`finishTurn`). A failure before that leaves the field as
    /// it is, with the reason; nothing is put back over what was written meanwhile.
    public func send() {
        guard !isStreaming, let send = drafts.beginSend(draftTarget) else { return }
        let text = send.text
        error = nil
        notice = nil
        pendingUserText = nil
        streamingText = ""
        streamingTools = []
        streamingChanges = []
        unfinishedChanges = []
        isStreaming = true
        let imageIds = attachments.filter { $0.kind == .image && selectedImageIds.contains($0.id) }.map(\.id)
        let facts = facts()
        sendTask = Task {
            var toolsRan = false
            var finished = false
            var taken = false
            do {
                for try await event in api.streamScriptChatMessage(projectId: projectId, message: text, imageIds: imageIds, facts: facts, session: streamSession) {
                    if !taken, Self.takesTheMessage(event) {
                        // The server has the message: the field empties (unless written in since)
                        // and the question shows as the user's bubble.
                        taken = true
                        drafts.confirm(send)
                        pendingUserText = text
                    }
                    switch event {
                    case .token(let t): streamingText += t
                    case .toolProgress(let names):
                        streamingTools += names
                        toolsRan = true
                        await refreshStructure()
                    case .change(let change):
                        streamingChanges.append(change)
                        toolsRan = true
                    case .done(let count, let changes, _):
                        toolsRan = toolsRan || count > 0
                        if let changes { streamingChanges = changes }
                        finished = true
                    case .error(let message): error = describeText(message)
                    }
                }
            } catch {
                self.error = drafts.describe(error)
            }
            let cancelled = Task.isCancelled
            // A fresh task: this one may be cancelled, which would abort the reloads.
            await Task { await finishTurn(cancelled: cancelled, toolsRan: toolsRan, finished: finished, send: taken ? nil : send) }.value
        }
    }

    /// An event that shows the server has the message.
    public nonisolated static func takesTheMessage(_ event: ScriptChatEvent) -> Bool {
        if case .error = event { return false }
        return true
    }

    /// `send`: the draft when no event said the server took it; the history decides.
    private func finishTurn(cancelled: Bool, toolsRan: Bool, finished: Bool, send: DraftSend? = nil) async {
        if cancelled {
            notice = L("scriptChat.canceled")
        }
        // The server persisted the user message (and, on success, the whole turn).
        let history = try? await api.scriptChatHistory(projectId: projectId)
        if let history { messages = history }
        if let send {
            // The message is in the history: it arrived, and the field empties. Otherwise the
            // text stays in the field, with the reason.
            if let last = history?.last(where: { $0.role == .user }), last.content.trimmingCharacters(in: .whitespacesAndNewlines) == send.text {
                drafts.confirm(send)
            } else {
                drafts.fail(send, message: error ?? L("drafts.notSent.unknown"))
            }
        }
        if toolsRan || cancelled {
            await refreshStructure()
            onProjectChanged?()
        }
        // A finished turn's changes are on its answer in the history, and an interrupted turn's
        // on the row the server stores for it. Until the history shows them (the row comes a
        // moment after a cancel, or the history could not be read) they are kept in view here.
        unfinishedChanges = ScriptChatChangeList.unfinished(streamingChanges, finished: finished, history: history)
        streamingChanges = []
        pendingUserText = nil
        streamingText = ""
        streamingTools = []
        isStreaming = false
    }

    /// Avbryt: the stream ends (its request is stopped); the history is read again afterwards
    /// from a task of its own (`send`), which says what the server kept of the turn.
    public func cancel() { sendTask?.cancel() }

    /// "Gör det" makes a proposed change now (free: no model is asked); "Låt bli" puts it away.
    /// The history is read again either way, so the answer shows the proposal's new state.
    public func decide(_ proposal: ScriptChatProposal, apply: Bool) async {
        guard !deciding.contains(proposal.id) else { return }
        deciding.insert(proposal.id)
        defer { deciding.remove(proposal.id) }
        do {
            let decision = try await api.decideScriptChatProposal(projectId: projectId, proposalId: proposal.id, apply: apply)
            if !decision.changes.isEmpty {
                await refreshStructure()
                onProjectChanged?()
            }
        } catch {
            self.error = drafts.describe(error)
        }
        if let history = try? await api.scriptChatHistory(projectId: projectId) { messages = history }
    }

    public func clearHistory() async {
        do {
            try await api.clearScriptChatHistory(projectId: projectId)
            messages = []
        } catch { self.error = drafts.describe(error) }
    }

    public func upload(_ url: URL) async {
        do {
            // A file picked with fileImporter: read with its security-scoped access.
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let a = try await api.uploadScriptChatAttachment(projectId: projectId, file: url)
            attachments.append(a)
        } catch { self.error = drafts.describe(error) }
    }

    public func delete(_ attachment: ScriptChatAttachment) async {
        do {
            try await api.deleteScriptChatAttachment(projectId: projectId, id: attachment.id)
            attachments.removeAll { $0.id == attachment.id }
            selectedImageIds.remove(attachment.id)
        } catch { self.error = drafts.describe(error) }
    }
}
