import Foundation

/// Where screenplay text that waits on this Mac can go when the server cannot take it as it is:
/// a new script (the screenplay was deleted), the same new
/// project as the canvas (the project is gone or in the trash), or a Fountain file. The journal
/// goes only after what was written has been READ BACK the same; an export takes nothing away.
public enum ScriptJournalRescue {
    /// "<name> (återställt)".
    public static func newName(_ scriptName: String) -> String {
        let name = scriptName.trimmingCharacters(in: .whitespacesAndNewlines)
        return L("scriptJournal.rescue.newName", name.isEmpty ? L("scriptJournal.rescue.unnamed") : name)
    }

    /// A new script in `projectId` with `blocks`: made, its document written (PATCH with
    /// `screenplayJson`), and read back. Throws when any step did not go through or the text read
    /// back is not the same; nothing is let go then.
    @MainActor
    public static func saveAsNewScript(_ blocks: [ScreenplayBlock], name: String, projectId: String, api: APIClient) async throws -> ScriptDocument {
        let made = try await api.createScriptDocument(projectId: projectId, name: name)
        struct Body: Encodable { let screenplayJson: JSONValue }
        let _: ScriptDocument = try await api.patch("/api/scripts/\(made.id)", Body(screenplayJson: ScreenplayJSON.document(from: blocks)))
        let back = try await api.scriptDocuments(projectId: projectId).first { $0.id == made.id }
        guard let back, let json = back.screenplayJson, let read = ScreenplayJSON.blocks(from: json), ScriptJournalReadBack.same(read, blocks) else {
            throw ScriptJournalReadBack.Mismatch()
        }
        return back
    }

    /// A rescued project's scripts (a design decision): each goes into the new
    /// project as its own script, read back, and only then is its journal let go.
    @MainActor
    public static func saveOrphans(_ orphans: [ScriptJournalOrphan], into projectId: String, api: APIClient, journals: ScriptJournals) async throws {
        for orphan in orphans {
            _ = try await saveAsNewScript(orphan.blocks, name: orphan.scriptName, projectId: projectId, api: api)
            journals.retire(orphan)
        }
    }

    /// The text as Fountain.
    public static func fountain(_ blocks: [ScreenplayBlock], name: String) -> String {
        ScreenplayExport.fountain(blocks, title: name)
    }

    /// Exportera…: the text as a Fountain file, written and read back. Takes nothing away.
    @discardableResult
    public static func export(_ blocks: [ScreenplayBlock], name: String, to url: URL) throws -> String {
        let text = fountain(blocks, name: name)
        try Data(text.utf8).write(to: url, options: [.atomic])
        guard (try? String(contentsOf: url, encoding: .utf8)) == text else { throw CocoaError(.fileWriteUnknown) }
        return url.lastPathComponent
    }

    /// A file name for a script's export: its name, without what a file name cannot have.
    public static func fileName(_ scriptName: String) -> String {
        let cleaned = scriptName.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? L("scriptJournal.rescue.unnamed") : cleaned) + ".fountain"
    }

    /// The rescue sheet's row for a script: "Manuset ”X”: text som inte hann sparas".
    public static func row(_ orphan: ScriptJournalOrphan) -> String { L("scriptJournal.rescue.row", orphan.scriptName) }
}

/// Signing out with work that waits on this Mac (the
/// a design decision): ONE question for the canvas and the screenplays together,
/// "Ändringar i 2 projekt har inte sparats på servern.", Behåll (the default, and Esc) and Släng.
public enum SignOutJournals {
    /// The projects with canvas changes or screenplay text waiting; nil: nothing to ask.
    @MainActor
    public static func question(canvas: CanvasJournals, scripts: ScriptJournals, userId: String?) async -> Int? {
        guard let userId, !userId.isEmpty else { return nil }
        _ = canvas.projectCount(userId: userId)   // writes what waits first
        var projects = Set(canvas.store.projectFiles(userId: userId).compactMap { url -> DraftOwner? in
            let workspace = url.deletingLastPathComponent().lastPathComponent.removingPercentEncoding ?? ""
            let project = String(url.lastPathComponent.dropLast(5)).removingPercentEncoding ?? ""
            return DraftOwner(userId: userId, workspaceId: workspace, projectId: project)
        })
        projects.formUnion(await scripts.projects(userId: userId))
        return projects.isEmpty ? nil : projects.count
    }

