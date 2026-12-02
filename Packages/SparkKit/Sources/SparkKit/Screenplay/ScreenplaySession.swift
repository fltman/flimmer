import Foundation
import Observation

/// Raw message channel to the screenplay bridge (WebSocket in the app, in-memory in tests).
public protocol ScreenplayTransport: AnyObject, Sendable {
    /// Incoming JSON frames. A `nil` element signals (re)connection: the server will send a
    /// fresh snapshot next and sequence numbers restart.
    var incoming: AsyncStream<Data?> { get }
    func send(_ data: Data) async
    func start() async
    func stop() async
}

/// Collaborative editing state for one screenplay.
///
/// `blocks` is what the editor shows. Local edits go through `edit(_:)`; they are diffed
/// against the last server-confirmed state and sent one batch at a time. Remote snapshots
/// are applied only when nothing local is in flight — otherwise local edits are flushed
/// first and a fresh snapshot is requested after the ack. Text that waits is never written
/// over: it is in the journal on this Mac before it is sent, and the
/// server's text meets it in a three-way merge (`ScriptJournalMerge`): sent, merged, or held
/// for the user's choice.
@MainActor
@Observable
public final class ScreenplaySession {
    public private(set) var blocks: [ScreenplayBlock] = []
    public private(set) var isConnected = false
    public private(set) var canEdit = true
    public private(set) var hasLoaded = false
    /// Increments whenever `blocks` was replaced from the server; editors reload on change.
    public private(set) var remoteRevision = 0
    /// The script's own undo history: the editor types in it (`ScreenplayTextView`), and
    /// the Edit menu acts on it while Manus is in front (`ProjectUndoScopes.screenplay`). A
    /// change from someone else empties it, so an old range is never run against a new text.
    @ObservationIgnored public let undoManager = UndoManager()

    /// A whole new text from a tool (a version restored, a branch, a scene cut out): the open
    /// editor puts it in as ONE named step of its own history ("Återställ version"), so ⌘Z gives
    /// the old text back. `id` is new for every replacement.
    public struct Replacement: Sendable, Equatable {
        public let id: UUID
        public let blocks: [ScreenplayBlock]
        public let name: String
    }
    /// The last replacement from a tool (nil: none since the script was opened).
    public private(set) var replacement: Replacement?
    public var notice: String?
    /// The others who have this script open now, with their caret or selection (as of
    /// the server's text). Empty while disconnected.
    public private(set) var collaborators: [ScreenplayCollaborator] = []

    /// What the script journal did that the Manus band says.
    public enum JournalNotice: Sendable, Equatable {
        /// Text that waited was sent ("Din text som inte hann sparas är skickad nu."), from `block`.
        case sent(block: Int)
        /// Collisions wait for the user's choice ("Din text och serverns").
        case conflict(count: Int)
        /// The server's document was replaced while text waited.
        case replaced
        /// The screenplay is gone from the server; the text stays on this Mac.
        case scriptGone
        /// A viewer now: what waits stays on this Mac.
        case readOnly
        /// A change too large for one frame: kept on this Mac, not sent.
        case tooLarge
    }
    public var journalNotice: JournalNotice?
    /// This Mac's text while it waits for the user's choice (mirrors `journal.held`).
    public private(set) var held: ScriptJournalHeld?
    /// The bridge said the screenplay is gone (`gone`, `deleted`): nothing more is sent.
    public private(set) var scriptGone = false
    /// Who deleted it (`deleted.by.name`), when the server said.
    public private(set) var deletedBy: String?

    @ObservationIgnored private let transport: ScreenplayTransport
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// Last state the server has confirmed (or will, once the in-flight batch is acked).
    @ObservationIgnored private var synced: [ScreenplayBlock] = []
    @ObservationIgnored private var seq = 0
    @ObservationIgnored private var inFlight: (seq: Int, target: [ScreenplayBlock], mark: ScriptJournal.Mark?)?
    @ObservationIgnored private var wantsSnapshot = false
    /// After `conflict`: the next snapshot is merged with what waits (never adopted over it, L4).
    @ObservationIgnored private var mergeNextSnapshot = false
    /// A snapshot said `replaced` while something was on its way: the next one is merged as replaced.
    @ObservationIgnored private var sawReplaced = false
    /// The last snapshot's `fp` (block S), and the one the next batch is conditioned on (a replay).
    @ObservationIgnored private var lastFingerprint: String?
    @ObservationIgnored private var sendIfBlocks: String?
    public var flushDelay: Duration = .milliseconds(120)
    /// Caret updates are sent at most this often (the last one always goes out).
    public var presenceInterval: Duration = .milliseconds(80)
    @ObservationIgnored private var localSelection: ScreenplayPeerSelection?
    @ObservationIgnored private var sentSelection: ScreenplayPeerSelection??
    @ObservationIgnored private var presenceTask: Task<Void, Never>?

