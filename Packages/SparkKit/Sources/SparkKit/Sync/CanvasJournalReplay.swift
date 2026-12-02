import Foundation
import Observation

/// The project's journal sent when the project opens again (`CanvasJournal`).
///
/// 1. The server's canvas is read (`GET …/canvas`).
/// 2. Each entry's `base` is compared with the server's node now, as the server stores it
///    (`CanvasNode.matchesStored`: GET has no `updatedAt`, so the content is compared):
///    - equal (or a new node the server does not have): sent, all of them in ONE PATCH, and gone
///      from the journal when the server confirms it;
///    - the server has what the entry wants already (a save whose answer was lost): confirmed by
///      that, nothing is sent;
///    - different, or deleted on the server: a CONFLICT, not sent. The sheet asks, per object or
///      for all: Behåll mina (sent; a node the server deleted is made again) or Ta serverns (the
///      entry goes). Nothing is chosen automatically; Esc (`later`) leaves the journal for the
///      next open, and the sheet can be opened again from the canvas.
/// 3. The server cannot be reached, the session has ended (401), or the project is gone: the
///    journal stays. Offline and after a new sign-in as the same user it is replayed when the
///    project opens or the server answers again; a project gone has its own sheet
///    (`CanvasJournalRescue`).
@MainActor
@Observable
public final class CanvasJournalReplay {
    public struct Conflict: Sendable, Hashable, Identifiable {
        public var entry: CanvasJournalEntry
        /// The server's node now (nil: the server deleted it).
        public var server: CanvasNode?
        public var id: String { entry.nodeId }
        /// The server deleted the node while this Mac changed it: Behåll mina makes it again.
        public var deletedOnServer: Bool { server == nil && entry.op == .upsert }
        /// This Mac removed the node, which the server changed meanwhile: Behåll mina removes it.
        public var removedHere: Bool { entry.op == .remove }

        public init(entry: CanvasJournalEntry, server: CanvasNode?) {
            self.entry = entry
            self.server = server
        }

        /// The row's name: the node's kind and what it says or shows ("Lapp: Ring Anna").
        public var title: String {
            (entry.node ?? entry.base ?? server)?.spokenLabel ?? entry.nodeId
        }

        /// What happened, in one line.
        public var detail: String {
            if deletedOnServer { return L("canvasJournal.conflict.deletedOnServer") }
            if removedHere { return L("canvasJournal.conflict.removedHere") }
            return L("canvasJournal.conflict.changedOnServer")
        }
    }

    public enum Status: Sendable, Equatable {
        /// Nothing done yet, or nothing to do.
        case idle
        case running
        /// Everything that could go has gone (conflicts may wait for the user).
        case done
        /// The server could not be reached: replayed when it answers again.
        case offline
        /// The session ended (401): replayed after the next sign-in as the same user.
        case signedOut
        /// The server no longer has the project: `CanvasJournalRescue`.
        case projectGone
        /// Another error; the journal stays.
        case failed(String)
    }

    /// The conflicts waiting for the user's choice.
    public private(set) var conflicts: [Conflict] = []
    /// The sheet is showing.
    public var showsConflicts = false
    public private(set) var status: Status = .idle
    /// The PATCHes this replay sent (for the notice and tests).
    public private(set) var sentSaves = 0
    /// The last save the server refused because nodes name a file the user cannot reach.
    public private(set) var mediaRefusal: CanvasMediaRefusal?

    @ObservationIgnored public let journal: CanvasJournal
    @ObservationIgnored private let saver: CanvasSaver
    @ObservationIgnored private weak var canvas: CanvasModel?
    @ObservationIgnored private let fetch: @MainActor () async throws -> [CanvasNode]
    /// How a failure is said (the app sets its own words).
    @ObservationIgnored public var describe: (any Error) -> String = { $0.localizedDescription }

    public init(journal: CanvasJournal, saver: CanvasSaver, canvas: CanvasModel?, fetch: @escaping @MainActor () async throws -> [CanvasNode]) {
        self.journal = journal
        self.saver = saver
        self.canvas = canvas
        self.fetch = fetch
    }

    /// Something in the journal still waits for the server or the user.
    public var hasWaiting: Bool { !journal.isEmpty }

