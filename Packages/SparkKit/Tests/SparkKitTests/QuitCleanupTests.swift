import Foundation
import Testing
@testable import SparkKit

/// The one function both ways out of the app run before the process ends (Support/QuitCleanup.swift):
/// its order, that it runs once, and the record of every last-resort quit.
@MainActor
@Suite struct QuitCleanupTests {
    @MainActor final class Recorder {
        var calls: [String] = []
        var helperMayFinish = true
        var saveMayFinish = true
        var canvasesSaved = true
        /// The canvas saves' limit for these tests: a test that holds the save on purpose tests the
        /// ORDER, not the limit, and must not depend on the production 8 s outlasting the test's
        /// own latency. Under the full suite the main actor that every @MainActor suite shares has
        /// been busy for more than 8 s (the order test passed once after 9.2 s and failed twice,
        /// 2026-11-26): the step then gave up as it should and the helper was stopped mid-save,
        /// failing the order check. The limit itself is tested in QuitCanvasSaveTests.
        var saveCanvasesWithin: TimeInterval = 600
        func cleanup() -> QuitCleanup {
            QuitCleanup(.init(
                markUploads: { self.calls.append("markUploads") },
                saveWindowState: { self.calls.append("saveWindowState") },
                flush: { self.calls.append("flush") },
                removeTemporaryFiles: { self.calls.append("removeTemporaryFiles") },
                saveCanvases: {
                    self.calls.append("saveCanvases:start")
                    while !self.saveMayFinish { try? await Task.sleep(for: .milliseconds(2)) }
                    self.calls.append("saveCanvases:end")
                    return self.canvasesSaved
                },
                stopLocalHelper: {
                    self.calls.append("stopLocalHelper:start")
                    while !self.helperMayFinish { try? await Task.sleep(for: .milliseconds(2)) }
                    self.calls.append("stopLocalHelper:end")
                },
                dropHelperSecret: { self.calls.append("dropHelperSecret") }), saveCanvasesWithin: saveCanvasesWithin)
        }
    }

    static func defaults(_ name: String = UUID().uuidString) -> (UserDefaults, () -> Void) {
        let suite = "flimmer-quit-test-\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func theStepsRunInOrderTheQuickOnesBeforeTheHelperAndTheSecretAfterIt() async {
        let recorder = Recorder()
        let cleanup = recorder.cleanup()
        #expect(cleanup.pending == QuitCleanupStage.allCases && !cleanup.isComplete && !cleanup.hasStarted)
        await cleanup.run()
        #expect(recorder.calls == ["markUploads", "saveWindowState", "flush", "removeTemporaryFiles", "saveCanvases:start", "saveCanvases:end", "stopLocalHelper:start", "stopLocalHelper:end", "dropHelperSecret"])
        #expect(cleanup.finished == [.markUploads, .saveWindowState, .flush, .removeTemporaryFiles, .saveCanvases, .stopLocalHelper, .dropHelperSecret])
        #expect(cleanup.isComplete && cleanup.pending.isEmpty)
        #expect(QuitCleanupStage.allCases.map(\.rawValue) == ["markUploads", "saveWindowState", "flush", "removeTemporaryFiles", "saveCanvases", "stopLocalHelper", "dropHelperSecret"])
    }

    @Test func askedAgainItDoesNothingASecondTime() async {
        let recorder = Recorder()
        let cleanup = recorder.cleanup()
        await cleanup.run()
        await cleanup.run()
        await cleanup.run()
        #expect(recorder.calls.count == 9 && recorder.calls.filter { $0 == "stopLocalHelper:start" }.count == 1)
        #expect(recorder.calls.filter { $0 == "saveCanvases:start" }.count == 1)
    }

    /// The normal termination is waiting for the helper when the last resort is taken: the
    /// second caller waits for the SAME run, and what is pending is known meanwhile.
    @Test func bothWaysOutShareOneRunAndWhatIsPendingIsKnownWhileItRuns() async throws {
        let recorder = Recorder()
        recorder.helperMayFinish = false
        let cleanup = recorder.cleanup()
        let normal = Task { await cleanup.run() }
        // Bounded (flake2): without the step this fails instead of spinning for ever.
        let reached = await TestWait.until { recorder.calls.contains("stopLocalHelper:start") }
        if !reached { recorder.helperMayFinish = true }
        try #require(reached, "the helper's stop started")
        // The quick steps are done whatever the helper takes; the helper and its secret are pending.
        #expect(cleanup.finished == [.markUploads, .saveWindowState, .flush, .removeTemporaryFiles, .saveCanvases])
        #expect(cleanup.pending == [.stopLocalHelper, .dropHelperSecret] && cleanup.hasStarted)
        let lastResort = Task { await cleanup.run() }
        for _ in 0..<50 { await Task.yield() }
        #expect(recorder.calls.filter { $0 == "stopLocalHelper:start" }.count == 1, "the helper is not stopped twice")
        #expect(!recorder.calls.contains("dropHelperSecret"), "the secret is not dropped before the helper has stopped")
        recorder.helperMayFinish = true
        await normal.value
        await lastResort.value
        #expect(recorder.calls == ["markUploads", "saveWindowState", "flush", "removeTemporaryFiles", "saveCanvases:start", "saveCanvases:end", "stopLocalHelper:start", "stopLocalHelper:end", "dropHelperSecret"])
        #expect(cleanup.isComplete)
    }

