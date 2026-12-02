import Foundation
import Observation

// THE USER'S CHOICE FOR SCREENPLAY TEXT THAT WAITS ON THIS MAC (the follow-up of
// ScriptJournal.swift).
//
// Text that collided with the server's, met a replaced document, or belongs to a screenplay that
// is gone waits in the script journal for the user. Two sheets let the user choose: "Din text och
// serverns" (per place Behåll min / Behåll serverns; for all Spara min text som gren…, Lägg in
// min text igen and Släng min text for a replaced document; Exportera…; Senare) and "Manuset
// finns inte längre" (Spara som nytt manus…, Exportera…, Avbryt). The agent API has the two that
// keep the text: `scripts.saveAsBranch` and `scripts.saveAsNewScript`.
//
// NOTHING IS LET GO UNTIL IT IS READ BACK. A branch or a new script is written, read back from
// the server and compared block by block; only then does the journal let its hold go (or, for a
// screenplay that is gone, go whole). A failed save or read-back leaves the journal as it was,
// byte for byte: a journal on disk is not even opened before the read-back has gone through.

/// Where the text of one script that waits for the user's choice is: the open Manus session's,
/// or a journal on disk that a replay or a closed window left held.
@MainActor
public enum ScriptJournalWaiting {
    case session(ScreenplaySession)
    case onDisk(ScriptJournalRecovered)

    /// The held text ("Din text", "På servern", the places), nil once it is let go.
    public var held: ScriptJournalHeld? {
        switch self {
        case .session(let session): session.held
        case .onDisk(let left): left.contents.checkpoint.held
        }
    }

    /// The held text of `scriptId` in `owner`'s project: the open session's first, then a journal
    /// on disk whose lock is free (the oldest). Nil: nothing of it waits for a choice.
    public static func find(scriptId: String, owner: DraftOwner, open: ScreenplaySession?, journals: ScriptJournals) -> ScriptJournalWaiting? {
        let key = ScriptJournalKey(owner, scriptId: scriptId)
        if let open, open.journal?.key == key, open.held != nil { return .session(open) }
        let left = journals.recoverable(in: owner)
            .filter { $0.key == key && $0.contents.checkpoint.held != nil }
            .min { $0.contents.checkpoint.writtenAt < $1.contents.checkpoint.writtenAt }
        return left.map { .onDisk($0) }
    }
}

/// The two choices that keep the text somewhere else, for the sheets and the agent API.
@MainActor
public enum ScriptJournalChoice {
    /// The branch's name when the user gives none: "Min text från den här Macen".
    public static var defaultBranchName: String { L("scriptJournal.branch.defaultName") }

    struct NothingHeld: Error, LocalizedError {
        var errorDescription: String? { L("screenplay.journal.nothingHeld") }
    }

    /// Spara min text som gren…: a branch of `scriptId` with this Mac's text, read back, then the
    /// hold is let go (the journal keeps whatever else it still has to send).
    @discardableResult
    public static func saveAsBranch(_ waiting: ScriptJournalWaiting, scriptId: String, name: String, api: APIClient,
                                    journals: ScriptJournals) async throws -> ScriptBranchDetail {
        switch waiting {
        case .session(let session):
            return try await session.saveMineAsBranch(api: api, scriptId: scriptId, name: name)
        case .onDisk(let left):
            guard let held = left.contents.checkpoint.held else { throw NothingHeld() }
            let branch = try await api.createScriptBranch(scriptId: scriptId, name: name)
            _ = try await api.updateScriptBranch(scriptId: scriptId, branchId: branch.id, blocks: held.mine)
            let back = try await api.scriptBranch(scriptId: scriptId, branchId: branch.id)
            guard ScriptJournalReadBack.same(back.blocks, held.mine) else { throw ScriptJournalReadBack.Mismatch() }
            await letGo(left, held: held, whole: false, journals: journals)
            return back
        }
    }

