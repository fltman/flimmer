import Foundation
import Observation

/// The Copilot's turns as the window shows them: one per server id, and one per
/// client turn id and role.
public enum CopilotTurns {
    /// Every id once, in the order first seen (a history read twice, or read again after a send,
    /// never shows a turn twice), and a question or reply with the same client turn id once.
    public static func deduplicated(_ messages: [CopilotMessage]) -> [CopilotMessage] {
        var seen = Set<String>()
        var turns = Set<String>()
        return messages.filter { message in
            guard seen.insert(message.id).inserted else { return false }
            if let turn = message.clientTurnId { return turns.insert("\(message.role):\(turn)").inserted }
            return true
        }
    }

    /// How far the server's clock may be from this Mac's when a turn is matched by its time.
    public static let clockTolerance: TimeInterval = 300

    /// After a failed send: did the server keep the question anyway? With a client turn id
    /// it is the question with that id, exactly. Without one (an
    /// older server, or a turn from before), the server's chat answer carries no turn id and a
    /// failed send has no answer at all, so the turn is matched by what it says: the
    /// history's LAST user turn, with the text that was sent, with an id that was not there
    /// before the send, and (when the server says when) not older than the send. Nil when it is
    /// not there: the text stays in the field.
    public static func landed(_ text: String, in history: [CopilotMessage], before prior: [CopilotMessage],
                              sentAt: Date, clientTurnId: String? = nil) -> CopilotMessage? {
        if let clientTurnId {
            return history.first { $0.role == "user" && $0.clientTurnId == clientTurnId }
        }
        guard let last = history.last(where: { $0.role == "user" }) else { return nil }
        let known = Set(prior.map(\.id))
        guard !known.contains(last.id),
              last.content.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        if let at = last.timestamp, at < sentAt.addingTimeInterval(-clockTolerance) { return nil }
        return last
    }

    /// The reply to the question `question` in `history`: by the client turn id when it has one,
    /// else the next assistant turn after it.
    public static func reply(to question: CopilotMessage, in history: [CopilotMessage]) -> CopilotMessage? {
        if let turn = question.clientTurnId { return history.first { $0.role == "assistant" && $0.clientTurnId == turn } }
        guard let index = history.firstIndex(where: { $0.id == question.id }) else { return nil }
        return history[(index + 1)...].first { $0.role == "assistant" }
    }
}

/// A turn whose earlier send the server is still answering (409 `turn_in_progress`): the
/// question stays as a bubble with a spinner, and Skicka does nothing for it, until the reply is
/// in the history or the wait is over.
public struct CopilotPendingTurn: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// "Svaret är på väg från förra försöket."
        case waiting
        /// "Svaret kom inte fram. Skicka igen?" `sameId`: the server let the turn go, so Skicka
        /// igen sends it with the same id; false: it still holds it, and a new send is a new call.
        case timedOut(sameId: Bool)
    }
    public var text: String
    public var clientTurnId: String
    public var state: State

    public var line: String {
        switch state {
        case .waiting: L("copilot.pending.waiting")
        case .timedOut: L("copilot.pending.timedOut")
        }
    }

    /// Said beside Skicka igen when the retry is a new paid call.
    public var costNote: String? {
        if case .timedOut(sameId: false) = state { return L("copilot.pending.newCall") }
        return nil
    }
}

