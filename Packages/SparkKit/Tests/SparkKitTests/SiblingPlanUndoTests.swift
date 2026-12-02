import Foundation
import Testing
@testable import SparkKit

/// Send to Flimmer in the undo history (pass 8, F2 and run 10): a made-up Jämmer sends a plan
/// (two takes, one new clip on a new track, two originals muted with their flag) and then one
/// transcript per take, as the real one does. That is ONE undo step, named after the sibling;
/// ⌘Z ×3 and ⇧⌘Z ×3 leave exactly what the plan and the transcripts made: the same clip and
/// track ids, the same transcripts, the originals muted. No real sibling, no window: a real
/// `UndoManager` with its default settings outside the event loop, and a fake server
/// (`FakePlanServer`: clips, tracks and transcripts, a clip's transcript going with it).
@MainActor @Suite struct SiblingPlanUndoTests {
    let f = PlanFixture()
    let file: @Sendable (String) async -> URL? = { URL(fileURLWithPath: "/kept/\($0).wav") }

    /// Two takes (one linked, one free), a new clip on a new track; the originals are muted.
    func plan() throws -> SiblingPlanResolved {
        try f.resolve(PlanFixture.params(dryRun: false, items: [
            .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a"]),
            .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
            .object(["kind": "new", "uploadId": "up_b", "name": "Ny replik", "position": ["timelineOffset": 12]]),
        ]))
    }

    static func transcript(_ words: [String]) -> AudioTranscript {
        AudioTranscript(language: "sv-SE",
                        words: words.enumerated().map { n, w in .init(text: w, start: Double(n) * 0.3, end: Double(n) * 0.3 + 0.25) },
                        source: .init(app: "jammer", engine: "apple", model: "dictation", local: true), media: .init(duration: 2))
    }

    /// The step's name as the Swedish app registers it.
    static func name(_ sibling: String) -> String { Localization.$override.withValue(.swedish) { SiblingRequestText.requestedBy(sibling) } }

    struct State: Equatable {
        var clips: [String: Bool]           // id → muted
        var tracks: [String]
        var transcripts: [String: [String]] // clip id → words
    }

    func state(_ server: FakePlanServer) async -> State {
        let clips = await server.clips, tracks = await server.tracks, transcripts = await server.transcripts
        return State(clips: clips.mapValues { $0.muted == true }, tracks: tracks.keys.sorted(),
                     transcripts: transcripts.mapValues { $0.words.map(\.text) })
    }