    /// The last resort is taken while the normal
    /// termination is saving the canvases. It joins the same run: the canvases are saved once,
    /// and the helper is stopped only after the save, in both ways out.
    @Test func theCanvasSaveComesBeforeTheHelperInBothWaysOut() async throws {
        let recorder = Recorder()
        recorder.saveMayFinish = false
        let cleanup = recorder.cleanup()
        let normal = Task { await cleanup.run() }
        // Bounded: without the step this fails instead of hanging.
        let reached = await QuitCanvasSaveTests.until { recorder.calls.contains("saveCanvases:start") }
        if !reached { recorder.saveMayFinish = true }
        try #require(reached, "the canvas save started")
        #expect(cleanup.finished == [.markUploads, .saveWindowState, .flush, .removeTemporaryFiles], "after the drafts' flush")
        let lastResort = Task { await cleanup.run() }
        for _ in 0..<50 { await Task.yield() }
        #expect(!recorder.calls.contains("stopLocalHelper:start"), "the helper is not stopped while the canvases are being saved")
        recorder.saveMayFinish = true
        await lastResort.value
        await normal.value
        #expect(recorder.calls.filter { $0 == "saveCanvases:start" }.count == 1, "saved once")
        // Not `!`: a missing step fails this test instead of crashing the whole test process.
        let saved = try #require(recorder.calls.firstIndex(of: "saveCanvases:end"), "the canvas save ended")
        let helper = try #require(recorder.calls.firstIndex(of: "stopLocalHelper:start"), "the helper was stopped")
        #expect(saved < helper)
        #expect(cleanup.isComplete)
    }

    /// A canvas save that did not go through leaves its step pending, and the rest still runs.
    @Test func aCanvasSaveThatFailedLeavesItsStepPendingAndTheRestRuns() async {
        let recorder = Recorder()
        recorder.canvasesSaved = false
        let cleanup = recorder.cleanup()
        await cleanup.run()
        #expect(recorder.calls.suffix(3) == ["stopLocalHelper:start", "stopLocalHelper:end", "dropHelperSecret"])
        #expect(cleanup.pending == [.saveCanvases] && !cleanup.isComplete)
        await cleanup.run()
        #expect(recorder.calls.filter { $0 == "saveCanvases:start" }.count == 1, "asked again, nothing runs a second time")
    }

