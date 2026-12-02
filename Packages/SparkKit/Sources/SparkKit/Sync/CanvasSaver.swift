import Foundation

/// One canvas's saves to the server, one at a time: the window's loop every two seconds, the
/// last save when the window closes, and the save at quit (`OpenProjectSessions`, the quit's
/// step `saveCanvases`) all go through here.
///
/// Why one at a time: a save takes the pending changes out of the canvas (`takePendingChanges`)
/// before it sends them. A second save asked for while the first is on its way found nothing
/// pending and returned at once, so the quit would have gone on to stop the local helper (or
/// end the process) with the first one's changes still in flight. Now a save waits for the one
/// on its way and then sends what is still pending, the first one's changes included if they
/// failed and were put back (`requeue`).
///
/// The request goes in a task of its own, never in the caller's: cancelling the caller (the
/// window that closes, its loop's task) never stops a save that has started (the Stop rule: an
/// URLSession call in a cancelled task throws at once and never reaches the server).
///
/// Every save is on its way in the project's journal until it comes back
/// (`CanvasJournal.saveSetsOff`, `saveLanded`): the journal is one per project in this process
/// (`CanvasJournals.shared`), the saver one per window, so a window that opens the project again
/// sees the save a closed window still has on its way, and waits for it.
///
/// After Släng (the journal `discarded`, block discard) nothing more is sent: a save that waited
/// for the one on its way, the replay's, the window's loop and its teardown all return without a
/// request, and what the canvas still had pending goes with the journal. The save already on its
/// way cannot be called back; `CanvasJournals.discardWait` follows it.
@MainActor
public final class CanvasSaver {
    /// The incremental save (`APIClient.saveCanvasChanges`, a PATCH of the canvas).
    public typealias Send = @MainActor (_ upserts: [CanvasNode], _ removals: [String]) async throws -> Void

    public enum Outcome: Sendable {
        /// Nothing was pending (or the save this one waited for took it all).
        case nothingToSave
        /// The server took the changes.
        case saved
        /// The server did not take them: they are pending again in the canvas.
        case failed(any Error)
        /// The server refused the save because nodes name a file the user cannot reach (404
        /// `what: "media"`, `CanvasMediaRefusal`). Those nodes' changes stay in the
        /// journal and are not pending again (the same save would be refused again); the rest of
        /// the save is pending again and goes with the next one.
        case refused(CanvasMediaRefusal)

        public var isFailure: Bool {
            switch self {
            case .failed, .refused: true
            case .nothingToSave, .saved: false
            }
        }
    }

    private let canvas: CanvasModel
    private let send: Send
    /// The canvas's journal on this Mac: written BEFORE a save is sent, and its
    /// entries go only when the server has confirmed the save that carried them.
    public let journal: CanvasJournal?
    private var running: Task<Outcome, Never>?

    public init(canvas: CanvasModel, journal: CanvasJournal? = nil, send: @escaping Send) {
        self.canvas = canvas
        self.journal = journal
        self.send = send
    }

    /// True while a save is on its way.
    public var isSaving: Bool { running != nil }

    /// Sends what is pending now. A save on its way is waited for first.
    public func save() async -> Outcome {
        // Every task that ends sets `running` back to nil itself (below), so this loop always ends.
        while let running { _ = await running.value }
        // Släng: not sent, now or later.
        if journal?.discarded == true { _ = canvas.takePendingChanges(); return .nothingToSave }
        guard canvas.isDirty else { return .nothingToSave }
        let changes = canvas.takePendingChanges()
        // On disk before it is sent: a quit, a crash or a refusal from here on loses nothing. The
        // write begins now, off the main actor, and the send waits for it.
        let written = journal?.startFlushOffMain()
        // On its way, for the project opened again in another window to wait for.
        let number = journal?.saveSetsOff()
        let task = Task { @MainActor [weak self, canvas, send, journal] () -> Outcome in
            var taken: CanvasSaveLanding.Taken?
            defer {
                self?.running = nil
                if let number { journal?.saveLanded(number, taken: taken) }
            }
            // The write begun above is on disk (or failed, as `flush` says it) before the send.
            await journal?.finish(written)
            do {
                try await send(changes.upserts, changes.removals)
                journal?.confirmed(upserts: changes.upserts, removals: changes.removals)
                taken = .init(upserts: changes.upserts, removals: changes.removals)
                return .saved
            } catch {
                if let refusal = CanvasMediaRefusal(error) {
                    // Kept in the journal (written above; its entries stay), not pending again: the
                    // loop does not send the same refused save every two seconds. The rest goes next.
                    let held = Set(refusal.nodeIds)
                    canvas.requeue(upserts: changes.upserts.filter { !held.contains($0.id) }, removals: changes.removals)
                    return .refused(refusal)
                }
                canvas.requeue(upserts: changes.upserts, removals: changes.removals)
                return .failed(error)
            }
        }
        // Set before the task can run: it is on the main actor too, and nothing here suspends.
        running = task
        return await task.value
    }

    /// The journal's replay (`CanvasJournalReplay`): `changes` is read when it is this save's turn
    /// (after the one on its way), so it sends the entries as they are then, in one PATCH, in a
    /// task of its own (the Stop rule). Nothing is put back in the canvas when it fails: the
    /// journal keeps them. Confirmed, they go from the journal.
    public func sendJournal(_ changes: @escaping @MainActor () -> (upserts: [CanvasNode], removals: [String])) async -> Outcome {
        while let running { _ = await running.value }
        // Släng: not sent.
        guard journal?.discarded != true else { return .nothingToSave }
        let (upserts, removals) = changes()
        guard !upserts.isEmpty || !removals.isEmpty else { return .nothingToSave }
        let written = journal?.startFlushOffMain()
        let number = journal?.saveSetsOff()
        let task = Task { @MainActor [weak self, send, journal] () -> Outcome in
            var taken: CanvasSaveLanding.Taken?
            defer {
                self?.running = nil
                if let number { journal?.saveLanded(number, taken: taken) }
            }
            // On disk before it is sent, off the main actor; the send waits for it.
            await journal?.finish(written)
            do {
                try await send(upserts, removals)
                journal?.confirmed(upserts: upserts, removals: removals)
                taken = .init(upserts: upserts, removals: removals)
                return .saved
            } catch {
                // The journal keeps them either way; a refusal says which nodes (the replay sends the rest).
                if let refusal = CanvasMediaRefusal(error) { return .refused(refusal) }
                return .failed(error)
            }
        }
        running = task
        return await task.value
    }
}