    /// What the app does with a sibling's plan once it is carried out (`registerPlanUndo`).
    func carryOut(_ server: FakePlanServer, sibling: String, undo: UndoManager) async throws -> SiblingPlanStep {
        let resolved = try plan()
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: sibling,
                                   name: Self.name(sibling), file: file)
        step.register(on: undo)
        return step
    }

    /// What the app does with `audio.setTranscript` (`transcriptOperation`): stores it, then it
    /// joins the plan's step, or is a step of its own (as `TranscriptUndo`).
    func sendTranscript(_ transcript: AudioTranscript, clipId: String, sibling: String, step: SiblingPlanStep,
                        server: FakePlanServer, undo: UndoManager) async throws -> Bool {
        let before = await server.transcripts[clipId]
        try await server.storeTranscript(transcript, clipId: clipId)
        if step.join(transcript, clipId: clipId, sibling: sibling) { return true }
        let target = OwnStep()
        keep.steps.append(target)
        undo.separateStep {
            undo.registerUndo(withTarget: target) { _ in
                Task { if let before { try? await server.storeTranscript(before, clipId: clipId) } else { await server.removeTranscript(clipId) } }
            }
            undo.setActionName(Self.name(sibling))
        }
        return false
    }

    final class OwnStep {}
    /// UndoManager does not retain its targets.
    final class Keep { var steps: [OwnStep] = []; var pending: [Task<Void, Never>] = [] }
    let keep = Keep()

    /// As the app's `transcriptOperation` with `TranscriptUndo`: stored, then it joins the
    /// plan's step or is a step of its own whose ⌘Z stores what was there before and whose
    /// ⇧⌘Z stores it again.
    func sendTranscriptAsTheApp(_ transcript: AudioTranscript, clipId: String, sibling: String, step: SiblingPlanStep,
                                server: FakePlanServer, undo: UndoManager) async throws -> Bool {
        let before = await server.transcripts[clipId]
        try await server.storeTranscript(transcript, clipId: clipId)
        if step.join(transcript, clipId: clipId, sibling: sibling) { return true }
        ownTranscriptStep(clipId: clipId, back: before, forth: transcript, server: server, undo: undo)
        return false
    }

    func ownTranscriptStep(clipId: String, back: AudioTranscript?, forth: AudioTranscript?, server: FakePlanServer, undo: UndoManager) {
        let target = OwnStep()
        keep.steps.append(target)
        undo.separateStep {
            undo.registerUndo(withTarget: target) { _ in
                MainActor.assumeIsolated {
                    ownTranscriptStep(clipId: clipId, back: forth, forth: back, server: server, undo: undo)
                    keep.pending.append(Task {
                        if let back { try? await server.storeTranscript(back, clipId: clipId) } else { await server.removeTranscript(clipId) }
                    })
                }
            }
            undo.setActionName(Self.name("Jämmer"))
        }
    }

    func settled(_ step: SiblingPlanStep) async {
        await step.settled()
        for task in keep.pending { await task.value }
    }

    /// Pass 9, error A: ⌘Z of a second plan on the same originals unmuted them, though the first
    /// plan had muted them before it and its takes were still there (original and take were
    /// both heard). Undo puts back each original's mute, and the track's volume the plan set,
    /// as they were just before THAT plan: two plans on the same originals (each also setting
    /// the music track's volume), ⌘Z of the second (still muted, the first plan's volume), ⌘Z of
    /// the first (unmuted, the volume as before both), ⇧⌘Z of both (muted, the second's volume).
    @Test func undoingAPlanPutsBackWhatTheOriginalsAndTracksWereJustBeforeIt() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let undo = UndoManager()
        let items: [JSONValue] = [.object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a"]),
                                  .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"])]
        func muted() async -> [Bool] { let c = await server.clips; return [c["clip-linked"]?.muted == true, c["clip-free"]?.muted == true] }
        func volume() async -> Double? { await server.tracks["t-musik"]?.volume }
        struct Snap: Equatable { var muted: [Bool]; var volume: Double? }
        func snap() async -> Snap { Snap(muted: await muted(), volume: await volume()) }
        func carry(_ fixture: PlanFixture, volume: Double) async throws -> SiblingPlanStep {
            let resolved = try fixture.resolve(PlanFixture.params(dryRun: false, items: items, trackSettings: [["trackId": "t-musik", "volume": .number(volume)]]))
            let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
            let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: "Jämmer",
                                       name: Self.name("Jämmer"), file: file)
            step.register(on: undo)
            return step
        }
        #expect(await snap() == Snap(muted: [false, false], volume: 0.9))
        let first = try await carry(f, volume: 0.5)
        #expect(await snap() == Snap(muted: [true, true], volume: 0.5))
        // The second plan is checked against the project as it is now (the app reads the timeline first).
        var now = f
        now.linkedClip.muted = true; now.freeClip.muted = true; now.musik.volume = 0.5
        let second = try await carry(now, volume: 0.3)
        #expect(await snap() == Snap(muted: [true, true], volume: 0.3))
        #expect(second.applied.mutedBefore == ["clip-linked": true, "clip-free": true])

        undo.undo(); await second.settled()
        #expect(await muted() == [true, true], "⌘Z of the second plan: the originals stay muted, as the first plan left them")
        #expect(await volume() == 0.5, "… and the track has the first plan's volume")
        #expect(await server.clips.count == f.clips.count + 2, "the first plan's takes are still there")
        undo.undo(); await first.settled()
        #expect(await muted() == [false, false], "⌘Z of the first plan: unmuted, as before it")
        #expect(await volume() == 0.9)
        #expect(await server.clips.count == f.clips.count)

        undo.redo(); await first.settled()
        #expect(await snap() == Snap(muted: [true, true], volume: 0.5))
        undo.redo(); await second.settled()
        #expect(await snap() == Snap(muted: [true, true], volume: 0.3), "⇧⌘Z of both: muted, the second plan's volume")
        #expect(await server.clips.count == f.clips.count + 4)

        // And back down once more: the redone plans remember the same states.
        undo.undo(); await second.settled()
        #expect(await snap() == Snap(muted: [true, true], volume: 0.5))
        undo.undo(); await first.settled()
        #expect(await snap() == Snap(muted: [false, false], volume: 0.9))
    }

    /// The sibling's uploads: there until it deletes them (Jämmer does at once after a plan).
    final class Uploads: @unchecked Sendable {
        var gone = false
        func file(_ id: String) -> URL? { gone ? nil : URL(fileURLWithPath: "/kept/\(id).wav") }
    }

    func carryOut(_ server: FakePlanServer, uploads: Uploads, undo: UndoManager) async throws -> SiblingPlanStep {
        let resolved = try plan()
        let file: @Sendable (String) async -> URL? = { uploads.file($0) }
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: "Jämmer",
                                   name: Self.name("Jämmer"), file: file)
        step.register(on: undo)
        return step
    }

    /// Pass 9, error B: the second ⇧⌘Z did nothing ("The file of upload … is no longer kept"),
    /// since Jämmer had deleted its uploads right after the plan. Now ⌘Z has the server keep
    /// each new clip's file and ⇧⌘Z puts the clips back from there: plan, Jämmer deletes its
    /// uploads, ⌘Z, ⇧⌘Z: the clips come back with the same ids and no upload is needed. The
    /// kept files go when the redo can no longer happen: a new step after ⌘Z, or the project
    /// closing (`forget`).
    @Test func aRedoNeedsNoFileOfTheSiblingsAndPutsTheClipsBackWithTheirIds() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        await server.set(keepsFiles: true)
        let uploads = Uploads()
        let undo = UndoManager()
        var reports: [String] = []
        let step = try await carryOut(server, uploads: uploads, undo: undo)
        step.reported = { report in
            switch report { case .undone: reports.append("undone"); case .redone: reports.append("redone"); case .problem(let p): reports.append("problem \(p.reason)") }
        }
        let ids = step.clipIds
        let afterPlan = await state(server)
        uploads.gone = true   // Jämmer: DELETE /api/v1/uploads/{id}, right after the plan

        undo.undo(); await step.settled()
        #expect(Set(await server.kept.keys) == Set(ids), "⌘Z: the server keeps every new clip's file")
        #expect(await state(server).clips.count == f.clips.count)
        undo.redo(); await step.settled()
        #expect(await state(server) == afterPlan, "⇧⌘Z: everything back, with the same ids, although the uploads are gone")
        #expect(step.clipIds == ids)
        #expect(await server.log.filter { $0.hasPrefix("restore ") }.count == ids.count)
        #expect(await server.kept.isEmpty)
        #expect(reports == ["undone", "redone"])

        // ⌘Z, then another change: the redo is gone, and with it the files kept for it.
        undo.undo(); await step.settled()
        #expect(await server.kept.count == ids.count)
        let other = OwnStep()
        keep.steps.append(other)
        undo.separateStep { undo.registerUndo(withTarget: other) { _ in } }
        #expect(!undo.canRedo)
        await TestWait.until { await server.kept.isEmpty }
        let keptAfter = await server.kept, discarded = await server.discarded
        #expect(keptAfter.isEmpty && Set(discarded) == Set(ids), "the server was told to delete them")
    }

    @Test func aStepForgottenAsTheProjectClosesLetsItsKeptFilesGo() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        await server.set(keepsFiles: true)
        let undo = UndoManager()
        let step = try await carryOut(server, uploads: Uploads(), undo: undo)
        undo.undo(); await step.settled()
        #expect(await server.kept.count == step.clipIds.count && undo.canRedo)
        step.forget()
        #expect(!undo.canRedo && !undo.canUndo)
        await TestWait.until { await server.kept.isEmpty }
        let keptAfter = await server.kept, discarded = await server.discarded
        #expect(keptAfter.isEmpty && discarded.count == step.clipIds.count)
    }

    /// Planted: the server no longer has one clip's kept file and the sibling deleted its
    /// upload. ⇧⌘Z then cannot be done: nothing is put back, the step leaves the history, and
    /// the window (in the app's language) and the agent are told why in plain words.
    @Test func aRedoThatCannotBeDoneSaysWhyAndPutsNothingBack() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        await server.set(keepsFiles: true)
        let uploads = Uploads()
        let undo = UndoManager()
        let beforePlan = await state(server)
        let step = try await carryOut(server, uploads: uploads, undo: undo)
        var problems: [SiblingPlanStep.Problem] = []
        step.reported = { if case .problem(let p) = $0 { problems.append(p) } }
        uploads.gone = true
        undo.undo(); await step.settled()
        let first = step.applied.created[0]
        await server.loseKeptFile(first.clip.id)
        undo.redo(); await step.settled()

        #expect(await state(server) == beforePlan, "nothing was put back")
        #expect(!undo.canUndo && !undo.canRedo, "the step left the history: ⌘Z has nothing to take back")
        #expect(await server.kept.isEmpty, "the other clips' kept files were let go")
        let problem = try #require(problems.first)
        #expect(problems.count == 1 && problem.kind == .redo && problem.reason == "file_not_kept")
        let clipName = step.resolved.items[first.item].fileName
        let describe: (any Error) -> String = { _ in "?" }
        #expect(Localization.$override.withValue(.swedish) { problem.text(describe: describe) }
                == "Kunde inte göra om ”Begärt av Jämmer”: ljudet till klippet ”\(clipName)” finns inte längre kvar på servern, och appen som skickade det har tagit bort sin fil. Inget lades tillbaka.")
        #expect(Localization.$override.withValue(.english) { problem.text(describe: describe) }
                == "Couldn’t redo “Begärt av Jämmer”: the sound of the clip “\(clipName)” is no longer kept on the server, and the app that sent it has deleted its file. Nothing was put back.")
        #expect(problem.agentText.contains("redo (⇧⌘Z) of the plan could not be done, and nothing was put back")
                && problem.agentText.contains("The sound of the clip \(clipName) is no longer kept"))

        // Any other failure: the app's words for the error, inside the same sentence.
        let other = SiblingPlanStep.Problem(kind: .redo, name: "Begärt av Jämmer", error: APIError.server(status: 500, message: "boom"))
        #expect(Localization.$override.withValue(.swedish) { other.text { _ in "Servern svarade inte." } }
                == "Kunde inte göra om ”Begärt av Jämmer”. Servern svarade inte. Inget lades tillbaka.")
        #expect(other.reason == "redo_failed")
    }

    /// Pass 9: Jämmer sent the transcripts again with nothing in between in Flimmer's history,
    /// and they went into the plan's step. Now: the plan and the FIRST transcript for a take are
    /// one step; the same take's transcript again is a step of its own; and one more (the other
    /// take's first, but after that step) is a step of its own. ⌘Z takes back exactly one step
    /// at a time, ⇧⌘Z brings them back one at a time.
    @Test func onlyTheFirstTranscriptPerClipJoinsThePlanAndEachLaterOneIsAStepOfItsOwn() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let undo = UndoManager()
        let beforePlan = await state(server)
        let step = try await carryOut(server, sibling: "Jämmer", undo: undo)
        let takes = step.applied.created.filter { $0.clip.sourceTrackId != nil }.map(\.clip.id)
        let first = Self.transcript(["Vi", "ses", "vid", "detaljen", "när", "solen", "går", "upp"])
        let again = Self.transcript(["Vi", "ses", "vid", "kajen", "när", "solen", "går", "upp"])
        let other = Self.transcript(["Godmorgon,", "båten", "går", "klockan", "7"])

        #expect(try await sendTranscriptAsTheApp(first, clipId: takes[1], sibling: "Jämmer", step: step, server: server, undo: undo),
                "the take's first transcript joins the plan")
        let afterFirst = await state(server)
        #expect(try await !sendTranscriptAsTheApp(again, clipId: takes[1], sibling: "Jämmer", step: step, server: server, undo: undo),
                "the same take again: a step of its own")
        let afterAgain = await state(server)
        #expect(try await !sendTranscriptAsTheApp(other, clipId: takes[0], sibling: "Jämmer", step: step, server: server, undo: undo),
                "another one after that step: a step of its own")
        let afterOther = await state(server)
        #expect(step.transcripts.count == 1 && keep.steps.count == 2)
        #expect(undo.undoActionName == Self.name("Jämmer"), "the own steps are named after the sibling too")
        #expect(afterOther.transcripts[takes[1]] == again.words.map(\.text) && afterOther.transcripts[takes[0]] == other.words.map(\.text))

        // ⌘Z, one step at a time.
        undo.undo(); await settled(step)
        #expect(await state(server) == afterAgain, "1st ⌘Z: only the other take's transcript goes")
        undo.undo(); await settled(step)
        #expect(await state(server) == afterFirst, "2nd ⌘Z: the take has its first transcript again, the plan is still there")
        undo.undo(); await settled(step)
        #expect(await state(server) == beforePlan, "3rd ⌘Z: the plan and its first transcript go")
        #expect(!undo.canUndo)

        // ⇧⌘Z, one step at a time.
        undo.redo(); await settled(step)
        #expect(await state(server) == afterFirst, "1st ⇧⌘Z: the plan and the take's first transcript, same ids")
        undo.redo(); await settled(step)
        #expect(await state(server) == afterAgain)
        undo.redo(); await settled(step)
        #expect(await state(server) == afterOther)
        #expect(!undo.canRedo)
    }

    @Test func aPlanAndItsTwoTranscriptsAreOneStepAndUndoAndRedoKeepTheIds() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let undo = UndoManager()
        let step = try await carryOut(server, sibling: "Jämmer", undo: undo)
        let takes = step.applied.created.filter { $0.clip.sourceTrackId != nil }.map(\.clip.id)
        #expect(takes.count == 2)
        // Jämmer's two transcripts, one per take, right after the plan.
        let joined1 = try await sendTranscript(Self.transcript(["Godmorgon,", "båten", "går", "klockan", "7"]), clipId: takes[0],
                                                    sibling: "Jämmer", step: step, server: server, undo: undo)
        let joined2 = try await sendTranscript(Self.transcript(["Vi", "ses", "vid", "detaljen", "när", "solen", "går", "upp"]), clipId: takes[1],
                                                    sibling: "Jämmer", step: step, server: server, undo: undo)
        #expect(joined1 && joined2, "both transcripts are part of the plan's step")
        #expect(keep.steps.isEmpty)
        #expect(undo.undoActionName == Self.name("Jämmer"))

        let afterPlan = await state(server)
        #expect(afterPlan.clips["clip-linked"] == true && afterPlan.clips["clip-free"] == true, "the originals are muted")
        #expect(afterPlan.clips.count == 7 && afterPlan.tracks.count == 4, "three new clips, one new track")
        #expect(afterPlan.transcripts.count == 2)

        // ⌘Z ×3: the first takes the whole plan back (the history has nothing before it).
        for _ in 0..<3 { undo.undo(); await step.settled() }
        let undone = await state(server)
        #expect(undone.clips == Dictionary(uniqueKeysWithValues: f.clips.map { ($0.id, false) }), "as before the plan, nothing muted")
        #expect(undone.tracks == f.tracks.map(\.id).sorted() && undone.transcripts.isEmpty)
        #expect(!undo.canUndo, "the plan and its transcripts were one step")

        // ⇧⌘Z ×3: exactly what the plan and the transcripts made.
        for _ in 0..<3 { undo.redo(); await step.settled() }
        let redone = await state(server)
        #expect(redone == afterPlan, "the same clip and track ids, the same transcripts, the originals muted")
        #expect(step.applied.created.filter { $0.clip.sourceTrackId != nil }.map(\.clip.id) == takes)
        #expect(!undo.canRedo && undo.canUndo)

        // And once more: undo and redo again still the same.
        undo.undo(); await step.settled()
        undo.redo(); await step.settled()
        #expect(await state(server) == afterPlan)
    }

    @Test func aTranscriptOutsideThePlanIsAStepOfItsOwn() async throws {
        // Another sibling, a clip the plan did not make, a caller without a name, and anything
        // that happened in the undo history after the plan: each one its own step.
        for case_ in ["other sibling", "not the plan's clip", "no name", "after another step", "after undo and redo"] {
            let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
            let undo = UndoManager()
            let sibling = case_ == "no name" ? "" : "Jämmer"
            let step = try await carryOut(server, sibling: sibling, undo: undo)
            let take = step.applied.created[0].clip.id
            var clip = take, from = sibling
            switch case_ {
            case "other sibling": from = "Glimmer"
            case "not the plan's clip": clip = "clip-next"
            case "after another step":
                let doc = OwnStep()
                keep.steps.append(doc)
                undo.separateStep { undo.registerUndo(withTarget: doc) { _ in } }
            case "after undo and redo":
                undo.undo(); await step.settled()
                undo.redo(); await step.settled()
            default: break
            }
            let joined = try await sendTranscript(Self.transcript(["Hej"]), clipId: clip, sibling: from, step: step, server: server, undo: undo)
            #expect(!joined, "\(case_): a step of its own")
            #expect(step.transcripts.isEmpty, "\(case_)")
        }
    }

    @Test func theEditMenuSaysTheStepsNameInBothLanguages() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let undo = UndoManager()
        let step = try await carryOut(server, sibling: "Jämmer", undo: undo)
        #expect(Localization.$override.withValue(.swedish) { UndoMenu.undoTitle(undo) } == "Ångra Begärt av Jämmer")
        #expect(Localization.$override.withValue(.english) {
            // The name is what the app registered (its language at the time); here the English one.
            L("undoMenu.undoNamed", L("siblingRequest.requestedBy", "Jämmer"))
        } == "Undo Requested by Jämmer")
        #expect(Localization.$override.withValue(.swedish) { UndoMenu.redoTitle(undo) } == "Gör om", "nothing to redo: the plain word")
        undo.undo(); await step.settled()
        #expect(Localization.$override.withValue(.swedish) { UndoMenu.redoTitle(undo) } == "Gör om Begärt av Jämmer")
        #expect(Localization.$override.withValue(.swedish) { UndoMenu.undoTitle(undo) } == "Ångra")
        #expect(Localization.$override.withValue(.english) { UndoMenu.undoTitle(nil) } == "Undo")
    }

    /// Pass 9, F3: the Edit menu said "Ångra" / "Gör om" around every step. The menu's own items
    /// (the app's `UndoRedoCommands`) are titled by `UndoMenuState`, which follows the history
    /// the window's ⌘Z acts on: here that history is a real `UndoManager` with the plan's step,
    /// registered outside any event, as the app does. Its own AppKit titles
    /// (`undoMenuItemTitle`, Foundation's "Undo %@") have the name too: the name is set on the
    /// history ⌘Z uses, inside the step's group, not after it.
    @Test func theEditMenusItemsFollowTheWindowsHistoryAndSayTheStepsName() async throws {
        for (language, expected) in [(Localization.Override.swedish, ("Ångra Begärt av Jämmer", "Gör om Begärt av Jämmer", "Ångra", "Gör om")),
                                     (.english, ("Undo Requested by Jämmer", "Redo Requested by Jämmer", "Undo", "Redo"))] {
            let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
            let window = UndoManager()   // the window's history: what the menu's items act on
            let menu = UndoMenuState()
            menu.manager = { window }
            menu.start()
            let named = Localization.$override.withValue(language) { SiblingRequestText.requestedBy("Jämmer") }
            let resolved = try plan()
            let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
            let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server,
                                       sibling: "Jämmer", name: named, file: file)
            step.register(on: window)
            // Followed from the history's own notifications: nothing asks the menu.
            await TestWait.until { menu.canUndo }
            #expect(menu.canUndo && !menu.canRedo, "\(language.language): Undo can be chosen after the plan")
            #expect(window.undoMenuItemTitle.hasSuffix(named) && window.undoActionName == named)
            Localization.$override.withValue(language) { menu.refresh() }
            #expect(menu.undoTitle == expected.0)
            #expect(menu.redoTitle == expected.3, "nothing to redo: the plain word")

            window.undo(); await step.settled()
            await TestWait.until { menu.canRedo }
            #expect(menu.canRedo && !menu.canUndo)
            #expect(window.redoMenuItemTitle.hasSuffix(named))
            Localization.$override.withValue(language) { menu.refresh() }
            #expect(menu.redoTitle == expected.1)
            #expect(menu.undoTitle == expected.2)

            window.redo(); await step.settled()
            await TestWait.until { menu.canUndo }
            Localization.$override.withValue(language) { menu.refresh() }
            #expect(menu.undoTitle == expected.0, "\(language.language): after ⇧⌘Z the plan is on top again")
        }
    }
}

