import Foundation
import Testing
@testable import SparkKit

/// A timer whose sleeps end when the test says so: the 250 ms cap and the 60 s of local mode
/// without a clock. Every sleep is recorded with its length.
final class GateTimer: ScriptJournalTimer, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var asked: [Duration] = []
    private var arrivals: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    var requested: [Duration] { lock.withLock { asked } }
    func sleep(_ duration: Duration) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                    asked.append(duration)
                    waiting[id] = continuation
                    let ready = arrivals.filter { $0.count <= asked.count }.map(\.continuation)
                    arrivals.removeAll { $0.count <= asked.count }
                    return ready
                }
                ready.forEach { $0.resume() }
                // Cancelled before it began: it ends at once too.
                if Task.isCancelled { lock.withLock { waiting.removeValue(forKey: id) }?.resume() }
            }
        } onCancel: {
            // A cancelled sleep ends at once (the journal cancels a write it no longer needs).
            lock.withLock { waiting.removeValue(forKey: id) }?.resume()
        }
    }
    /// Ends every sleep that has begun.
    func open() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in defer { waiting = [:] }; return Array(waiting.values) }
        all.forEach { $0.resume() }
    }
    /// Returns once `count` sleeps have been asked for (a gate, not a clock).
    func untilAsked(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now = lock.withLock { () -> Bool in
                if asked.count >= count { return true }
                arrivals.append((count, continuation))
                return false
            }
            if now { continuation.resume() }
        }
    }
}

/// One folder per test under the run's test root (`TestTemp`), removed at the end (only this
/// folder: never the real Application Support).
struct JournalFolder {
    let url: URL
    init() throws {
        url = TestTemp.folder("ScriptJournalTests")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    var store: ScriptJournalStore { ScriptJournalStore(root: url.appendingPathComponent("ScriptJournal", isDirectory: true)) }
    func remove() { try? FileManager.default.removeItem(at: url) }
}

func sb(_ type: ScreenplayElement, _ text: String) -> ScreenplayBlock { ScreenplayBlock(type: type, text: text) }

@MainActor
@Suite struct ScriptJournalTests {
    let key = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p1", scriptId: "s1")
    let start = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Anna väntar.")]

    func registry(_ folder: JournalFolder, timer: GateTimer = GateTimer(), linger: Duration? = nil) -> ScriptJournals {
        ScriptJournals(store: folder.store, timer: timer, linger: linger)
    }

    func journal(_ journals: ScriptJournals) -> ScriptJournal {
        let j = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        j.serverState(start)
        return j
    }

    /// The bytes of the user's text, for byte-for-byte checks.
    func bytes(_ blocks: [ScreenplayBlock]) -> Data { Data(blocks.map(\.text).joined(separator: "\n").utf8) }

    @Test func writeBeforeSendHasTheTextOnDiskWhenItReturns() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = registry(folder)
        let j = journal(journals)
        let typed = start + [sb(.action, "Hon öppnar dörren – ”nu”.")]
        j.changed(typed)
        let mark = try #require(await j.writeBeforeSend(typed))
        #expect(mark.line == 1)
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(bytes(back.wanted) == bytes(typed))
        #expect(back.base == start)
        // Files are the user's own.
        let attrs = try FileManager.default.attributesOfItem(atPath: j.logURL.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func fortyKeystrokesWithinTheCapAreOneWriteWithTheLastText() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let gate = GateTimer()
        let j = journal(registry(folder, timer: gate))
        var text = start
        for i in 1...40 {
            text[1].text = "Anna väntar." + String(repeating: "x", count: i)
            j.changed(text)
        }
        await gate.untilAsked(1)
        #expect(gate.requested == [.milliseconds(250)], "one wait for all 40: a cap, not a delay that starts again")
        #expect(j.writes == 0)
        let task = j.scheduledTask
        gate.open()
        await task?.value
        await j.waitForDisk()
        #expect(j.writes == 1)
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(bytes(back.wanted) == bytes(text))
        // The next change starts the next wait.
        text[1].text += "y"
        j.changed(text)
        await gate.untilAsked(2)
        #expect(gate.requested.count == 2)
        // Its write ends before the folder is removed (nothing is left in the test root).
        let second = j.scheduledTask
        gate.open()
        await second?.value
        await j.waitForDisk()
    }

