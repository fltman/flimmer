import Foundation

/// What the agent API says about screenplay text that waits on this Mac. Read
/// only: the agent never chooses for the user (Behåll serverns, Släng are the
/// user's: `discardsChanges`), and the text the server has is what `scripts.get` gives as before.
@MainActor
public enum ScriptJournalAgent {
    /// One journal's state: `sending` (connected, on its way), `offline` (waits for the server),
    /// `waitingForChoice` (a collision or a replaced document), `scriptGone`, `readOnly` (a viewer
    /// now), `signedOut` (kept for the next sign-in of the same user).
    public static func state(of journal: ScriptJournal, session: ScreenplaySession?, signedIn: Bool = true) -> String {
        guard signedIn else { return "signedOut" }
        if let held = journal.held {
            return held.reason == .scriptGone ? "scriptGone" : "waitingForChoice"
        }
        guard let session, session.journal === journal else { return "offline" }
        if session.scriptGone { return "scriptGone" }
        if session.journalNotice == .readOnly || !session.canEdit { return "readOnly" }
        return session.isConnected ? "sending" : "offline"
    }

    /// `{state, blocks, since}`: `blocks` is how many blocks differ from what the server confirmed.
    public static func pending(_ journal: ScriptJournal, session: ScreenplaySession?, signedIn: Bool = true) -> JSONValue {
        let text = journal.held?.mine ?? journal.text
        var out: [String: JSONValue] = [
            "state": .string(state(of: journal, session: session, signedIn: signedIn)),
            "blocks": .number(Double(ScreenplayDiff.ops(from: journal.base, to: text).count)),
        ]
        out["since"] = (journal.held?.since ?? journal.waitingSince).map { .string(ISO8601DateFormatter().string(from: $0)) } ?? .null
        return .object(out)
    }

    /// The open project's journals with text that waits (live, or left on disk by a crash or a
    /// closed window), by script.
    public static func waiting(owner: DraftOwner, journals: ScriptJournals) -> [ScriptJournal] {
        journals.liveJournals(project: owner).filter { !$0.isSettled && !$0.retired }.sorted { $0.key.scriptId < $1.key.scriptId }
    }

    /// `status.get`'s `scriptJournal`: `{waiting: [{scriptId, name, state, blocks, since}], orphans}`,
    /// null without an open project. `otherProjects`: how many projects other than
    /// the open one have text waiting on this Mac (the project list's banner says which the server no longer has).
    public static func status(owner: DraftOwner?, open: ScreenplaySession?, journals: ScriptJournals, signedIn: Bool = true) -> JSONValue {
        guard let owner else { return .null }
        var list: [JSONValue] = []
        for journal in waiting(owner: owner, journals: journals) {
            guard case .object(var entry) = pending(journal, session: open, signedIn: signedIn) else { continue }
            entry["scriptId"] = .string(journal.key.scriptId)
            entry["name"] = .string(journal.scriptName)
            list.append(.object(entry))
        }
        for left in journals.store.sessions(in: owner) where !journals.liveJournals(project: owner).contains(where: { $0.sessionId == left.session }) {
            guard let contents = journals.store.read(left.key, session: left.session), !contents.isSettled else { continue }
            let state = contents.checkpoint.held.map { $0.reason == .scriptGone ? "scriptGone" : "waitingForChoice" } ?? (signedIn ? "offline" : "signedOut")
            list.append(.object([
                "scriptId": .string(left.key.scriptId), "name": .string(contents.checkpoint.scriptName), "state": .string(state),
                "blocks": .number(Double(ScreenplayDiff.ops(from: contents.base, to: contents.checkpoint.held?.mine ?? contents.wanted).count)),
                "since": .string(ISO8601DateFormatter().string(from: contents.checkpoint.held?.since ?? contents.checkpoint.writtenAt)),
            ]))
        }
        let others = journals.store.projectsWithWaitingText(userId: owner.userId).filter { $0 != owner }.count
        return .object(["waiting": .array(list), "otherProjects": .number(Double(others))])
    }

    /// `scripts.get`'s `pending` for one script: null when nothing of it waits.
    public static func pending(scriptId: String, owner: DraftOwner?, open: ScreenplaySession?, journals: ScriptJournals) -> JSONValue {
        guard let owner, case .object(let status) = status(owner: owner, open: open, journals: journals),
              case .array(let list) = status["waiting"] ?? .null else { return .null }
        for case .object(var entry) in list where entry["scriptId"] == .string(scriptId) {
            entry["scriptId"] = nil
            entry["name"] = nil
            return .object(entry)
        }
        return .null
    }
}