/// Pass 10, error D: ⇧⌘Z put the plan's new track back at the END (place 6 instead of 3), after
/// tracks that had come meanwhile without being in this undo history. A redo makes the track
/// again at the end, so the place it had is set right after (`SiblingPlanApplied.trackPlaces`).
/// Here: a plan with a new track (place 3), then an agent's `tracks.add` (place 4, not an
/// undo step), ⌘Z, ⇧⌘Z: the plan's track has the same id AND the same place, and the agent's
/// track is after it again; and once more down and up.
@MainActor @Suite struct SiblingPlanRedoPlaceTests {
    let f = PlanFixture()
    let file: @Sendable (String) async -> URL? = { URL(fileURLWithPath: "/kept/\($0).wav") }

    @Test func aRedoPutsTheNewTrackBackAtItsPlace() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        await server.set(keepsFiles: true)
        let undo = UndoManager()
        let resolved = try f.resolve(PlanFixture.params(dryRun: false, items: [
            .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
            .object(["kind": "new", "uploadId": "up_b", "name": "Ny replik", "position": ["timelineOffset": 12]]),
        ]))
        #expect(resolved.trackCount == 3)
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let planTrack = try #require(applied.createdTracks.first)
        #expect(applied.trackPlaces == [planTrack: 3])
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: "Jämmer",
                                   name: SiblingPlanUndoTests.name("Jämmer"), file: file)
        step.register(on: undo)
        let afterPlan = await server.order
        #expect(afterPlan == ["t-dialog", "t-locked", "t-musik", planTrack])
        // Another track, not in this undo history (an agent's tracks.add, another user's).
        let other = try await server.addTrack(name: "Effekter", id: nil).id
        #expect(await server.order == afterPlan + [other])

        for round in 1...2 {
            undo.undo(); await step.settled()
            #expect(await server.order == ["t-dialog", "t-locked", "t-musik", other], "round \(round): ⌘Z took the plan's track away")
            undo.redo(); await step.settled()
            #expect(step.applied.createdTracks == [planTrack], "round \(round): the same id")
            let order = await server.order
            #expect(order == afterPlan + [other], "round \(round): ⇧⌘Z put it back at place 3, not after \(other): \(order)")
            #expect(step.applied.trackPlaces == [planTrack: 3])
        }
    }
}