    /// Spara som nytt manus…: a new script in `projectId` with this Mac's text, read back, then the
    /// journal goes (a screenplay that is gone) or lets its hold go (one that is still there).
    @discardableResult
    public static func saveAsNewScript(_ waiting: ScriptJournalWaiting, projectId: String, name: String, api: APIClient,
                                       journals: ScriptJournals) async throws -> ScriptDocument {
        switch waiting {
        case .session(let session):
            return try await session.saveMineAsNewScript(api: api, projectId: projectId, name: name)
        case .onDisk(let left):
            guard let held = left.contents.checkpoint.held else { throw NothingHeld() }
            let made = try await ScriptJournalRescue.saveAsNewScript(held.mine, name: name, projectId: projectId, api: api)
            await letGo(left, held: held, whole: held.reason == .scriptGone, journals: journals)
            return made
        }
    }

    /// After the read-back: the journal on disk is taken over (its lock) to let its hold go, or to
    /// go whole. Taken by another Flimmer meanwhile, or held anew: left as it is (the text is then
    /// in both places, never in neither).
    static func letGo(_ left: ScriptJournalRecovered, held: ScriptJournalHeld, whole: Bool, journals: ScriptJournals) async {
        guard let journal = await journals.adopt(left) else { return }
        guard journal.held == held else { await journal.close(); return }
        if whole {
            journal.retire()
            await journal.waitForDisk()
        } else {
            journal.releaseHold()
            await journal.close()
        }
    }
}

/// The model of the two sheets (the views are the app's, `ScriptJournalViews.swift`): which sheet,
/// what it offers, what it suggests, and what each button does. Nothing is chosen by itself and no
/// button is the default: Return chooses nothing; Esc is Senare (or Avbryt), which leaves the text.
@MainActor
@Observable
public final class ScriptJournalSheet: Identifiable {
    public enum Kind: Sendable, Equatable {
        /// "Din text och serverns": collisions, or a replaced document.
        case yourTextAndTheServers
        /// "Manuset finns inte längre": the screenplay is gone, the project is still there.
        case scriptGone
    }

    /// The sheets' buttons (Exportera… is the view's: a save panel, it takes nothing away).
    public enum Choice: Sendable, Equatable {
        /// Behåll min, for one place.
        case keepMine(ScriptJournalConflict)
        /// Behåll serverns, for one place (the user's side of it goes).
        case keepTheirs(ScriptJournalConflict)
        /// Spara min text som gren….
        case saveAsBranch
        /// Lägg in min text igen (a replaced document): one ⌘Z step.
        case putMineBack
        /// Släng min text (after its own confirmation).
        case discardMine
        /// Spara som nytt manus….
        case saveAsNewScript
        /// Senare / Avbryt: nothing changes, the text stays on this Mac.
        case later
    }

    public let id = UUID()
    @ObservationIgnored public let waiting: ScriptJournalWaiting
    public let scriptId: String
    public let scriptName: String
    public let projectId: String
    @ObservationIgnored let api: APIClient
    @ObservationIgnored let journals: ScriptJournals
    public let kind: Kind
    /// The name of the branch or the new script (the sheet's field).
    public var name: String
    public private(set) var working = false
    /// The last choice that did not go through (the text is still held).
    public private(set) var failure: (any Error)?
    /// The sheet closes: chosen, or Senare.
    public private(set) var isFinished = false
    /// A journal on disk whose hold was let go (a session's own `held` says it for a session).
    private var letGoOnDisk = false

    public init(_ waiting: ScriptJournalWaiting, scriptId: String, scriptName: String, projectId: String, api: APIClient,
                journals: ScriptJournals = .shared) {
        self.waiting = waiting
        self.scriptId = scriptId
        self.scriptName = scriptName
        self.projectId = projectId
        self.api = api
        self.journals = journals
        let gone = waiting.held?.reason == .scriptGone
        kind = gone ? .scriptGone : .yourTextAndTheServers
        name = gone ? ScriptJournalRescue.newName(scriptName) : ScriptJournalChoice.defaultBranchName
    }