    /// The script journal: every change is written to this Mac's disk
    /// before it is sent, and retired only when the server stored it. Nil without a signed-in user.
    @ObservationIgnored public var journal: ScriptJournal? {
        didSet { held = journal?.held }
    }
    /// How long `stop()` waits for the ack of a batch on its way (plan 7: 3 s), on `stopTimer`.
    public var stopWait: Duration = .seconds(3)
    @ObservationIgnored public var stopTimer: ScriptJournalTimer = ScriptJournalClock()
    @ObservationIgnored private var ackWaiters: [CheckedContinuation<Void, Never>] = []
    /// A frame above this is not sent (the bridge takes 4 MiB): it stays in the journal.
    public static let largestFrame = 3_500_000

    public init(transport: ScreenplayTransport, journal: ScriptJournal? = nil) {
        self.transport = transport
        self.journal = journal
        held = journal?.held
    }

    /// What the screenplay channel says about the user's access (block 403→404); the project's
    /// session reports it to `ProjectAccess`.
    @ObservationIgnored public var onAccess: (@MainActor (ProjectAccess.Signal) -> Void)?
    /// The bridge said the screenplay is gone.
    @ObservationIgnored public var onScriptGone: (@MainActor () -> Void)?
    /// The channel said the user is no longer in the project (or refused it): no edit is sent.
    public private(set) var accessEnded = false
    /// Text typed here that the server has not confirmed: in the journal when there is one
    /// (a batch on its way that got 404 counts), else in memory.
    public var hasUnsentText: Bool {
        if let journal, !journal.retired, !journal.isSettled { return true }
        return hasLoaded && (blocks != synced || inFlight != nil)
    }
    /// The text that waits ("Din text"): the held text, else the journal's, else what is here.
    public var unsentBlocks: [ScreenplayBlock] { held?.mine ?? journal?.text ?? blocks }

    public func start() async {
        guard listenTask == nil else { return }
        let stream = transport.incoming
        listenTask = Task { [weak self] in
            for await frame in stream {
                guard let self else { return }
                if let frame { self.handle(frame) } else { self.reconnected() }
            }
        }
        await transport.start()
    }

    /// Closes: what is typed is sent, a batch on its way is waited for (at most `stopWait`), the
    /// journal is written and let go (it stays on disk while text waits: the next open sends it),
    /// then the connection closes. Offline or with a batch on its way, nothing typed is lost (L3).
    public func stop() async {
        await flushNow()
        // No ack comes once the access went or the screenplay is gone: nothing to wait for.
        if inFlight != nil, !accessEnded, !scriptGone { await waitForAck() }
        await journal?.close()
        presenceTask?.cancel()
        listenTask?.cancel()
        listenTask = nil
        await transport.stop()
    }

    /// The quit's last batch (L2): sends what is typed and waits for its ack (at most `stopWait`).
    /// True when nothing is left that the server has not confirmed.
    public func sendAndWait() async -> Bool {
        await flushNow()
        if inFlight != nil { await waitForAck() }
        if let journal { await journal.writeAgain() }
        return !hasUnsentText
    }