/// Collapsed takes in a sibling's plan (decisions 2026-11-19, 2, 3 and 9): a take joins its
/// line's take group as the active take, the group's earlier active take (another clip than
/// `takeOf`) is muted and named in `wouldMute` and `muted`, `created[i]` says the group and
/// `active: true`, ⌘Z and ⇧⌘Z put the group back exactly, and a ⌘Z after a colleague changed
/// the group writes nothing and leaves the history.
@MainActor @Suite struct SiblingPlanTakeGroupTests {
    let file: @Sendable (String) async -> URL? = { URL(fileURLWithPath: "/kept/\($0).wav") }

    /// clip-free is in a group with an older take of it, which is the active take and heard.
    static func groupedFixture() -> PlanFixture {
        var g = PlanFixture()
        g.takeGroups = true
        g.freeClip.muted = true
        g.freeClip.takeGroupId = "clip-free"
        g.freeClip.takeActive = false
        var old = AudioTrack(id: "take-old", duration: 2, timelineOffset: 1, trackId: "t-musik", createdAt: "2026-11-19T09:00:00Z")
        old.originalName = "Repliken (Jämmer)"
        old.sourceTrackId = "clip-free"
        old.muted = false
        old.takeGroupId = "clip-free"
        old.takeActive = true
        g.more = [old]
        return g
    }