    /// Splits the entries by what the server has now.
    public static func classify(_ entries: [CanvasJournalEntry], server nodes: [CanvasNode])
        -> (send: [CanvasJournalEntry], done: [CanvasJournalEntry], conflicts: [Conflict]) {
        let server = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        var send: [CanvasJournalEntry] = [], done: [CanvasJournalEntry] = [], conflicts: [Conflict] = []
        for entry in entries {
            let now = server[entry.nodeId]
            if sameAsStored(now, entry.wanted) {
                done.append(entry)
            } else if sameAsStored(now, entry.base) {
                send.append(entry)
            } else {
                conflicts.append(Conflict(entry: entry, server: now))
            }
        }
        return (send, done, conflicts)
    }

    /// Reads the server's canvas and sends what may go (see the type). Does nothing while it runs
    /// already or when the journal is empty.
    public func run() async {
        guard status != .running, !journal.isEmpty else { return }
        status = .running
        let server: [CanvasNode]
        do { server = try await fetch() } catch {
            status = Self.status(for: error, describe: describe)
            return
        }
        let (send, done, found) = Self.classify(journal.pending, server: server)
        if !done.isEmpty {
            // The server has these already: its own answer confirms them.
            journal.confirmed(upserts: done.compactMap(\.wanted), removals: done.filter { $0.op == .remove }.map(\.nodeId))
        }
        conflicts = found
        showsConflicts = !found.isEmpty
        if !send.isEmpty, let failure = await push(Set(send.map(\.nodeId))) {
            status = Self.status(for: failure, describe: describe)
            return
        }
        status = .done
    }

    /// Behåll mina, for these conflicts: sent (a node the server deleted is made again, a node
    /// removed here is removed there). They leave the sheet when the server confirmed them.
    public func keepMine(_ ids: Set<String>) async {
        let ids = ids.intersection(conflicts.map(\.id))
        guard !ids.isEmpty else { return }
        if let failure = await push(ids) {
            status = Self.status(for: failure, describe: describe)
            return
        }
        conflicts.removeAll { ids.contains($0.id) }
        if conflicts.isEmpty { showsConflicts = false }
        status = .done
    }

    /// Ta serverns, for these conflicts: the user's changes go, the server's stay (also shown).
    public func takeServers(_ ids: Set<String>) {
        let chosen = conflicts.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        journal.takeServers(Set(chosen.map(\.id)), server: Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, $0.server) }))
        canvas?.adoptSaved(upserts: chosen.compactMap(\.server), removals: chosen.filter { $0.server == nil }.map(\.id))
        conflicts.removeAll { ids.contains($0.id) }
        if conflicts.isEmpty { showsConflicts = false }
    }

    /// Avbryt / Esc: nothing is chosen; the journal stays for the next open, and the sheet can
    /// be opened again from the canvas (`showAgain`).
    public func later() { showsConflicts = false }

    public func showAgain() { showsConflicts = !conflicts.isEmpty }

    /// Sends the entries of `ids` as they are when it is their turn (`CanvasSaver`, one save at a
    /// time), in one PATCH; on success the canvas shows them. The error, if it failed.
    private func push(_ ids: Set<String>) async -> (any Error)? {
        var sent: (upserts: [CanvasNode], removals: [String]) = ([], [])
        let outcome = await saver.sendJournal { [journal] in
            let entries = ids.sorted().compactMap { journal.entries[$0] }
            sent = (entries.compactMap(\.wanted), entries.filter { $0.op == .remove }.map(\.nodeId))
            return sent
        }
        switch outcome {
        case .nothingToSave:
            return nil
        case .saved:
            sentSaves += 1
            canvas?.adoptSaved(upserts: sent.upserts, removals: sent.removals)
            return nil
        case .failed(let error):
            return error
        case .refused(let refusal):
            // Nodes that name a file the user cannot reach: they stay in the journal,
            // the window says which, and the rest goes once more without them (a smaller save,
            // never the same one again).
            mediaRefusal = refusal
            let rest = ids.subtracting(refusal.nodeIds)
            guard !rest.isEmpty, rest.count < ids.count else { return nil }
            return await push(rest)
        }
    }

    static func status(for error: any Error, describe: (any Error) -> String) -> Status {
        if case APIError.unauthorized = error { return .signedOut }
        if case APIError.server(404, _, _) = error { return .projectGone }
        if OfflineState.isUnreachable(error) { return .offline }
        return .failed(describe(error))
    }

    public static var title: String { L("canvasJournal.conflict.title") }
    public static func message(count: Int) -> String { L("canvasJournal.conflict.message", count: count) }
    public static var keepMineTitle: String { L("canvasJournal.conflict.keepMine") }
    public static var takeServersTitle: String { L("canvasJournal.conflict.takeServers") }
    public static var keepAllTitle: String { L("canvasJournal.conflict.keepAll") }
    public static var takeAllTitle: String { L("canvasJournal.conflict.takeAll") }
    public static var laterTitle: String { L("canvasJournal.conflict.later") }
    public static func waiting(count: Int) -> String { L("canvasJournal.conflict.waiting", count: count) }
    public static var showTitle: String { L("canvasJournal.conflict.show") }

    /// The line the canvas shows when the replay could not send (not offline or signed out:
    /// those are said by the app already), or nil.
    public var failureNotice: String? {
        if case .failed(let reason) = status { return L("canvasJournal.replay.failed", reason) }
        return nil
    }

    /// The warning when the journal could not be read when the project opened (moved aside).
    public var unreadableNotice: String? {
        guard journal.wasUnreadable else { return nil }
        return L("canvasJournal.unreadable", journal.movedAside?.lastPathComponent ?? "")
    }
}

