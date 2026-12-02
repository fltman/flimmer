import SwiftUI
import UniformTypeIdentifiers
import SparkKit

// What the canvas's journal on this Mac shows (SparkKit `CanvasJournal`):
// the conflict sheet when the project opens, the line above the project that opens it again and
// says what could not be sent or read, and, in the project list, what waits for a project the
// server no longer has.

/// "Canvasen ändrades på servern medan dina ändringar väntade": per object, or for all, Behåll
/// mina (sent; a node the server deleted is made again, as its row says) or Ta serverns (the
/// user's change goes). Nothing is chosen by itself; Avbryt (Esc) leaves the journal for the next
/// open. There is no default button: Return chooses nothing, never Ta serverns.
struct CanvasJournalConflictSheet: View {
    let replay: CanvasJournalReplay
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(CanvasJournalReplay.title, systemImage: "arrow.triangle.2.circlepath")
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(CanvasJournalReplay.message(count: replay.conflicts.count))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(replay.conflicts) { conflict in
                        row(conflict)
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 320)
            if let failure = replay.failureNotice {
                StatusLabel(.error, failure).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("canvasJournal.conflict.error")
            }
            HStack {
                // action: sheets.journalenTaServerns
                Button(CanvasJournalReplay.takeAllTitle, role: .destructive) {
                    replay.takeServers(Set(replay.conflicts.map(\.id)))
                }
                .accessibilityIdentifier("canvasJournal.conflict.takeAll")
                Spacer()
                if working { ProgressView().controlSize(.small) }
                // Esc: nothing chosen, the journal stays.
                // action: chrome.stangUtanAndring
                Button(CanvasJournalReplay.laterTitle, role: .cancel) { replay.later() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("canvasJournal.conflict.later")
                // action: sheets.journalenBehallMina
                Button(CanvasJournalReplay.keepAllTitle) { keep(Set(replay.conflicts.map(\.id))) }
                    .accessibilityIdentifier("canvasJournal.conflict.keepAll")
            }
            .disabled(working)
        }
        .padding(20)
        .frame(width: 560)
    }

    private func row(_ conflict: CanvasJournalReplay.Conflict) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if conflict.deletedOnServer { StatusSymbol(.warning) }
            VStack(alignment: .leading, spacing: 2) {
                Text(conflict.title).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(conflict.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            // action: sheets.journalenTaServerns
            Button(CanvasJournalReplay.takeServersTitle, role: .destructive) { replay.takeServers([conflict.id]) }
                .accessibilityIdentifier("canvasJournal.conflict.takeServers.\(conflict.id)")
            // action: sheets.journalenBehallMina
            Button(CanvasJournalReplay.keepMineTitle) { keep([conflict.id]) }
                .accessibilityIdentifier("canvasJournal.conflict.keepMine.\(conflict.id)")
        }
        .disabled(working)
    }

    private func keep(_ ids: Set<String>) {
        working = true
        Task {
            await replay.keepMine(ids)
            working = false
        }
    }
}

/// The line above the project when the server refused a canvas save because a node points at a
/// file this user cannot reach (SparkKit `CanvasMediaRefusal`): which node, that the
/// change is kept on this Mac, Välj noden (selects it on its canvas) and Stäng.
struct CanvasMediaRefusalNotice: View {
    let session: ProjectSession

    var body: some View {
        if let refusal = session.mediaRefusal {
            HStack(spacing: 8) {
                StatusLabel(.warning, refusal.message(nodeName: session.canvas.nodesByID[refusal.firstNodeId]?.spokenLabel))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                // action: canvasPanels.visaRelateradMarkeraCentreraGa
                Button(CanvasMediaRefusal.selectTitle) { refusal.select(in: session.canvas) }
                    .help(CanvasMediaRefusal.selectHelp)
                    .accessibilityIdentifier("canvas.mediaRefused.select")
                // action: chrome.stangUtanAndring
                Button(CanvasMediaRefusal.dismissTitle) { session.mediaRefusal = nil }
                    .accessibilityIdentifier("canvas.mediaRefused.dismiss")
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvas.mediaRefused")
        }
    }
}

/// The line above the project: the changes that wait for the user's choice (it opens the sheet
/// again), what could not be sent, and a journal that could not be read (moved aside, kept).
struct CanvasJournalNotice: View {
    let replay: CanvasJournalReplay?

    static func isShown(_ replay: CanvasJournalReplay?) -> Bool {
        guard let replay else { return false }
        return (!replay.conflicts.isEmpty && !replay.showsConflicts) || replay.failureNotice != nil || replay.unreadableNotice != nil
    }