    @Test func aCrashLeavesTheTextForTheNextOpen() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let typed = start + [sb(.dialogue, "Jag kommer aldrig tillbaka.")]
        j.changed(typed)
        _ = await j.writeBeforeSend(typed)
        await j.simulateCrash()
        // A new process: a new registry over the same folder.
        let next = registry(folder)
        let found = next.recoverable(in: key.project)
        #expect(found.count == 1)
        let recovered = try #require(found.first)
        #expect(bytes(recovered.contents.wanted) == bytes(typed))
        #expect(recovered.contents.base == start)
        let adopted = try #require(await next.adopt(recovered))
        #expect(adopted.text == typed)
        #expect(!adopted.isSettled)
        #expect(next.recoverable(in: key.project).isEmpty, "a live journal is never replayed by anyone else")
    }

    @Test func aTornWriteAtEveryPointReadsBackAValidTextWithEverythingSent() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let one = start + [sb(.action, "Första.")]
        j.changed(one)
        _ = await j.writeBeforeSend(one)
        // A half line at the end (the Mac stopped in the middle of a write): skipped.
        let handle = try FileHandle(forWritingTo: j.logURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("deadbeef {\"n\":2,\"ops\":[{\"op\":\"ins".utf8))
        try handle.close()
        var back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(back.wanted == one, "what was sent is there; the torn line was never sent")
        await j.simulateCrash()

        // A line written but not synced, then the crash: the line is whole in the file and read.
        let folder2 = try JournalFolder(); defer { folder2.remove() }
        let r2 = registry(folder2)
        r2.hooks.betweenWriteAndSync = { throw ScriptJournalCrash() }
        let j2 = journal(r2)
        j2.changed(one)
        _ = await j2.writeBeforeSend(one)
        #expect(j2.lastWriteFailed)
        back = try #require(folder2.store.read(key, session: j2.sessionId))
        #expect(back.wanted == one || back.wanted == start, "the old text or the new, never half")

        // A crash between the compaction's checkpoint and the log's truncation: no line twice.
        let folder3 = try JournalFolder(); defer { folder3.remove() }
        let r3 = registry(folder3)
        let j3 = journal(r3)
        let two = one + [sb(.action, "Andra.")]
        j3.changed(one); _ = await j3.writeBeforeSend(one)
        j3.changed(two); _ = await j3.writeBeforeSend(two)
        let crashing = ScriptJournalWriter(store: folder3.store, key: key, session: j3.sessionId, hooks: {
            var h = ScriptJournalHooks(); h.betweenCheckpointAndTruncate = { throw ScriptJournalCrash() }; return h
        }())
        await j3.simulateCrash()
        let checkpoint = ScriptJournalCheckpoint(scriptId: "s1", scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid",
                                                 base: start, wanted: two, upTo: 2, held: nil, writtenAt: Date())
        let ok = await crashing.run { $0.writeCheckpoint(checkpoint, truncate: true) }
        #expect(!ok)
        back = try #require(folder3.store.read(key, session: j3.sessionId))
        #expect(back.wanted == two, "the lines the checkpoint covers are not applied again")