    static let items: [JSONValue] = [.object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"])]

    /// Each clip's group, whether it is active, and its mute.
    struct Row: Equatable { var group: String?; var active: Bool; var muted: Bool }
    func rows(_ server: FakePlanServer) async -> [String: Row] {
        await server.clips.mapValues { Row(group: $0.takeGroupId, active: $0.takeActive == true, muted: $0.isMutedForAll) }
    }

    final class Reports { var all: [SiblingPlanStep.Report] = [] }

    @Test func aTakeJoinsItsLinesGroupAndUndoAndRedoPutTheGroupBackExactly() async throws {
        let g = Self.groupedFixture()
        // The dry run: the group's earlier active take is muted too, and the take joins the group as its active one.
        let dry = try g.resolve(PlanFixture.params(dryRun: true, items: Self.items)).dryRunJSON
        #expect(dry["wouldMute"] == .array(["clip-free", "take-old"]))
        guard case .array(let would)? = dry["wouldCreate"] else { Issue.record("no wouldCreate"); return }
        #expect(would.first?["takeGroupId"] == "clip-free" && would.first?["active"] == true)

        let server = FakePlanServer(clips: g.clips, tracks: g.tracks)
        let start = await rows(server)
        let resolved = try g.resolve(PlanFixture.params(dryRun: false, items: Self.items))
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let made = try #require(applied.created.first?.clip.id)
        let after = await rows(server)
        #expect(after["clip-free"] == Row(group: "clip-free", active: false, muted: true))
        #expect(after["take-old"] == Row(group: "clip-free", active: false, muted: true), "the earlier active take is muted")
        #expect(after[made] == Row(group: "clip-free", active: true, muted: false), "the new take is the active one, heard")
        #expect(await server.log.filter { $0.hasPrefix("audio ") }.isEmpty, "no mute of its own: the group's write did it")
        let result = resolved.resultJSON(applied)
        #expect(result["muted"] == .array(["clip-free", "take-old"]))
        guard case .array(let created)? = result["created"] else { Issue.record("no created"); return }
        #expect(created.first?["clipId"] == .string(made) && created.first?["takeGroupId"] == "clip-free" && created.first?["active"] == true)
        #expect(applied.groups.map(\.groupId) == ["clip-free"] && applied.mutedBefore.isEmpty, "the group's before replaces mutedBefore")

        let undo = UndoManager()
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: "Jämmer",
                                   name: SiblingPlanUndoTests.name("Jämmer"), file: file)
        step.register(on: undo)
        for round in 1...2 {
            undo.undo(); await step.settled()
            #expect(await rows(server) == start, "round \(round): ⌘Z gave the group back as it was, the take gone")
            undo.redo(); await step.settled()
            #expect(await rows(server) == after, "round \(round): ⇧⌘Z made the same group again, with the same id")
        }

        // A colleague makes the older take active meanwhile: ⌘Z writes nothing and the step goes.
        await server.colleagueActivates("take-old")
        let theirs = await rows(server)
        let reports = Reports()
        step.reported = { reports.all.append($0) }
        undo.undo(); await step.settled()
        #expect(await rows(server) == theirs, "nothing was written over the colleague's change")
        #expect(!undo.canUndo && !undo.canRedo, "the step left the history")
        guard case .problem(let problem)? = reports.all.last else { Issue.record("no problem reported"); return }
        #expect(problem.reason == "stale" && problem.kind == .undo)
        #expect(Localization.$override.withValue(.swedish) { problem.text { _ in "" } }.contains("ändrat gruppen av takes"))
    }