    private func waitForAck() async {
        let timer = stopTimer, wait = stopWait
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ackWaiters.append(continuation)
            Task { @MainActor [weak self] in
                await timer.sleep(wait)
                self?.wakeAckWaiters()
            }
        }
    }

    private func wakeAckWaiters() {
        let waiters = ackWaiters
        ackWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// The life of an open script as the Manus view's `.task` runs it (in SparkKit so
    /// that a test runs the real order): start, stay until the task is
    /// cancelled (the view goes away), then `beforeStop`, then the last edits are sent and the
    /// connection closed. That last part runs in a task of its own: the view's task is cancelled
    /// by then, and a WebSocket send from a cancelled task never leaves, so the last edits typed
    /// would be lost.
    public func runUntilCancelled(beforeStop: @MainActor () -> Void = {}) async {
        await start()
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        beforeStop()
        await Task { await self.stop() }.value
    }

    // MARK: Local edits

    public func edit(_ newBlocks: [ScreenplayBlock]) {
        guard newBlocks != blocks else { return }
        blocks = newBlocks
        journal?.changed(newBlocks)
        scheduleFlush()
    }

    /// Replaces the whole script from outside the editor (restoring a version, a branch, a
    /// scene cut out) as a local change named `name`: an open editor puts the text in as one
    /// step of the script's history (`replacement`) instead of loading it outside the history,
    /// and it syncs like any local edit. Without an editor there is no step (Versions still has
    /// what was there).
    public func replaceAll(with newBlocks: [ScreenplayBlock], name: String) {
        guard newBlocks != blocks else { return }
        blocks = newBlocks
        replacement = Replacement(id: UUID(), blocks: newBlocks, name: name)
        journal?.changed(newBlocks)
        scheduleFlush()
    }

    /// The yes of a proposed new text (an import, an AI rewrite, a merge …): what is typed is
    /// sent and given `settle` to be stored, the stored text is saved as the version `label`
    /// (restorable in Versions), and only then is the text replaced, in the live document, which
    /// every open editor gets. When the version cannot be saved this throws and nothing changes.
    public func replaceAllSavingVersion(_ newBlocks: [ScreenplayBlock], api: APIClient, scriptId: String, label: String,
                                 name: String, settle: Duration = .seconds(2.5)) async throws {
        await flushNow()
        // Hocuspocus stores the live document after a short debounce; versions copy the stored text.
        try? await Task.sleep(for: settle)
        _ = try await api.saveScriptVersion(scriptId: scriptId, label: label)
        replaceAll(with: newBlocks, name: name)
        await flushNow()
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        let delay = flushDelay
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flushNow()
        }
    }

    /// Sends pending local edits now (if nothing is in flight). The journal has the text on disk
    /// before the frame leaves (`writeBeforeSend`, off the main thread).
    public func flushNow() async {
        guard inFlight == nil, isConnected, canEdit, !scriptGone, held?.reason != .replaced else { return }
        let target = blocks
        let ops = ScreenplayDiff.ops(from: synced, to: target)
        guard !ops.isEmpty else { return }
        seq += 1
        let mySeq = seq
        inFlight = (mySeq, target, nil)
        var mark: ScriptJournal.Mark?
        if let journal {
            guard let written = await journal.writeBeforeSend(target) else {
                // Let go by Släng: never sent.
                if inFlight?.seq == mySeq { inFlight = nil }
                return
            }
            mark = written
        }
        // The connection may have dropped while the disk was written: the reconnect resends.
        guard inFlight?.seq == mySeq, isConnected else { return }
        inFlight?.mark = mark
        let ifBlocks = sendIfBlocks
        sendIfBlocks = nil
        struct Frame: Encodable { let type = "ops"; let seq: Int; let ifBlocks: String?; let ops: [ScreenplayOp] }
        guard let data = try? JSONEncoder().encode(Frame(seq: mySeq, ifBlocks: ifBlocks, ops: ops)) else { inFlight = nil; return }
        guard data.count <= Self.largestFrame else {
            inFlight = nil
            journalNotice = .tooLarge
            return
        }
        await transport.send(data)
    }

    // MARK: Presence

    /// Where the local caret or selection is (`nil`: not in the text). Others see it; sent
    /// throttled, and again after a reconnect.
    public func updateSelection(_ selection: ScreenplayPeerSelection?) {
        localSelection = selection
        guard presenceTask == nil else { return }
        let interval = presenceInterval
        presenceTask = Task { [weak self] in
            await self?.sendPresence()
            try? await Task.sleep(for: interval)
            guard let self, !Task.isCancelled else { return }
            self.presenceTask = nil
            // Moved again while we waited: send the latest.
            if self.sentSelection != .some(self.localSelection) { self.updateSelection(self.localSelection) }
        }
    }

    private func sendPresence() async {
        guard isConnected else { return }
        let selection = localSelection
        guard sentSelection != .some(selection) else { return }
        sentSelection = .some(selection)
        struct Frame: Encodable {
            let type = "presence"
            let selection: ScreenplayPeerSelection?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(type, forKey: .type)
                try c.encode(selection, forKey: .selection)   // null: not in the text
            }
            enum CodingKeys: String, CodingKey { case type, selection }
        }
        if let data = try? JSONEncoder().encode(Frame(selection: selection)) { await transport.send(data) }
    }

    // MARK: Incoming

    private struct Incoming: Decodable {
        struct By: Decodable { let name: String? }
        let type: String
        let blocks: [ScreenplayBlock]?
        let ack: Int?
        let seq: Int?
        let role: String?
        let error: String?
        let users: [ScreenplayCollaborator]?
        let stored: Bool?
        let fp: String?
        let replaced: String?
        let by: By?
    }

    func handle(_ data: Data) {
        handleFrame(data)
        wakeReplayWaiters()
    }

    private func handleFrame(_ data: Data) {
        guard let msg = try? JSONDecoder().decode(Incoming.self, from: data) else { return }
        switch msg.type {
        case "snapshot":
            guard let incoming = msg.blocks else { return }
            if let role = msg.role { canEdit = role != "viewer" }
            lastFingerprint = msg.fp
            let replaced = msg.replaced != nil || sawReplaced
            let wasConnected = isConnected
            isConnected = true
            // A new connection knows nothing of our caret yet.
            if !wasConnected, localSelection != nil {
                sentSelection = nil
                Task { await sendPresence() }
            }
            if let base = pendingRebaseBase {
                // First snapshot after a reconnect: merged with what waits, never adopted over it (L5).
                pendingRebaseBase = nil
                sawReplaced = false
                merge(base: base, mine: blocks, theirs: incoming, replaced: replaced)
                return
            }
            if !hasLoaded, let journal, !journal.retired, !journal.isSettled {
                // The journal has text that a closed window or a crash left: merged with the server's.
                sawReplaced = false
                merge(base: journal.base, mine: journal.text, theirs: incoming, replaced: replaced)
                return
            }
            if mergeNextSnapshot {
                // After `conflict`: what waits is merged with the server's text (L4).
                mergeNextSnapshot = false
                wantsSnapshot = false
                sawReplaced = false
                merge(base: synced, mine: blocks, theirs: incoming, replaced: replaced)
                return
            }
            let quiet = inFlight == nil && blocks == synced
            if !hasLoaded || quiet {
                wantsSnapshot = false
                sawReplaced = false
                adopt(incoming)
            } else if msg.replaced != nil || sawReplaced {
                // The whole document was replaced while text waits: nothing is merged into it.
                if inFlight == nil {
                    sawReplaced = false
                    merge(base: synced, mine: blocks, theirs: incoming, replaced: true)
                } else {
                    sawReplaced = true
                    wantsSnapshot = true
                }
            } else {
                // Local edits pending: send them first, then ask for a fresh snapshot.
                wantsSnapshot = true
                Task { await flushNow() }
            }
        case "ack":
            guard let s = msg.seq, let flight = inFlight, flight.seq == s else { return }
            synced = flight.target
            inFlight = nil
            // Retired only on a confirmed store. `stored: false` keeps it (the next stored batch
            // covers it). No `stored` at all is a server without block S (its snapshots have no
            // `fp`), whose ack came also when its store failed or the screenplay was deleted: the
            // text stays in the journal until the next open's check (`keepUntilChecked`).
            switch msg.stored {
            case true?: journal?.confirmed(flight.target, mark: flight.mark)
            case false?: break
            case nil: journal?.acknowledgedWithoutStored()
            }
            wakeAckWaiters()
            if wantsSnapshot, blocks == synced || sawReplaced {
                wantsSnapshot = false
                Task { await requestSnapshot() }
            } else if blocks != synced {
                Task { await flushNow() }
            }
        case "presence":
            collaborators = msg.users ?? []
        case "conflict":
            // The batch was not applied; the snapshot that follows is merged with what waits.
            inFlight = nil
            mergeNextSnapshot = true
            wakeAckWaiters()
        case "gone", "deleted":
            // The screenplay was deleted (block S): nothing more is sent; what waits stays on
            // this Mac, held for the sheet "Manuset finns inte längre på servern".
            scriptGone = true
            canEdit = false
            isConnected = false
            deletedBy = msg.by?.name.flatMap { $0.isEmpty ? nil : $0 }
            if hasUnsentText {
                let held = ScriptJournalHeld(reason: .scriptGone, mine: unsentBlocks, theirs: synced)
                journal?.hold(held)
                self.held = held
            }
            journalNotice = .scriptGone
            wakeAckWaiters()
            onScriptGone?()
        case "removed", "trashed", "refused":
            // Taken out of the project, the project in the trash, or the connection refused
            // (block 403→404): nothing more is sent, and what was not sent stays in the journal
            // (`hasUnsentText`) for the notice to count and Exportera manuset… to write.
            canEdit = false
            isConnected = false
            accessEnded = true
            wakeAckWaiters()
            onAccess?(msg.type == "removed" ? .removedFrame : msg.type == "trashed" ? .trashed(byName: "") : .handshakeRefused)
        default:
            break
        }
    }

    /// The four places where the server's text meets text that waits (plan 6.1): a journal at
    /// the first snapshot, the reconnect, the snapshot after `conflict`, a replaced document.
    /// `mine` is never dropped: it is sent, merged, or held for the user's choice.
    private func merge(base: [ScreenplayBlock], mine: [ScreenplayBlock], theirs: [ScreenplayBlock], replaced: Bool) {
        hasLoaded = true
        synced = theirs
        guard canEdit else {
            // A viewer now (plan 5.6): the server's text is shown, what waits stays on this Mac.
            show(theirs)
            if mine != theirs { journalNotice = .readOnly }
            return
        }
        switch ScriptJournalMerge.merge(base: base, mine: mine, theirs: theirs, replaced: replaced) {
        case .same:
            show(theirs)
            journal?.takeTheirs(base: theirs, mine: theirs)
        case .fastForward(let text), .merged(let text):
            replaySent = ScreenplayDiff.ops(from: theirs, to: text).count
            show(text)
            journal?.takeTheirs(base: theirs, mine: text)
            sendIfBlocks = lastFingerprint
            if let first = ScreenplayDiff.ops(from: theirs, to: text).first { journalNotice = .sent(block: Self.blockIndex(first)) }
            Task { await flushNow() }
        case .conflict(let text, let conflicts):
            let held = ScriptJournalHeld(reason: .conflict, mine: mine, theirs: theirs, conflicts: conflicts)
            journal?.hold(held)
            self.held = held
            show(text)
            journal?.takeTheirs(base: theirs, mine: text)
            sendIfBlocks = lastFingerprint
            journalNotice = .conflict(count: conflicts.count)
            Task { await flushNow() }
        case .replaced:
            let held = ScriptJournalHeld(reason: .replaced, mine: mine, theirs: theirs)
            journal?.hold(held)
            self.held = held
            show(theirs)
            journal?.takeTheirs(base: theirs, mine: theirs)
            journalNotice = .replaced
        }
    }

    private static func blockIndex(_ op: ScreenplayOp) -> Int {
        switch op {
        case .set(let i, _, _), .insert(let i, _), .delete(let i, _): i
        }
    }

    /// Shows `text` (the server's or a merge): an editor reloads; the old steps no longer fit.
    private func show(_ text: [ScreenplayBlock]) {
        hasLoaded = true
        if blocks != text {
            blocks = text
            remoteRevision += 1
            undoManager.removeAllActions()
        }
    }

    private func adopt(_ incoming: [ScreenplayBlock]) {
        synced = incoming
        hasLoaded = true
        journal?.serverState(incoming)
        if blocks != incoming {
            blocks = incoming
            remoteRevision += 1
            // Someone else's text: the old steps' ranges no longer fit it (the own echo, equal
            // to what is here, changes nothing and empties nothing).
            undoManager.removeAllActions()
        }
    }

    private func requestSnapshot() async {
        await transport.send(Data(#"{"type":"get"}"#.utf8))
    }

    func reconnected() {
        // Sequence numbers restart per connection. If local edits were unsent or unacked, the
        // next snapshot is merged with them (never adopted over them, L5); a batch that did land
        // before the drop merges to nothing.
        seq = 0
        let unsent = blocks != synced || inFlight != nil
        inFlight = nil
        wantsSnapshot = false
        mergeNextSnapshot = false
        pendingRebaseBase = (unsent && hasLoaded) ? synced : nil
        isConnected = false
        collaborators = []
        sentSelection = nil
        wakeAckWaiters()
    }

    @ObservationIgnored private var pendingRebaseBase: [ScreenplayBlock]?

    // MARK: A replay without an editor (plan 5.1)

    /// How a replay without an editor ended.
    public enum ReplayOutcome: Sendable, Equatable {
        /// What waited was sent and stored (`blocks` blocks changed).
        case sent(blocks: Int)
        /// The server had it already: nothing was sent.
        case nothing
        /// Collisions or a replaced document: the text waits for the user's choice.
        case waitingForChoice
        /// The screenplay is gone from the server.
        case scriptGone
        /// A viewer now, the access went, a frame too large, or no answer in time: it stays.
        case kept
    }

    @ObservationIgnored private var replayWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var replaySent = 0

    private var replayDone: Bool {
        if scriptGone || accessEnded || held != nil { return true }
        if journalNotice == .readOnly || journalNotice == .tooLarge { return true }
        guard hasLoaded, inFlight == nil, blocks == synced else { return false }
        // A server without S acked it: as far as this replay can know (kept for the next open's check).
        return journal.map { $0.isSettled || $0.keepUntilChecked } ?? true
    }

    private func wakeReplayWaiters() {
        guard replayDone || replayTimedOut else { return }
        let waiters = replayWaiters
        replayWaiters = []
        waiters.forEach { $0.resume() }
    }
    @ObservationIgnored private var replayTimedOut = false

    /// Sends what the journal has (a crash, a closed window) without an editor: connects, merges
    /// with the server's snapshot, sends with `ifBlocks`, waits for the ack (at most `within`, on
    /// `stopTimer`), and closes. The journal stays wherever the text was not stored.
    public func replay(within: Duration) async -> ReplayOutcome {
        flushDelay = .zero
        await start()
        if !replayDone {
            let timer = stopTimer
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                replayWaiters.append(continuation)
                Task { @MainActor [weak self] in
                    await timer.sleep(within)
                    self?.replayTimedOut = true
                    self?.wakeReplayWaiters()
                }
            }
        }
        let outcome: ReplayOutcome
        if scriptGone { outcome = .scriptGone }
        else if held != nil { outcome = .waitingForChoice }
        else if replayDone, !accessEnded, journalNotice != .readOnly, journalNotice != .tooLarge,
                journal.map({ $0.isSettled || $0.keepUntilChecked }) ?? true {
            outcome = replaySent > 0 ? .sent(blocks: replaySent) : .nothing
        } else { outcome = .kept }
        await stop()
        return outcome
    }

    // MARK: The user's choice (plan 6.4)

    /// Behåll min, for one collision: this Mac's side goes into the text (and is sent).
    public func keepMine(_ conflict: ScriptJournalConflict) {
        guard let held, held.reason == .conflict else { return }
        edit(ScriptJournalMerge.keepMine(conflict, in: blocks))
        resolve(conflict, in: held)
    }

    /// Behåll serverns, for one collision: this Mac's side of it is let go (the user's choice).
    public func keepTheirs(_ conflict: ScriptJournalConflict) {
        guard let held, held.reason == .conflict else { return }
        resolve(conflict, in: held)
    }

    private func resolve(_ conflict: ScriptJournalConflict, in held: ScriptJournalHeld) {
        var next = held
        next.conflicts.removeAll { $0 == conflict }
        if next.conflicts.isEmpty { release() } else { journal?.hold(next); self.held = next }
    }

    /// Lägg in min text igen: the whole of this Mac's text as one ⌘Z step ("Återställ osparad
    /// text"); the server's text is one ⌘Z away and in Versioner.
    public func putMineBack(name: String) {
        guard let held else { return }
        replaceAll(with: held.mine, name: name)
        release()
    }

    /// Spara min text som gren…: a branch with this Mac's text, read back before the text is let go.
    @discardableResult
    public func saveMineAsBranch(api: APIClient, scriptId: String, name: String) async throws -> ScriptBranchDetail {
        guard let held else { throw APIError.server(status: 409, message: L("screenplay.journal.nothingHeld")) }
        let branch = try await api.createScriptBranch(scriptId: scriptId, name: name)
        _ = try await api.updateScriptBranch(scriptId: scriptId, branchId: branch.id, blocks: held.mine)
        let back = try await api.scriptBranch(scriptId: scriptId, branchId: branch.id)
        guard ScriptJournalReadBack.same(back.blocks, held.mine) else { throw ScriptJournalReadBack.Mismatch() }
        if self.held == held { release() }
        return back
    }

    /// Spara som nytt manus…: a new script in `projectId` with this Mac's text, read back before
    /// the text is let go. A screenplay that is gone retires its journal whole
    /// (nothing more can be sent to it); otherwise only the hold goes, and the journal keeps
    /// what this session still sends.
    @discardableResult
    public func saveMineAsNewScript(api: APIClient, projectId: String, name: String) async throws -> ScriptDocument {
        guard let held else { throw APIError.server(status: 409, message: L("screenplay.journal.nothingHeld")) }
        let made = try await ScriptJournalRescue.saveAsNewScript(held.mine, name: name, projectId: projectId, api: api)
        guard self.held == held else { return made }
        if held.reason == .scriptGone {
            journal?.retire()
            // Nothing more goes to a screenplay that is gone: what is here is in the new script.
            synced = blocks
        }
        release()
        return made
    }

    /// Släng min text (after its confirmation) and the other choices that let it go.
    public func discardHeld() { release() }

    private func release() {
        held = nil
        journal?.releaseHold()
        if journalNotice == .replaced || journalNotice == .scriptGone { journalNotice = nil }
        if case .conflict = journalNotice { journalNotice = nil }
        // What was typed while the choice waited goes now.
        Task { await flushNow() }
    }
}