        // A crash before the checkpoint's rename: the old checkpoint and the old log.
        await crashing.run { $0.die() }
        let crashingEarly = ScriptJournalWriter(store: folder3.store, key: key, session: j3.sessionId, hooks: {
            var h = ScriptJournalHooks(); h.beforeCheckpointRename = { throw ScriptJournalCrash() }; return h
        }())
        let three: ScriptJournalCheckpoint = { var t = checkpoint; t.wanted = two + [sb(.action, "Tredje.")]; t.upTo = 3; return t }()
        let early = await crashingEarly.run { $0.writeCheckpoint(three, truncate: true) }
        #expect(!early)
        back = try #require(folder3.store.read(key, session: j3.sessionId))
        #expect(back.wanted == two)
        await crashingEarly.run { $0.die() }
    }

    @Test func aBadLineInTheMiddleKeepsWhatReadsBeforeItAndCopiesTheFileAside() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let one = start + [sb(.action, "Ett.")]
        let two = one + [sb(.action, "Två.")]
        j.changed(one); _ = await j.writeBeforeSend(one)
        j.changed(two); _ = await j.writeBeforeSend(two)
        await j.simulateCrash()
        var data = try Data(contentsOf: j.logURL)
        // Damage the first line's CRC (the second line is good).
        data[data.startIndex] = data[data.startIndex] == UInt8(ascii: "0") ? UInt8(ascii: "1") : UInt8(ascii: "0")
        try data.write(to: j.logURL)
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(back.wanted == start, "nothing after the damage is guessed")
        let aside = try #require(back.movedAside)
        #expect(FileManager.default.fileExists(atPath: aside.path), "the damaged file is kept, never deleted")
    }

    @Test func confirmedRetiresAndAStoredFalseNeverDoes() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let typed = start + [sb(.action, "Sparas.")]
        j.changed(typed)
        let mark = await j.writeBeforeSend(typed)
        // stored:false: the session does not call confirmed, so the file stays.
        #expect(FileManager.default.fileExists(atPath: j.logURL.path))
        j.confirmed(typed, mark: mark)
        await j.waitForDisk()
        #expect(j.isSettled)
        #expect(!FileManager.default.fileExists(atPath: j.logURL.path), "nothing waits: the files go")
        #expect(!FileManager.default.fileExists(atPath: folder.store.folder(key).path), "and the empty folders")
    }

    @Test func aConfirmationLineMovesTheBaseOnDisk() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let one = start + [sb(.action, "Ett.")]
        let two = one + [sb(.action, "Två.")]
        j.changed(one); let m1 = await j.writeBeforeSend(one)
        j.changed(two); _ = await j.writeBeforeSend(two)
        j.confirmed(one, mark: m1)
        await j.waitForDisk()
        await j.simulateCrash()
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(back.base == one)
        #expect(back.wanted == two)
    }

    @Test func localModeKeepsTheConfirmedJournal60sThenItGoes() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let gate = GateTimer()
        let j = journal(registry(folder, timer: gate, linger: ScriptJournals.localLinger))
        let typed = start + [sb(.action, "Lokalt.")]
        j.changed(typed)
        let mark = await j.writeBeforeSend(typed)
        j.confirmed(typed, mark: mark)
        await j.waitForDisk()
        // A gate never opened would wait for ever: the rest needs the file kept.
        guard FileManager.default.fileExists(atPath: j.logURL.path) else {
            Issue.record("PGlite never fsyncs: the confirmed journal must be kept after the ack")
            return
        }
        await gate.untilAsked(2)   // the cap's (cancelled) and local mode's
        #expect(gate.requested.contains(.seconds(60)))
        let linger = j.lingerTask
        gate.open()
        await linger?.value
        await j.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: j.logURL.path), "then it goes")
    }

    @Test func twoWindowsWriteTwoFilesAndACrashReplaysBothOldestFirst() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = registry(folder)
        let a = journal(journals), b = journal(journals)
        #expect(a.logURL != b.logURL, "a file per session, never per script")
        let ta = start + [sb(.action, "Fönster A.")]
        let tb = start + [sb(.action, "Fönster B.")]
        a.changed(ta); _ = await a.writeBeforeSend(ta)
        b.changed(tb); _ = await b.writeBeforeSend(tb)
        #expect(journals.recoverable(in: key.project).isEmpty, "both are live")
        await a.simulateCrash(); await b.simulateCrash()
        let found = registry(folder).recoverable(in: key.project)
        #expect(found.count == 2)
        #expect(Set(found.map { bytes($0.contents.wanted) }) == [bytes(ta), bytes(tb)])
        #expect(found[0].contents.checkpoint.writtenAt <= found[1].contents.checkpoint.writtenAt)
    }

    @Test func aFileLockedByAnotherProcessIsNeverReplayed() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let typed = start + [sb(.action, "Annan process.")]
        j.changed(typed); _ = await j.writeBeforeSend(typed)
        await j.simulateCrash()
        // Another Flimmer process holds the lock (its own descriptor).
        let fd = open(j.logURL.path, O_RDONLY)
        #expect(fd >= 0)
        #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(registry(folder).recoverable(in: key.project).isEmpty)
        flock(fd, LOCK_UN); close(fd)
        #expect(registry(folder).recoverable(in: key.project).count == 1)
    }

    @Test func slängSetsDiscardedAndNothingIsSentAfterIt() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = registry(folder)
        let j = journal(journals)
        let typed = start + [sb(.action, "Slängs.")]
        j.changed(typed); _ = await j.writeBeforeSend(typed)
        journals.discardAll(userId: "anna")
        #expect(j.discarded)
        #expect(await j.writeBeforeSend(typed + [sb(.action, "Mer.")]) == nil, "nothing may be sent")
        #expect(!FileManager.default.fileExists(atPath: folder.store.userFolder("anna").path))
    }

    @Test func compactionKeepsTheLogSmallAndTheTextWhole() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        var text = start
        let paragraph = String(repeating: "Ord för ord, rad för rad. ", count: 12)
        for i in 0..<900 {
            text[1].text = paragraph + "\(i)"
            j.changed(text)
            _ = await j.writeBeforeSend(text)
        }
        await j.waitForDisk()
        let size = (try FileManager.default.attributesOfItem(atPath: j.logURL.path)[.size] as? NSNumber)?.intValue ?? -1
        #expect(size >= 0 && size <= 256 * 1024 + 4096, "compacted: \(size) bytes")
        await j.simulateCrash()
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(bytes(back.wanted) == bytes(text))
    }

    @Test func heldTextIsInTheCheckpointUntilReleased() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let mine = start + [sb(.action, "Min text.")]
        j.changed(mine); _ = await j.writeBeforeSend(mine)
        j.hold(ScriptJournalHeld(reason: .replaced, mine: mine, theirs: [sb(.action, "Serverns.")]))
        j.takeTheirs(base: [sb(.action, "Serverns.")], mine: [sb(.action, "Serverns.")])
        await j.waitForDisk()
        #expect(!j.isSettled)
        let back = try #require(folder.store.read(key, session: j.sessionId))
        #expect(back.checkpoint.held.map { bytes($0.mine) } == bytes(mine), "Din text is kept whole")
        j.releaseHold()
        await j.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: j.logURL.path))
    }

    @Test @concurrent nonisolated func theScriptJournalIsNeverUnderTheCanvasJournal() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let data = folder.url.appendingPathComponent("Flimmer", isDirectory: true)
        let script = data.appendingPathComponent("ScriptJournal").path
        let canvas = data.appendingPathComponent("Journal").path
        #expect(!script.hasPrefix(canvas + "/"))
        let source = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Screenplay/ScriptJournal.swift")
        #expect(source.contains("appendingPathComponent(\"ScriptJournal\""))
        #expect(!source.contains("appendingPathComponent(\"Journal\""))
    }

    /// Nothing removes a script journal but a confirmation that left nothing waiting or the user's
    /// own choice, by the source: every removal is in ScriptJournal.swift, and each caller is one of those.
    @Test @concurrent nonisolated func nothingRemovesAScriptJournalButAConfirmationOrAChoice() async throws {
        let code = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Screenplay/ScriptJournal.swift")
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        func count(_ text: String) -> Int { code.components(separatedBy: text).count - 1 }
        #expect(count("removeItem(") == 3, "a session's two files, its empty folders, the user's folder (Släng)")
        #expect(count("$0.removeFiles()") == 2, "retire (the user's choice) and removeNow (nothing waits)")
        #expect(count("removeNow()") == 4, "its declaration, settleIfDone (twice: local mode's wait and at once), close; only when settled")
        let settle = try #require(AppSource.body(of: "private func settleIfDone()", in: code))
        #expect(settle.contains("guard isSettled, hasFile, !keepUntilChecked else { return }"))
        let close = try #require(AppSource.body(of: "public func close() async", in: code))
        #expect(close.contains("if isSettled, hasFile, linger == nil, !keepUntilChecked { removeNow() }"))
        #expect(count("store.removeUserFolder(userId:") == 1)
        let discard = try #require(AppSource.body(of: "func discardAll(userId: String)", in: code))
        #expect(discard.contains("journal.discard()") && discard.contains("try store.removeUserFolder(userId: userId)"))
        #expect(code.contains("if keep { try FileManager.default.copyItem(at: url, to: target) } else { try FileManager.default.moveItem(at: url, to: target) }"),
                "a damaged file is kept aside, never removed")
    }

    /// Plan 2.2: what a keystroke writes and how long its sync takes (printed, not required).
    @Test func measureBytesPerKeystrokeAndSyncTime() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let j = journal(registry(folder))
        let paragraphs = [
            (ScreenplayElement.action, "Anna går fram till fönstret och ser ut över den regniga gatan, där en bil just stannar."),
            (.dialogue, "Jag sa ju att han skulle komma tillbaka, men ingen av er ville tro mig. Nu får ni se själva."),
            (.sceneHeading, "EXT. HAMNEN - NATT"),
        ]
        for (type, line) in paragraphs {
            var text = start + [sb(type, "")]
            var total = 0, syncs: [UInt64] = []
            for ch in line {
                text[text.count - 1].text.append(ch)
                j.changed(text)
                _ = await j.writeBeforeSend(text)
                await j.waitForDisk()
                total += j.lastLineBytes
                syncs.append(j.lastSyncNanos)
            }
            syncs.sort()
            let median = Double(syncs[syncs.count / 2]) / 1_000_000
            print("script journal measurement: \(type.rawValue) \(line.count) chars: \(total / line.count) bytes per keystroke, F_FULLFSYNC median \(String(format: "%.2f", median)) ms, max \(String(format: "%.2f", Double(syncs.last ?? 0) / 1_000_000)) ms")
            j.confirmed(text, mark: await j.writeBeforeSend(text))
        }
    }
}