/// A journal whose project the server no longer has for this user (deleted, emptied from the
/// trash, in the trash, or the user removed): its changes are kept until the user chooses.
public struct CanvasJournalOrphan: Sendable, Hashable, Identifiable {
    public var owner: DraftOwner
    public var projectName: String
    public var entries: [CanvasJournalEntry]
    /// The whole canvas as the server had it when the first change began to wait (the journal's
    /// `<project>.base.json`). Empty for a journal written before it existed.
    public var base: [CanvasNode]
    /// Where they are on this Mac: the journal and its base.
    public var files: [URL]
    public var id: String { owner.projectId }

    public init(owner: DraftOwner, projectName: String, entries: [CanvasJournalEntry], base: [CanvasNode] = [], files: [URL] = []) {
        self.owner = owner
        self.projectName = projectName
        self.entries = entries
        self.base = base
        self.files = files
    }

    /// The canvas as this Mac has it: the base with the journal on top (a changed node as this
    /// Mac has it, a removed one left out), by the old ids.
    public var canvas: [CanvasNode] {
        var byId = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for entry in entries {
            switch entry.op {
            case .upsert: byId[entry.nodeId] = entry.node ?? entry.base
            case .remove: byId[entry.nodeId] = nil
            }
        }
        return byId.values.sorted { ($0.zIndex, $0.id) < ($1.zIndex, $1.id) }
    }
}

/// What a project the server no longer has offers for its waiting canvas changes: **Spara som
/// nytt projekt** (a new project with the journal's nodes), **Exportera** (the nodes as a file),
/// or Avbryt (Esc: the journal stays for next time, e.g. until the project is restored).
public enum CanvasJournalRescue {
    /// The new project's canvas: the old project's whole canvas as the journal's base has it (as
    /// the server had it; with what it confirmed since), with the journal on top
    /// (`CanvasJournalOrphan.canvas`). Not the offline copy: a sign-out removes that, the base
    /// stays with the journal. Every node gets a new id (node ids are global on the server, and a
    /// project in the trash still holds the old ones), and a group's members follow their group.
    public static func nodes(of orphan: CanvasJournalOrphan) -> [CanvasNode] {
        let canvas = orphan.canvas
        let ids = Dictionary(uniqueKeysWithValues: canvas.map(\.id).sorted().map { ($0, UUID().uuidString.lowercased()) })
        return canvas.map { node in
            var copy = node
            copy.id = ids[node.id] ?? node.id
            if let group = node.groupId { copy.groupId = ids[group] ?? group }
            for (key, value) in node.data {
                if let text = value.stringValue, let new = ids[text] { copy.data[key] = .string(new) }
            }
            return copy
        }
    }

    /// The name of the new project: "<name> (återställd)".
    public static func newName(for orphan: CanvasJournalOrphan) -> String {
        let name = orphan.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        return L("canvasJournal.rescue.newName", name.isEmpty ? L("canvasJournal.rescue.unnamed") : name)
    }

    /// The new project's canvas, read back, did not have every node that was saved to it.
    public struct NotReadBack: LocalizedError, Sendable {
        public var errorDescription: String? { L("canvasJournal.rescue.notReadBack") }
    }