public extension ScreenplaySession.JournalNotice {
    /// The Manus band's line. `deletedBy`: who deleted the screenplay, when the server said.
    func text(deletedBy: String? = nil) -> String {
        switch self {
        case .sent: L("screenplay.journal.sent")
        case .conflict(let count): L("screenplay.journal.conflict", count: count)
        case .replaced: L("screenplay.journal.replaced")
        case .scriptGone: deletedBy.map { L("screenplay.journal.gone.by", $0) } ?? L("screenplay.journal.gone")
        case .readOnly: L("screenplay.journal.readOnly")
        case .tooLarge: L("screenplay.journal.tooLarge")
        }
    }

    /// Information (the text was sent), or a warning (it waits on this Mac).
    var isInformation: Bool { if case .sent = self { true } else { false } }
}

/// Text written somewhere (a branch, a new script, a new project) and read back is the same as
/// what waited: the text and the element of every block (the server's attributes and marks may
/// be normalized on the way).
public enum ScriptJournalReadBack {
    public struct Mismatch: Error, LocalizedError {
        public init() {}
        public var errorDescription: String? { L("screenplay.journal.readBackFailed") }
    }
    public static func same(_ a: [ScreenplayBlock], _ b: [ScreenplayBlock]) -> Bool {
        let strip: ([ScreenplayBlock]) -> [[String]] = { $0.map { [$0.element.rawValue, $0.text] } }
        return strip(a) == strip(b)
    }
}