    /// The screenplays' part of the answer (the canvas's is `SignOutCanvasJournals.answer`):
    /// Behåll writes them out, Släng lets them go, and nothing of them is sent afterwards (`discarded`).
    @MainActor
    public static func answerScripts(_ answer: SignOutCanvasJournals.Answer, scripts: ScriptJournals, userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        switch answer {
        case .keep: Task { await scripts.flushAll() }
        case .discard: scripts.discardAll(userId: userId)
        }
    }

    public static func title(count: Int) -> String { L("journal.signOut.title", count: count) }
    public static var message: String { L("journal.signOut.message") }
}

/// One line of the project window's notice area after the replay of a script journal (plan 5.1).
public struct ScriptJournalProjectLine: Sendable, Equatable, Identifiable {
    public var scriptId: String
    public var scriptName: String
    public var outcome: ScreenplaySession.ReplayOutcome
    /// The text that waits, for Exportera… on a screenplay the server no longer has.
    public var blocks: [ScreenplayBlock]
    public var id: String { scriptId }
    public init(scriptId: String, scriptName: String, outcome: ScreenplaySession.ReplayOutcome, blocks: [ScreenplayBlock] = []) {
        self.scriptId = scriptId
        self.scriptName = scriptName
        self.outcome = outcome
        self.blocks = blocks
    }

    /// The line offers Exportera… (the screenplay is gone: the text can only be had as a file here).
    public var offersExport: Bool { outcome == .scriptGone && !blocks.isEmpty }

    /// A journal at the next open whose screenplay the server no longer lists (deleted, also on a
    /// server without S that acked it): held as gone, kept on disk, and the line offers Exportera….
    @MainActor
    public static func heldAsGone(_ journal: ScriptJournal, name: String) async -> ScriptJournalProjectLine {
        let text = journal.held?.mine ?? journal.text
        if journal.held == nil { journal.hold(ScriptJournalHeld(reason: .scriptGone, mine: text, theirs: [])) }
        await journal.close()
        return ScriptJournalProjectLine(scriptId: journal.key.scriptId, scriptName: name, outcome: .scriptGone, blocks: text)
    }

    /// Nil when there is nothing to say (the server had the text already).
    public var text: String? {
        switch outcome {
        case .sent(let blocks): L("scriptJournal.replay.sent", count: blocks, scriptName)
        case .nothing: nil
        case .waitingForChoice: L("scriptJournal.replay.waiting", scriptName)
        case .scriptGone: L("scriptJournal.replay.gone", scriptName)
        case .kept: L("scriptJournal.replay.kept", scriptName)
        }
    }

    /// Information (sent), or a warning (it waits on this Mac).
    public var isInformation: Bool { if case .sent = outcome { true } else { false } }
}

public extension ScriptJournalRescue {
    /// The banner's projects that have only screenplay text waiting (no canvas journal): a line of
    /// their own, with no canvas changes.
    static func projectsWithoutCanvas(_ scripts: [ScriptJournalOrphan], canvas: [CanvasJournalOrphan]) -> [CanvasJournalOrphan] {
        var seen = Set(canvas.map(\.owner))
        var out: [CanvasJournalOrphan] = []
        for script in scripts where seen.insert(script.key.project).inserted {
            out.append(CanvasJournalOrphan(owner: script.key.project, projectName: script.projectName, entries: []))
        }
        return out
    }
}