@Suite struct ScriptJournalMergeTests {
    let a = sb(.sceneHeading, "INT. KÖK - DAG"), b = sb(.action, "Anna väntar."), c = sb(.dialogue, "Hej."), d = sb(.action, "Bo går.")

    @Test func everyCaseOfTheTable() {
        let base = [a, b, c, d]
        // Same.
        #expect(ScriptJournalMerge.merge(base: base, mine: base + [sb(.action, "x")], theirs: base + [sb(.action, "x")]) == .same)
        // Fast forward.
        let mine = [a, sb(.action, "Anna väntar länge."), c, d]
        #expect(ScriptJournalMerge.merge(base: base, mine: mine, theirs: base) == .fastForward(mine: mine))
        // Merged: different blocks.
        let theirs = [a, b, c, sb(.action, "Bo springer.")]
        #expect(ScriptJournalMerge.merge(base: base, mine: mine, theirs: theirs)
                == .merged(result: [a, sb(.action, "Anna väntar länge."), c, sb(.action, "Bo springer.")]))
        // Merged: an insertion on each side in different places.
        #expect(ScriptJournalMerge.merge(base: base, mine: [a, sb(.action, "Ny 1."), b, c, d], theirs: [a, b, c, d, sb(.action, "Ny 2.")])
                == .merged(result: [a, sb(.action, "Ny 1."), b, c, d, sb(.action, "Ny 2.")]))
        // Conflict: the same block both ways.
        let theirsSame = [a, sb(.action, "Anna sover."), c, d]
        guard case .conflict(let result, let conflicts) = ScriptJournalMerge.merge(base: base, mine: mine, theirs: theirsSame) else {
            Issue.record("expected a conflict"); return
        }
        #expect(result == theirsSame, "the server's side until the user chooses")
        #expect(conflicts.count == 1)
        #expect(conflicts[0].mine == [sb(.action, "Anna väntar länge.")])
        #expect(conflicts[0].heading == "INT. KÖK - DAG")
        #expect(ScriptJournalMerge.keepMine(conflicts[0], in: result) == mine, "Behåll min puts mine back")
        // Conflict: deleted on one side, changed on the other.
        guard case .conflict(_, let deleted) = ScriptJournalMerge.merge(base: base, mine: mine, theirs: [a, c, d]) else {
            Issue.record("expected a conflict"); return
        }
        #expect(deleted.first?.mine == [sb(.action, "Anna väntar länge.")])
        // Conflict: two different insertions in one gap.
        guard case .conflict = ScriptJournalMerge.merge(base: base, mine: base + [sb(.action, "Min.")], theirs: base + [sb(.action, "Deras.")]) else {
            Issue.record("expected a conflict"); return
        }
        // Replaced: said by the server, and by the rule of thumb.
        #expect(ScriptJournalMerge.merge(base: base, mine: mine, theirs: theirs, replaced: true) == .replaced)
        #expect(ScriptJournalMerge.merge(base: base, mine: mine, theirs: [sb(.action, "Helt"), sb(.action, "annan"), sb(.action, "text")]) == .replaced)
        #expect(!ScriptJournalMerge.looksReplaced(base: [a, b], theirs: []), "fewer than 4 blocks: never by the rule")
    }

    @Test func nothingOfMineIsEverDroppedByAMerge() {
        // Random edits on both sides: every block of mine is in the result or in a conflict's mine.
        var rng = SystemRandomNumberGenerator()
        let words = ["Anna", "Bo", "Cleo", "väntar", "går", "ser", "INT.", "EXT.", "natt", "dag"]
        func random(_ n: Int) -> [ScreenplayBlock] {
            (0..<n).map { _ in sb([.action, .dialogue, .character][Int.random(in: 0..<3, using: &rng)], words.shuffled(using: &rng).prefix(3).joined(separator: " ")) }
        }
        func mutate(_ list: [ScreenplayBlock]) -> [ScreenplayBlock] {
            var out = list
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                switch Int.random(in: 0..<3, using: &rng) {
                case 0 where !out.isEmpty: out[Int.random(in: 0..<out.count, using: &rng)].text += " ändrad"
                case 1: out.insert(random(1)[0], at: Int.random(in: 0...out.count, using: &rng))
                default: if !out.isEmpty { out.remove(at: Int.random(in: 0..<out.count, using: &rng)) }
                }
            }
            return out
        }
        for _ in 0..<300 {
            let base = random(6), mine = mutate(base), theirs = mutate(base)
            switch ScriptJournalMerge.merge(base: base, mine: mine, theirs: theirs) {
            case .same, .replaced: break
            case .fastForward(let text): #expect(text == mine)
            case .merged(let result):
                for block in mine where !Set(base).contains(block) { #expect(result.contains(block), "mine kept: \(block.text)") }
            case .conflict(let result, let conflicts):
                let kept = Set(result).union(conflicts.flatMap(\.mine))
                for block in mine where !Set(base).contains(block) { #expect(kept.contains(block), "mine kept: \(block.text)") }
            }
        }
    }
}