    /// Spara som nytt projekt: the project is made (once: `into` is the one made by an earlier try
    /// whose save failed), the nodes are saved to it, its canvas is read back, and only when every
    /// node is there does the journal go (with its base). Throws when any step did not go through;
    /// the journal stays then.
    @MainActor
    public static func saveAsNewProject(_ orphan: CanvasJournalOrphan, api: APIClient, journals: CanvasJournals,
                                        into made: Project? = nil, made madeNow: (Project) -> Void = { _ in }) async throws -> Project {
        let project: Project
        if let made {
            project = made
        } else {
            project = try await api.createProject(in: orphan.owner.workspaceId, name: newName(for: orphan))
            madeNow(project)
        }
        let nodes = nodes(of: orphan)
        try await api.saveCanvasChanges(projectId: project.id, upsert: nodes, remove: [])
        let back = try await api.canvasNodes(projectId: project.id)
        guard Set(nodes.map(\.id)).isSubset(of: Set(back.map(\.id))) else { throw NotReadBack() }
        try journals.retire(orphan.owner)
        return project
    }

    /// The file Exportera writes.
    public struct ExportFile: Codable, Sendable, Equatable {
        public var version = 1
        public var projectName: String
        public var projectId: String
        public var exportedAt: Date
        /// The canvas as this Mac has it: the base with the waiting changes (the ids as they were).
        public var nodes: [CanvasNode]
        /// The waiting changes themselves.
        public var changes: [CanvasJournalEntry]
    }

    /// What Exportera ändringarna… in an open project's close question writes: the
    /// journal's waiting changes as they are in memory (its write may have failed: that is when
    /// the question offers it), on its base, or on `canvas` (the canvas as it is now) when it has
    /// none. Without a journal, the canvas alone. Nil for a journal let go (Släng, or the changes
    /// went to a new project): the user chose that.
    @MainActor
    public static func waiting(in journal: CanvasJournal?, owner: DraftOwner, projectName: String, canvas: [CanvasNode]) -> CanvasJournalOrphan? {
        guard let journal else { return CanvasJournalOrphan(owner: owner, projectName: projectName, entries: [], base: canvas) }
        guard !journal.retired else { return nil }
        return CanvasJournalOrphan(owner: journal.owner, projectName: journal.projectName, entries: journal.pending,
                                   base: journal.base.map { Array($0.values) } ?? canvas)
    }

    /// Exportera: the canvas and the changes are written to `url` and read back. It takes nothing
    /// away: the journal and its base stay until the user chooses Släng, or until
    /// Spara som nytt projekt has gone through. Returns the file's name for the sheet's line.
    /// `beforeReadBack`: the moment between the write and the read (a test spoils the file there).
    @MainActor
    @discardableResult
    public static func export(_ orphan: CanvasJournalOrphan, to url: URL, beforeReadBack: () throws -> Void = {}) throws -> String {
        let file = ExportFile(projectName: orphan.projectName, projectId: orphan.owner.projectId, exportedAt: Date(),
                              nodes: orphan.canvas.sorted { $0.id < $1.id }, changes: orphan.entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        try data.write(to: url, options: [.atomic])
        try beforeReadBack()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(ExportFile.self, from: Data(contentsOf: url))
        guard back.nodes == file.nodes, back.changes == file.changes else { throw CocoaError(.fileWriteUnknown) }
        return url.lastPathComponent
    }

    /// "Exporterat till ”…”. Ändringarna finns kvar på den här Macen."
    public static func exported(_ fileName: String) -> String { L("canvasJournal.rescue.exported", fileName) }

    public static var title: String { L("canvasJournal.rescue.title") }
    public static func message(_ orphan: CanvasJournalOrphan) -> String {
        L("canvasJournal.rescue.message", count: orphan.entries.count, orphan.projectName)
    }
    public static var saveAsNewTitle: String { L("canvasJournal.rescue.saveAsNew") }
    public static var exportTitle: String { L("canvasJournal.rescue.export") }
    public static func banner(count: Int) -> String { L("canvasJournal.rescue.banner", count: count) }
    public static var showTitle: String { L("canvasJournal.rescue.show") }
    /// The export's file name when the project has none.
    public static var exportFallbackName: String { L("canvasJournal.rescue.unnamed") }
}