    public var held: ScriptJournalHeld? { letGoOnDisk ? nil : waiting.held }
    /// The places that collide (empty for a replaced document).
    public var conflicts: [ScriptJournalConflict] { held?.reason == .conflict ? held?.conflicts ?? [] : [] }
    public var isReplaced: Bool { held?.reason == .replaced }
    /// "Din text": what Exportera… writes.
    public var mine: [ScreenplayBlock] { held?.mine ?? [] }
    public var theirs: [ScreenplayBlock] { held?.theirs ?? [] }
    private var hasSession: Bool { if case .session = waiting { true } else { false } }

    /// What this sheet offers. The places' Behåll min / Behåll serverns and the whole text's Lägg
    /// in min text igen and Släng min text need the open editor; a journal on disk offers the
    /// choices that keep the text (and Exportera…, Senare).
    public var offers: [Choice] {
        switch kind {
        case .scriptGone: return [.saveAsNewScript, .later]
        case .yourTextAndTheServers:
            var out: [Choice] = []
            if hasSession { out += conflicts.flatMap { [Choice.keepMine($0), .keepTheirs($0)] } }
            out.append(.saveAsBranch)
            if hasSession, isReplaced { out += [.putMineBack, .discardMine] }
            out.append(.later)
            return out
        }
    }

    /// The choice the sheet puts first and marks as suggested; never the default button. A replaced
    /// document: Spara min text som gren… (a design decision); a screenplay that is gone:
    /// Spara som nytt manus…; collisions: none (each place is the user's to choose).
    public var suggested: Choice? {
        switch kind {
        case .scriptGone: .saveAsNewScript
        case .yourTextAndTheServers: isReplaced ? .saveAsBranch : nil
        }
    }

    /// Whether a choice lets the user's text go (Behåll serverns, Släng min text): the sheet asks
    /// before Släng, and neither is ever the default.
    public static func discardsMine(_ choice: Choice) -> Bool {
        switch choice {
        case .keepTheirs, .discardMine: true
        default: false
        }
    }

    /// The name the sheet's field has, or the default for an empty field.
    var chosenName: String {
        let given = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !given.isEmpty { return given }
        return kind == .scriptGone ? ScriptJournalRescue.newName(scriptName) : ScriptJournalChoice.defaultBranchName
    }

    /// Does what the button says, with the SparkKit choice of the same name
    /// (`ScreenplaySession.keepMine`, `keepTheirs`, `putMineBack`, `discardHeld`,
    /// `ScriptJournalChoice.saveAsBranch`, `saveAsNewScript`). The sheet closes when nothing is held
    /// any more, or on Senare.
    public func choose(_ choice: Choice) async {
        guard !working else { return }
        failure = nil
        switch choice {
        case .later:
            isFinished = true
            return
        case .keepMine(let conflict):
            if case .session(let session) = waiting { session.keepMine(conflict) }
        case .keepTheirs(let conflict):
            if case .session(let session) = waiting { session.keepTheirs(conflict) }
        case .putMineBack:
            if case .session(let session) = waiting { session.putMineBack(name: L("scriptJournal.putMineBack.step")) }
        case .discardMine:
            if case .session(let session) = waiting { session.discardHeld() }
        case .saveAsBranch, .saveAsNewScript:
            working = true
            defer { working = false }
            do {
                if choice == .saveAsBranch {
                    try await ScriptJournalChoice.saveAsBranch(waiting, scriptId: scriptId, name: chosenName, api: api, journals: journals)
                } else {
                    try await ScriptJournalChoice.saveAsNewScript(waiting, projectId: projectId, name: chosenName, api: api, journals: journals)
                }
                if case .onDisk = waiting { letGoOnDisk = true }
            } catch {
                failure = error
            }
        }
        if held == nil { isFinished = true }
    }
}

public extension ScreenplaySession.JournalNotice {
    /// The sheet the Manus band's Visa opens: "Din text och serverns" for collisions and a replaced
    /// document, "Manuset finns inte längre" for a screenplay that is gone. Nil: the band offers
    /// Exportera… only (a viewer now, a change too large) or is information.
    var sheet: ScriptJournalSheet.Kind? {
        switch self {
        case .conflict, .replaced: .yourTextAndTheServers
        case .scriptGone: .scriptGone
        case .sent, .readOnly, .tooLarge: nil
        }
    }
}