    var body: some View {
        if let replay, Self.isShown(replay) {
            VStack(alignment: .leading, spacing: 4) {
                if !replay.conflicts.isEmpty, !replay.showsConflicts {
                    HStack(spacing: 8) {
                        StatusLabel(.warning, CanvasJournalReplay.waiting(count: replay.conflicts.count))
                            .fixedSize(horizontal: false, vertical: true)
                        // action: chrome.visaEllerDolj
                        Button(CanvasJournalReplay.showTitle) { replay.showAgain() }
                            .accessibilityIdentifier("canvasJournal.notice.show")
                    }
                }
                if let failure = replay.failureNotice {
                    StatusLabel(.error, failure).fixedSize(horizontal: false, vertical: true)
                }
                if let unreadable = replay.unreadableNotice {
                    StatusLabel(.warning, unreadable).fixedSize(horizontal: false, vertical: true)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvasJournal.notice")
        }
    }
}

/// In the project list: journals of projects the server no longer has for this user (deleted,
/// emptied from the trash, in the trash, or the user was removed). One line, and the sheet for
/// each project.
struct CanvasJournalRescueBanner: View {
    let orphans: [CanvasJournalOrphan]
    let show: (CanvasJournalOrphan) -> Void

    var body: some View {
        if let first = orphans.first {
            HStack(spacing: 8) {
                StatusLabel(.warning, CanvasJournalRescue.banner(count: orphans.count))
                    .fixedSize(horizontal: false, vertical: true)
                // action: chrome.visaEllerDolj
                Button(CanvasJournalRescue.showTitle) { show(first) }
                    .accessibilityIdentifier("canvasJournal.rescue.show")
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvasJournal.rescue.banner")
        }
    }
}

/// In the project list: the project the window did not open because it is on the other side
/// after a switch of mode (SparkKit `ProjectElsewhere`, block export B3). One line, and "Byt
/// tillbaka …" when the app knows that can work; without it, the line alone.
struct ProjectElsewhereBanner: View {
    let notice: ProjectElsewhere
    let switchBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            StatusLabel(.info, notice.message)
                .fixedSize(horizontal: false, vertical: true)
            if notice.offersSwitchBack {
                // action: sheets.projektlistanBytTillbaka
                Button(notice.switchBackTitle, action: switchBack)
                    .accessibilityIdentifier("browser.projectElsewhere.switchBack")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("browser.projectElsewhere")
    }
}

/// A project the server no longer has, with canvas changes waiting on this Mac: Spara som nytt
/// projekt (the whole canvas from the journal's base with the changes on top; the journal goes
/// once the new project's canvas has been read back), Exportera… (a file; it takes nothing away),
/// or Avbryt (Esc: the journal stays, for instance until the project is restored
/// from the trash). No default button.
struct CanvasJournalRescueSheet: View {
    let orphan: CanvasJournalOrphan
    /// The project's screenplay text waiting on this Mac: into the same new
    /// project, and beside the canvas's file when exported.
    var scripts: [ScriptJournalOrphan] = []
    let api: APIClient
    let userId: String?
    /// The project made; then the sheet closes.
    let finished: (Project) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?
    /// The project an earlier try made, whose save did not go through: the next try saves to it.
    @State private var made: Project?
    /// What the last export wrote (the changes stay on this Mac).
    @State private var exported: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(CanvasJournalRescue.title, systemImage: "externaldrive.badge.exclamationmark")
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !orphan.entries.isEmpty || scripts.isEmpty {
                Text(CanvasJournalRescue.message(orphan))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("canvasJournal.rescue.message")
            }
            ForEach(scripts, id: \.sessionId) { script in
                Text(ScriptJournalRescue.row(script))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("canvasJournal.rescue.script")
            }
            if let error {
                StatusLabel(.error, error).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("canvasJournal.rescue.error")
            }
            if let exported {
                StatusLabel(.success, CanvasJournalRescue.exported(exported)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("canvasJournal.rescue.exported")
            }
            HStack {
                // action: sheets.raddningExportera
                Button(CanvasJournalRescue.exportTitle) { export() }
                    .accessibilityIdentifier("canvasJournal.rescue.export")
                Spacer()
                if working { ProgressView().controlSize(.small) }
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("canvasJournal.rescue.cancel")
                // action: sheets.raddningSparaSomNyttProjekt
                Button(CanvasJournalRescue.saveAsNewTitle) { saveAsNew() }
                    .accessibilityIdentifier("canvasJournal.rescue.saveAsNew")
            }
            .disabled(working)
        }
        .padding(20)
        .frame(width: 520)
    }

    private func saveAsNew() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let project: Project
                if orphan.entries.isEmpty, orphan.base.isEmpty, !scripts.isEmpty {
                    // Only screenplay text waits: a new project for it alone.
                    if let made { project = made } else {
                        project = try await api.createProject(in: orphan.owner.workspaceId, name: CanvasJournalRescue.newName(for: orphan))
                        made = project
                    }
                } else {
                    project = try await CanvasJournalRescue.saveAsNewProject(orphan, api: api, journals: .shared, into: made) { made = $0 }
                }
                // The screenplays into the same project, each read back before its journal goes.
                try await ScriptJournalRescue.saveOrphans(scripts, into: project.id, api: api, journals: .shared)
                finished(project)
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }

    private func export() {
        guard let url = CanvasExportPanel.choose(ExportFileName.file(orphan.projectName, ext: "json", fallback: CanvasJournalRescue.exportFallbackName)) else { return }
        error = nil
        do {
            // The sheet stays: the changes are still here, for Spara som nytt projekt or later.
            exported = orphan.entries.isEmpty && orphan.base.isEmpty && !scripts.isEmpty
                ? url.lastPathComponent : try CanvasJournalRescue.export(orphan, to: url)
            // Each screenplay as Fountain beside it, read back too.
            for script in scripts {
                try ScriptJournalRescue.export(script.blocks, name: script.scriptName,
                                               to: url.deletingLastPathComponent().appendingPathComponent(ScriptJournalRescue.fileName(script.scriptName)))
            }
        } catch {
            exported = nil
            self.error = UserFacingError.message(for: error)
        }
    }
}

/// Where Exportera… and Exportera ändringarna… write the canvas's changes: a JSON file the user
/// picks. Nil: the panel was cancelled.
enum CanvasExportPanel {
    @MainActor static func choose(_ suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        return panel.chosenURL()
    }
}

extension ProjectCloseGuard {
    /// Exportera ändringarna… in the project's close question and the quit's: the
    /// app's save panel, and its errors in the user's words.
    func exportsThroughSavePanel() {
        chooseExportFile = { CanvasExportPanel.choose($0) }
        describe = { UserFacingError.message(for: $0) }
    }
}