// MARK: - The two choices that keep the text

public extension ScriptJournalAgent {
    /// What of `scriptId` waits for the user's choice, after the schema, the requirement and the
    /// price (checked by `AgentAPI`) and before anything is written: 422
    /// `nothing_waiting` when nothing of it waits for a choice (text on its way is sent by
    /// Flimmer itself), 422 `script_gone` for a branch of a screenplay the server no longer has.
    static func waitingForChoice(scriptId: String, owner: DraftOwner, open: ScreenplaySession?, journals: ScriptJournals,
                                 branch: Bool) throws -> ScriptJournalWaiting {
        guard let waiting = ScriptJournalWaiting.find(scriptId: scriptId, owner: owner, open: open, journals: journals) else {
            throw AgentAPIError.unprocessable("nothing_waiting",
                "No text of the script \(scriptId) waits for the user's choice on this Mac (see status.get's scriptJournal). Text that is on its way is sent by Flimmer itself.")
        }
        if branch, waiting.held?.reason == .scriptGone {
            throw AgentAPIError.unprocessable("script_gone",
                "The script \(scriptId) is no longer on the server, so it has no branches. Save the text as a new script with POST /api/v1/scripts/{id}/pending/new-script.")
        }
        return waiting
    }

    /// `scripts.saveAsBranch`: the waiting text as a branch of the script, read back, and
    /// only then let go on this Mac. A failed save or read-back keeps it, and says so.
    static func saveAsBranch(scriptId: String, name: String?, owner: DraftOwner, open: ScreenplaySession?, journals: ScriptJournals,
                             api: APIClient) async throws -> JSONValue {
        let waiting = try waitingForChoice(scriptId: scriptId, owner: owner, open: open, journals: journals, branch: true)
        let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let branch: ScriptBranchDetail
        do {
            branch = try await ScriptJournalChoice.saveAsBranch(waiting, scriptId: scriptId, name: given.isEmpty ? ScriptJournalChoice.defaultBranchName : given,
                                                                api: api, journals: journals)
        } catch {
            throw refusal(error)
        }
        return .object([
            "branch": .object(["id": .string(branch.id), "name": .string(branch.name), "scriptId": .string(branch.scriptId)]),
            "readBack": true,
            "pending": pending(scriptId: scriptId, owner: owner, open: open, journals: journals),
        ])
    }

    /// `scripts.saveAsNewScript`: the waiting text as a new script of the open project, read
    /// back, and only then let go on this Mac (a screenplay that is gone: its journal goes whole).
    static func saveAsNewScript(scriptId: String, name: String?, projectId: String, owner: DraftOwner, open: ScreenplaySession?,
                                journals: ScriptJournals, api: APIClient) async throws -> JSONValue {
        let waiting = try waitingForChoice(scriptId: scriptId, owner: owner, open: open, journals: journals, branch: false)
        let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let scriptName: String = switch waiting {
        case .session(let session): session.journal?.scriptName ?? ""
        case .onDisk(let left): left.scriptName
        }
        let made: ScriptDocument
        do {
            made = try await ScriptJournalChoice.saveAsNewScript(waiting, projectId: projectId, name: given.isEmpty ? ScriptJournalRescue.newName(scriptName) : given,
                                                                 api: api, journals: journals)
        } catch {
            throw refusal(error)
        }
        return .object([
            "script": .object(["id": .string(made.id), "name": .string(made.name)]),
            "readBack": true,
            "pending": pending(scriptId: scriptId, owner: owner, open: open, journals: journals),
        ])
    }

    /// A save or read-back that did not go through: the text is still on this Mac.
    private static func refusal(_ error: Error) -> AgentAPIError {
        if error is ScriptJournalReadBack.Mismatch {
            return AgentAPIError.unprocessable("read_back_failed",
                "What was saved did not read back the same from the server. The text is still on this Mac, unchanged; nothing was let go.")
        }
        return AgentAPIError(.internal, "Flimmer's server answered with an error: \(AgentAPIError.serverWords(error)). The text is still on this Mac, unchanged; nothing was let go.")
            .carrying(error)
    }
}