    @Test func everyUseOfTheLastResortIsRecordedWithWhatWasPending() {
        let (defaults, remove) = Self.defaults()
        defer { remove() }
        let log = QuitLastResortLog(defaults: defaults)
        #expect(log.count == 0 && log.entries.isEmpty && log.takeUnreported() == nil)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let first = QuitLastResort(at: at, reason: .delegateNotReached, elapsed: 1.52, pendingBefore: QuitCleanupStage.allCases,
                                   holds: ["upload.p1", "workspaceSettings.general"], openSheets: 1)
        let line = log.record(first)
        #expect(line == "last-resort quit #1 (delegateNotReached) 1.5 s after the confirmation: pending before the cleanup: markUploads, saveWindowState, flush, removeTemporaryFiles, saveCanvases, stopLocalHelper, dropHelperSecret; not done at exit: nothing; held: upload.p1, workspaceSettings.general; open sheets: 1")
        #expect(log.count == 1 && log.entries == [first])
        // The cleanup's outcome replaces the same use's record; the count stays.
        var timedOut = first
        timedOut.reason = .cleanupTimedOut
        timedOut.pendingAtExit = ["stopLocalHelper", "dropHelperSecret"]
        #expect(log.record(timedOut, replacingLatest: true).contains("#1 (cleanupTimedOut)"))
        #expect(log.count == 1 && log.entries == [timedOut])
        #expect(log.entries[0].line(count: 1).contains("not done at exit: stopLocalHelper, dropHelperSecret"))
        // The helper was already stopping (the delegate had been reached): only that is pending.
        let second = QuitLastResort(at: at.addingTimeInterval(60), reason: .terminationDidNotFinish, elapsed: 12.2,
                                    pendingBefore: [.stopLocalHelper, .dropHelperSecret], holds: [], openSheets: 0)
        #expect(log.record(second).hasPrefix("last-resort quit #2 (terminationDidNotFinish) 12.2 s"))
        #expect(log.count == 2 && log.entries.count == 2)
        // The next launch says it once.
        #expect(log.takeUnreported()?.hasPrefix("last-resort quit #2") == true)
        #expect(log.takeUnreported() == nil)
        // If it becomes the usual case the count shows it; only the latest entries are kept.
        for _ in 0..<30 { log.record(second) }
        #expect(log.count == 32 && log.entries.count == QuitLastResortLog.kept)
    }

    @Test func anUploadInFlightAtQuitIsMarkedAndSaidOnceWhenTheProjectOpensNext() {
        let (defaults, remove) = Self.defaults()
        defer { remove() }
        let uploads = InterruptedUploads(defaults: defaults)
        #expect(InterruptedUploads.holdId(projectId: "p1") == "upload.p1")
        uploads.mark(holdIds: ["workspaceSettings.general", "packageExport"])
        #expect(uploads.projectIds.isEmpty, "only uploads are marked")
        uploads.mark(holdIds: ["upload.p1", "workspaceSettings.general", "upload.p2", "upload."])
        uploads.mark(holdIds: ["upload.p1"])
        #expect(uploads.projectIds == ["p1", "p2"])
        #expect(!uploads.take(projectId: "other"))
        #expect(uploads.take(projectId: "p1") && !uploads.take(projectId: "p1"))
        #expect(uploads.take(projectId: "p2") && uploads.projectIds.isEmpty)
        #expect(InterruptedUploads.message == L("quit.uploadInterrupted"))
    }

    /// The app's side, by the source (the app target has no unit tests): both ways out call the
    /// one function, and nothing exits before it.
    @Test @concurrent nonisolated func bothWaysOutRunTheSharedCleanupBeforeTheProcessEnds() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let quit = source("Support/QuitController.swift"), let app = source("SparkApp.swift"), let session = source("Projects/ProjectSession.swift"),
              let screen = source("Projects/ProjectScreen.swift") else { return }
        // The normal termination: the delegate runs the cleanup and answers when it is done.
        #expect(app.contains("await QuitController.cleanup.run()\n            sender.reply(toApplicationShouldTerminate: true)"))
        #expect(app.contains("func applicationWillTerminate("))
        // The last resort: logged first, then the same cleanup, then the exit.
        let lastResort = try #require(quit.range(of: "private static func finishWithoutAppKit("))
        let body = String(quit[lastResort.lowerBound...])
        let logged = try #require(body.range(of: "recordLastResort("))
        let cleaned = try #require(body.range(of: "await cleanup.run()"))
        let exited = try #require(body.range(of: "exit(0)", range: cleaned.upperBound..<body.endIndex))
        #expect(logged.lowerBound < cleaned.lowerBound && cleaned.lowerBound < exited.lowerBound)
        // Every `exit(` in the file is the last resort's own: after a record of what was pending.
        #expect(quit.components(separatedBy: "exit(0)").count - 1 == quit.components(separatedBy: "// exit: recorded").count - 1)
        #expect(quit.contains("Logger(subsystem: \"com.brattoo.flimmer\", category: \"quit\")") && quit.contains("log.fault("))
        // Uploads: the hold's id is the store's, and the project says it when it opens next.
        #expect(screen.contains("InterruptedUploads.holdId(projectId: project.id)"))
        #expect(session.contains("InterruptedUploads().take(projectId: project.id)") && session.contains("InterruptedUploads.message"))
    }

    /// The agent API's uploads (up to 2 GB each) were
    /// removed only in `applicationWillTerminate`, which the last resort's `exit(0)` never reaches.
    /// Now they are a step of the cleanup both ways out run, before the helper (whatever it takes).
    @Test(.temporaryFolders) @concurrent nonisolated func theAgentUploadsAreRemovedByTheCleanupBothWaysOutRun() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let quit = source("Support/QuitController.swift"), let app = source("SparkApp.swift") else { return }
        let step = try #require(quit.range(of: "removeTemporaryFiles: {"))
        let stepBody = String(quit[step.upperBound...].prefix(400))
        #expect(stepBody.contains("AgentUploads.shared.removeFilesNow()"))
        #expect(!app.contains("removeFilesNow()"), "not only in applicationWillTerminate: the cleanup does it")
        #expect(QuitCleanupStage.allCases.firstIndex(of: .removeTemporaryFiles)! < QuitCleanupStage.allCases.firstIndex(of: .stopLocalHelper)!)
        // And the files really go.
        let folder = TestTemp.folder("agent-uploads-at-quit")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("RIFF".utf8).write(to: folder.appendingPathComponent("u1.wav"))
        AgentUploads(directory: folder).removeFilesNow()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}