/// Copilot conversation state. Sending a message calls a paid LLM; actions run only on click.
@MainActor
@Observable
public final class CopilotModel {
    public private(set) var messages: [CopilotMessage] = []
    public private(set) var isSending = false
    public var error: String?
    /// The field's text, in the session's `DraftBook`: it stays there until the reply came.
    public var draft: String {
        get { drafts[.copilot] }
        set { drafts[.copilot] = newValue }
    }
    @ObservationIgnored public let drafts: DraftBook
    /// The server asks before every listening call (`ServerInfo.audioAnalysisAsks`): nil until
    /// it has answered. Anything but true turns the listening off in each request, and false
    /// shows the line about it (`CopilotListening`).
    public private(set) var serverAsksBeforeListening: Bool?
    /// The turn the server is still answering from an earlier send, if any.
    public private(set) var pending: CopilotPendingTurn?
    /// The id to read the next older page of the history with; nil at the start of the
    /// conversation, and from an older server, which gives its 100 oldest turns in one go.
    public private(set) var olderCursor: String?
    public private(set) var isLoadingOlder = false
    /// How long to wait between reads of the history after a 409 (2, 4, 8, 16 and 30 s: 60 s in all).
    @ObservationIgnored public var waitSchedule: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30)]
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let projectId: String
    @ObservationIgnored private var loaded = false

    public init(api: APIClient, projectId: String, drafts: DraftBook) {
        self.api = api
        self.projectId = projectId
        self.drafts = drafts
    }

    /// Asks the server once (per client) whether it asks before listening.
    public func checkListening() async {
        serverAsksBeforeListening = await api.serverAsksBeforeListening()
    }

    /// The newest page (a server with turn ids) or the old order (an older server).
    public func loadHistory() async {
        guard !loaded else { return }
        loaded = true
        if await api.serverKeepsCopilotTurnIds() {
            if let page = try? await api.copilotHistoryPage(projectId: projectId) {
                messages = CopilotTurns.deduplicated(page.messages + messages)
                olderCursor = page.nextCursor
            }
        } else if let history = try? await api.copilotHistory(projectId: projectId) {
            messages = CopilotTurns.deduplicated(history)
        }
    }

    /// The next older page, put before what is shown (the user scrolled to the top).
    public func loadOlder() async {
        guard let cursor = olderCursor, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        guard let page = try? await api.copilotHistoryPage(projectId: projectId, before: cursor) else { return }
        messages = CopilotTurns.deduplicated(page.messages + messages)
        olderCursor = page.nextCursor
    }

    /// `clientTools`: the operations of the siblings the message concerns (Jämmer's gain,
    /// echo, …), which the model may call; those calls come back as `sibling_call` actions for
    /// the app to run. Returns the reply, nil when nothing was sent or it failed.
    ///
    /// The text stays in the field until the reply came (no bubble of its own meanwhile: it would
    /// stand twice); then the question and the reply are added and the field is emptied, unless
    /// more was written while waiting. A failure leaves the field as it is, with the reason,
    /// unless the history read again shows that the server kept the turn anyway: then the
    /// turn is shown and the field emptied as after a success, and nothing is sent again.
    ///
    /// To a server that keeps turn ids the send carries the draft's `clientTurnId` (the same
    /// text sent again has the same id, so the server runs it once), the turn is found again by
    /// that id, and a 409 `turn_in_progress` waits for the earlier send's reply (`pending`).
    @discardableResult
    public func send(context: CopilotContext, clientTools: [SiblingTool] = []) async -> CopilotMessage? {
        if case .waiting = pending?.state { return nil }
        guard !isSending, let send = drafts.beginSend(.copilot) else { return nil }
        let text = send.text
        error = nil
        let prior = messages
        let sentAt = Date()
        isSending = true
        defer { isSending = false }
        let keepsIds = await api.serverKeepsCopilotTurnIds()
        let clientTurnId = keepsIds ? drafts.turnId(for: .copilot, text: text) : nil
        if pending?.clientTurnId != clientTurnId { pending = nil }
        do {
            await checkListening()
            let answer = try await api.copilotChatTurn(projectId: projectId, message: text, context: context, history: prior,
                                                       clientTools: clientTools,
                                                       disableAudioAnalysis: CopilotListening.disables(serverAsks: serverAsksBeforeListening),
                                                       clientTurnId: clientTurnId)
            pending = nil
            let question = CopilotMessage(id: answer.userTurnId ?? UUID().uuidString, role: "user", content: text, clientTurnId: answer.clientTurnId)
            messages = CopilotTurns.deduplicated(messages + [question, answer.reply])
            drafts.confirm(send)
            // An older server's answer has no ids: read them, so that executed actions can be kept.
            if answer.userTurnId == nil { await reloadIds() }
            return messages.last
        } catch {
            if let clientTurnId, Self.isTurnInProgress(error) {
                return await waitForEarlierSend(send, clientTurnId: clientTurnId)
            }
            // The answer may have been lost after the server kept the turn: read the history
            // again before the text is offered for a second (paid) send.
            if let history = await newestHistory(),
               let turn = CopilotTurns.landed(text, in: history, before: prior, sentAt: sentAt, clientTurnId: clientTurnId),
               let reply = CopilotTurns.reply(to: turn, in: history) {
                show(history)
                drafts.confirm(send)
                return reply
            }
            let message = drafts.describe(error)
            self.error = message
            drafts.fail(send, message: message)
            return nil
        }
    }

    static func isTurnInProgress(_ error: any Error) -> Bool {
        if case .server(409, _, let answer?) = error as? APIError { return answer.code == "turn_in_progress" }
        return false
    }

    /// 409 `turn_in_progress`: the server is still waiting for the model for this turn (an
    /// earlier send that timed out here). The history is read again after 2, 4, 8, 16 and 30 s;
    /// when the reply is there it is shown and the field emptied. After 60 s without it:
    /// "Svaret kom inte fram. Skicka igen?", and Skicka igen sends the same id if the server let
    /// the turn go (it is no longer in the history), else a new one (a new call: it may cost).
    private func waitForEarlierSend(_ send: DraftSend, clientTurnId: String) async -> CopilotMessage? {
        pending = CopilotPendingTurn(text: send.text, clientTurnId: clientTurnId, state: .waiting)
        var history: [CopilotMessage]?
        for delay in waitSchedule {
            try? await Task.sleep(for: delay)
            history = await newestHistory()
            if let history, let question = CopilotTurns.landed(send.text, in: history, before: [], sentAt: .distantPast, clientTurnId: clientTurnId),
               let reply = CopilotTurns.reply(to: question, in: history) {
                show(history)
                pending = nil
                drafts.confirm(send)
                return reply
            }
        }
        let held = history?.contains { $0.role == "user" && $0.clientTurnId == clientTurnId } ?? true
        if held { drafts.forgetTurnId(.copilot) }
        pending = CopilotPendingTurn(text: send.text, clientTurnId: clientTurnId, state: .timedOut(sameId: !held))
        drafts.fail(send, message: L("copilot.pending.timedOut"))
        return nil
    }

    /// The newest turns as the server has them now (the first page, or the old order).
    private func newestHistory() async -> [CopilotMessage]? {
        if await api.serverKeepsCopilotTurnIds() { return try? await api.copilotHistoryPage(projectId: projectId).messages }
        return try? await api.copilotHistory(projectId: projectId)
    }

    /// What the history says, with what is shown before it (older pages stay).
    private func show(_ history: [CopilotMessage]) {
        let known = Set(history.map(\.id))
        messages = CopilotTurns.deduplicated(messages.filter { !known.contains($0.id) } + history)
    }

    /// After the app ran a reply's sibling calls (or answered its `more_tools`): the results go
    /// back as tool results, and the model answers (one more paid message). Returns the reply.
    @discardableResult
    public func continueAfterSiblings(_ results: [SiblingToolResult], context: CopilotContext, clientTools: [SiblingTool]) async -> CopilotMessage? {
        guard !results.isEmpty, !isSending else { return nil }
        error = nil
        isSending = true
        defer { isSending = false }
        do {
            await checkListening()
            let answer = try await api.copilotChatTurn(projectId: projectId, message: nil, context: context, history: messages,
                                                       clientTools: clientTools, toolResults: results,
                                                       disableAudioAnalysis: CopilotListening.disables(serverAsks: serverAsksBeforeListening))
            messages.append(answer.reply)
            // A server with turn ids gave the reply its id; an older one did not.
            if !(await api.serverKeepsCopilotTurnIds()) { await reloadIds() }
            return messages.last
        } catch {
            self.error = drafts.describe(error)
            return nil
        }
    }

    /// An older server's response carries no ids; reload so executed actions can be persisted.
    private func reloadIds() async {
        if let history = try? await api.copilotHistory(projectId: projectId), history.count >= messages.count {
            messages = CopilotTurns.deduplicated(history)
        }
    }

    public func markExecuted(_ message: CopilotMessage, index: Int) {
        guard let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        guard !messages[i].executedActions.contains(index) else { return }
        messages[i].executedActions.append(index)
        let executed = messages[i].executedActions
        let api = api, projectId = projectId
        Task { try? await api.markCopilotActions(projectId: projectId, messageId: message.id, executed: executed) }
    }

    public func clear() async {
        try? await api.clearCopilotHistory(projectId: projectId)
        messages = []
        olderCursor = nil
        pending = nil
    }
}