    /// An overlap with another take of the same line (the group the take joins) says so
    /// (`sameTakeGroup: true`); an overlap with any other clip does not have the field.
    @Test func anOverlapWithATakeOfTheSameLineSaysSo() throws {
        let g = Self.groupedFixture()
        let dry = try g.resolve(PlanFixture.params(dryRun: true, items: Self.items))
        let byClip = Dictionary(uniqueKeysWithValues: dry.overlaps.map { ($0.with, $0.sameTakeGroup) })
        #expect(byClip["take-old"] == true, "take-old is in clip-free's group: \(dry.overlaps)")
        #expect(byClip["clip-next"] == false, "clip-next is another clip on the same track: \(dry.overlaps)")
        guard case .array(let json)? = dry.dryRunJSON["overlaps"] else { Issue.record("no overlaps"); return }
        let old = json.first { $0["with"] == "take-old" }, next = json.first { $0["with"] == "clip-next" }
        #expect(old?["sameTakeGroup"] == true)
        #expect(next != nil && next?["sameTakeGroup"] == nil, "written only when true")
        // Without take groups on the server: no group, no field.
        var plain = Self.groupedFixture()
        plain.takeGroups = false
        #expect(try plain.resolve(PlanFixture.params(dryRun: true, items: Self.items)).overlaps.allSatisfy { !$0.sameTakeGroup })
    }