// MARK: - Collaborators

/// A caret (`anchor == head`) or selection in block terms, as the bridge exchanges it.
public struct ScreenplayPeerSelection: Codable, Sendable, Hashable {
    public var anchor: ScreenplayTextPosition
    public var head: ScreenplayTextPosition

    public init(anchor: ScreenplayTextPosition, head: ScreenplayTextPosition) {
        self.anchor = anchor
        self.head = head
    }

    public init(_ selection: ScreenplaySelection) {
        self.init(anchor: selection.start, head: selection.end)
    }

    public var isCaret: Bool { anchor == head }
    public var start: ScreenplayTextPosition { min(anchor, head) }
    public var end: ScreenplayTextPosition { max(anchor, head) }
}

/// Someone else in the script (one entry per open connection).
public struct ScreenplayCollaborator: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var userId: String
    public var name: String
    public var avatarUrl: String?
    public var role: String?
    public var selection: ScreenplayPeerSelection?

    public init(id: String, userId: String, name: String, avatarUrl: String? = nil, role: String? = nil,
                selection: ScreenplayPeerSelection? = nil) {
        self.id = id; self.userId = userId; self.name = name; self.avatarUrl = avatarUrl; self.role = role
        self.selection = selection
    }

    /// One or two letters for the avatar ("Anna Berg" → "AB").
    public var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "@" || $0 == "." }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    /// Index into a colour palette of `count` colours: the same person gets the same colour on
    /// every machine (a stable hash of the user id, not Swift's per-launch `hashValue`).
    public func colorIndex(count: Int) -> Int {
        guard count > 0 else { return 0 }
        var h: UInt32 = 2166136261
        for byte in userId.utf8 { h = (h ^ UInt32(byte)) &* 16777619 }
        return Int(h % UInt32(count))
    }

    /// The people in the list once each (several windows of one person count once), in order.
    public static func people(_ list: [ScreenplayCollaborator]) -> [ScreenplayCollaborator] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.userId).inserted }
    }
}