    /// Two lines' groups in one plan, on a server that writes several groups at once: the plan,
    /// ⌘Z and ⇧⌘Z each write both in ONE request; when a colleague changed the SECOND group, ⌘Z
    /// writes neither (the first is not written back on its own) and the step goes (decision
    /// 2026-11-19; the first group's write stood).
    @Test func twoGroupsGoInOneTransactionAndASecondStaleGroupWritesNothing() async throws {
        var g = Self.groupedFixture()
        g.linkedClip.muted = true
        g.linkedClip.takeGroupId = "clip-linked"
        g.linkedClip.takeActive = false
        var other = AudioTrack(id: "take-linked", duration: 2, linkedShotId: "shot-2", clipRelativeOffset: 0.5, sceneId: "scene-1",
                               trackId: "t-dialog", createdAt: "2026-11-19T09:00:00Z")
        other.sourceTrackId = "clip-linked"
        other.muted = false
        other.takeGroupId = "clip-linked"
        other.takeActive = true
        g.more.append(other)
        let items: [JSONValue] = [.object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
                                  .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_b"])]
        let server = FakePlanServer(clips: g.clips, tracks: g.tracks)
        await server.setBatch(true)
        let start = await rows(server)
        let resolved = try g.resolve(PlanFixture.params(dryRun: false, items: items))
        #expect(resolved.groupPlans.map(\.groupId).sorted() == ["clip-free", "clip-linked"])
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        #expect(await server.log.filter { $0.hasPrefix("group") } == ["groups clip-free,clip-linked"], "one request for both groups")
        let after = await rows(server)

        let undo = UndoManager()
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: server, transcripts: server, sibling: "Jämmer",
                                   name: SiblingPlanUndoTests.name("Jämmer"), file: file)
        step.register(on: undo)
        undo.undo(); await step.settled()
        #expect(await rows(server) == start, "⌘Z gave both groups back")
        #expect(await server.log.filter { $0.hasPrefix("group") }.last == "groups clip-linked,clip-free", "in one request, the opposite order")
        undo.redo(); await step.settled()
        #expect(await rows(server) == after, "⇧⌘Z made both again")
        #expect(await server.log.filter { $0.hasPrefix("group") }.last == "groups clip-free,clip-linked")

        // A colleague changes clip-free's group, the SECOND in ⌘Z's request (clip-linked's is
        // first): ⌘Z writes nothing at all, not even clip-linked's group back.
        await server.colleagueActivates("take-old")
        let theirs = await rows(server)
        let reports = Reports()
        step.reported = { reports.all.append($0) }
        undo.undo(); await step.settled()
        #expect(await rows(server) == theirs, "the first group (clip-linked) was not written back either")
        #expect(await server.log.last == "groups refused clip-linked,clip-free")
        #expect(!undo.canUndo && !undo.canRedo, "the step left the history")
        guard case .problem(let problem)? = reports.all.last else { Issue.record("no problem reported"); return }
        #expect(problem.reason == "stale" && problem.kind == .undo)
    }

    /// Old data in no group: the plan collects the whole chain (older takes heard today too).
    @Test func aTakeOfOldDataCollectsTheWholeChain() async throws {
        var g = PlanFixture()
        g.takeGroups = true
        var old = AudioTrack(id: "take-old", duration: 2, timelineOffset: 1, trackId: "t-musik", createdAt: "2026-11-19T09:00:00Z")
        old.sourceTrackId = "clip-free"
        old.muted = false
        g.more = [old]
        let server = FakePlanServer(clips: g.clips, tracks: g.tracks)
        let start = await rows(server)
        let resolved = try g.resolve(PlanFixture.params(dryRun: false, items: Self.items))
        #expect(resolved.groupPlans.map(\.groupId) == ["clip-free"], "named after the root")
        #expect(resolved.muted == ["clip-free", "take-old"])
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let made = try #require(applied.created.first?.clip.id)
        let now = await rows(server)
        #expect(now["clip-free"]?.muted == true && now["take-old"]?.muted == true && now[made] == Row(group: "clip-free", active: true, muted: false))
        try await applied.undo(server)
        #expect(await rows(server) == start, "undo: in no group again, both heard as before")
    }
}

extension FakePlanServer {
    func removeTranscript(_ clipId: String) { transcripts[clipId] = nil }
    func setBatch(_ on: Bool) { batch = on }
}
