import SwiftUI
import SparkKit

/// Manus's band for what the script journal did: the text that
/// waited was sent (information, with Visa), or it waits on this Mac (a collision, a replaced
/// document, a screenplay gone, a viewer now, a change too large), with Exportera… so the text can
/// always be had as a file, and Visa… for the sheet where the user chooses: "Din
/// text och serverns" or "Manuset finns inte längre". OK closes the line; nothing is let go by it.
struct ScriptJournalBand: View {
    let session: ScreenplaySession
    let note: ScreenplaySession.JournalNotice
    let scriptName: String
    let scriptId: String
    let project: ProjectSession
    @State private var exportError: String?
    /// The sheet the user chooses in, while it is up.
    @State private var sheet: ScriptJournalSheet?

    /// Visa… is there when the line has a sheet and the text is held for the user's choice.
    static func offersSheet(_ note: ScreenplaySession.JournalNotice, held: ScriptJournalHeld?) -> Bool {
        note.sheet != nil && held != nil
    }

    var body: some View {
        HStack(spacing: 8) {
            StatusLabel(note.isInformation ? .info : .warning, note.text(deletedBy: session.deletedBy))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let exportError {
                StatusLabel(.error, exportError).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if Self.offersSheet(note, held: session.held) {
                // action: chrome.visaEllerDolj
                Button(L("scriptJournal.choose")) { openSheet() }
                    .help(L("scriptJournal.choose.help"))
                    .accessibilityIdentifier("scriptJournal.band.choose")
            }
            if !note.isInformation {
                // action: sheets.manusjournalenExportera
                Button(L("scriptJournal.export")) { export() }
                    .help(L("scriptJournal.export.help"))
                    .accessibilityIdentifier("scriptJournal.band.export")
            }
            // action: chrome.stangUtanAndring
            Button(L("common.ok")) { session.journalNotice = nil }
                .accessibilityIdentifier("scriptJournal.band.ok")
        }
        .padding(8)
        .background(note.isInformation ? StatusKind.info.bandBackground : StatusKind.warning.bandBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scriptJournal.band")
        .appSheet(item: $sheet) { model in ScriptJournalSheetView(model: model) }
    }

    /// The band's sheet for the open session's held text.
    private func openSheet() {
        guard session.held != nil else { return }
        sheet = ScriptJournalSheet(.session(session), scriptId: scriptId, scriptName: scriptName, projectId: project.project.id, api: project.api)
    }

    /// The text that waits ("Din text"), as Fountain, in a file the user picks; it stays on this Mac.
    private func export() {
        do {
            exportError = nil
            _ = try ScreenplayFileExport.export(session.unsentBlocks, title: scriptName, format: .fountain)
        } catch {
            exportError = UserFacingError.message(for: error)
        }
    }
}

/// The project window's lines after the replay of the script journals when it opened (plan 5.1):
/// "3 stycken text i manuset ”Filmen” som inte hann sparas förra gången har skickats." with Visa,
/// or that the text waits. In the window's notice area, closed with OK.
struct ScriptJournalProjectNotice: View {
    let session: ProjectSession
    let show: (String) -> Void
    @State private var sheet: ScriptJournalSheet?

    static func isShown(_ session: ProjectSession) -> Bool { !session.scriptJournalLines.isEmpty }

    var body: some View {
        if Self.isShown(session) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(session.scriptJournalLines) { line in
                    HStack(spacing: 8) {
                        StatusLabel(line.isInformation ? .info : .warning, line.text ?? "")
                            .fixedSize(horizontal: false, vertical: true)
                        if line.outcome != .scriptGone {
                            // action: chrome.visaEllerDolj
                            Button(L("scriptJournal.show")) { show(line.scriptId) }
                                .accessibilityIdentifier("scriptJournal.notice.show")
                        } else if waiting(line) != nil {
                            // The screenplay is gone: its sheet, Spara som nytt manus….
                            // action: chrome.visaEllerDolj
                            Button(L("scriptJournal.choose")) { openSheet(line) }
                                .help(L("scriptJournal.choose.help"))
                                .accessibilityIdentifier("scriptJournal.notice.choose")
                        }
                        if line.offersExport {
                            // action: sheets.manusjournalenExportera
                            Button(L("scriptJournal.export")) { _ = try? ScreenplayFileExport.export(line.blocks, title: line.scriptName, format: .fountain) }
                                .help(L("scriptJournal.export.help"))
                                .accessibilityIdentifier("scriptJournal.notice.export")
                        }
                        // action: chrome.stangUtanAndring
                        Button(L("common.ok")) { session.scriptJournalLines.removeAll { $0.id == line.id } }
                            .accessibilityIdentifier("scriptJournal.notice.ok")
                    }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("scriptJournal.notice")
            .appSheet(item: $sheet, onDismiss: { session.pruneScriptJournalLines() }) { model in ScriptJournalSheetView(model: model) }
        }
    }

    /// The held text of a line's screenplay (on disk, or in the open editor).
    private func waiting(_ line: ScriptJournalProjectLine) -> ScriptJournalWaiting? {
        guard let owner = session.scriptOwner else { return nil }
        return ScriptJournalWaiting.find(scriptId: line.scriptId, owner: owner, open: session.openScreenplay, journals: .shared)
    }

    private func openSheet(_ line: ScriptJournalProjectLine) {
        guard let waiting = waiting(line) else { return }
        sheet = ScriptJournalSheet(waiting, scriptId: line.scriptId, scriptName: line.scriptName, projectId: session.project.id, api: session.api)
    }
}

/// The sheet of a `ScriptJournalSheet`: "Din text och serverns" or "Manuset finns
/// inte längre", by its kind.
struct ScriptJournalSheetView: View {
    let model: ScriptJournalSheet

    var body: some View {
        switch model.kind {
        case .yourTextAndTheServers: ScriptJournalConflictSheet(model: model)
        case .scriptGone: ScriptJournalGoneSheet(model: model)
        }
    }
}

/// "Din text och serverns" (plan 6.4): this Mac's text beside the server's, per place where they
/// collide, with Behåll min and Behåll serverns for each; for a replaced document the whole texts.
/// Spara min text som gren… (the suggested choice for a replaced document; the branch is read back
/// before the text goes), Lägg in min text igen and Släng min text (after its own question) for a
/// replaced document, Exportera…, and Senare (Esc), which leaves everything on this Mac. No
/// default button: Return chooses nothing.
struct ScriptJournalConflictSheet: View {
    @Bindable var model: ScriptJournalSheet
    @Environment(\.dismiss) private var dismiss
    @State private var exported: String?
    @State private var exportError: String?
    @State private var confirmDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("scriptJournal.sheet.title"), systemImage: "arrow.triangle.2.circlepath")
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(model.isReplaced ? L("scriptJournal.sheet.replaced.message", model.scriptName)
                                  : L("scriptJournal.sheet.conflict.message", count: model.conflicts.count, model.scriptName))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scriptJournal.sheet.message")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.isReplaced {
                        ScriptJournalSides(mine: model.mine, theirs: model.theirs)
                    } else {
                        ForEach(model.conflicts.indices, id: \.self) { i in
                            place(model.conflicts[i])
                            Divider()
                        }
                    }
                }
            }
            .frame(maxHeight: 360)
            HStack(spacing: 8) {
                TextField(L("scriptJournal.sheet.branchName"), text: $model.name)
                    .followsAccessibilityValue($model.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("scriptJournal.sheet.branchName")
                // action: sheets.manustextSparaSomGren
                Button(L("scriptJournal.sheet.saveAsBranch")) { choose(.saveAsBranch) }
                    .help(L("scriptJournal.sheet.saveAsBranch.help"))
                    .accessibilityIdentifier("scriptJournal.sheet.saveAsBranch")
                if model.suggested == .saveAsBranch {
                    Text(L("scriptJournal.sheet.suggested")).font(.callout).foregroundStyle(.secondary)
                }
            }
            if model.offers.contains(.putMineBack) {
                HStack(spacing: 8) {
                    // action: sheets.manustextLaggInMinTextIgen
                    Button(L("scriptJournal.sheet.putMineBack")) { choose(.putMineBack) }
                        .help(L("scriptJournal.sheet.putMineBack.help"))
                        .accessibilityIdentifier("scriptJournal.sheet.putMineBack")
                    // action: sheets.manustextSlangMinText
                    Button(L("scriptJournal.sheet.discard"), role: .destructive) { confirmDiscard = true }
                        .accessibilityIdentifier("scriptJournal.sheet.discard")
                }
            }
            ScriptJournalSheetStatus(failure: model.failure, exported: exported, exportError: exportError)
            HStack {
                // action: sheets.manusjournalenExportera
                Button(L("scriptJournal.export")) { (exported, exportError) = ScriptJournalSheetExport.run(model) }
                    .help(L("scriptJournal.export.help"))
                    .accessibilityIdentifier("scriptJournal.sheet.export")
                Spacer()
                if model.working { ProgressView().controlSize(.small) }
                // Esc: nothing chosen, the text stays on this Mac.
                // action: chrome.stangUtanAndring
                Button(L("scriptJournal.sheet.later"), role: .cancel) { choose(.later) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("scriptJournal.sheet.later")
            }
        }
        .disabled(model.working)
        .padding(20)
        .frame(width: 640)
        .onChange(of: model.isFinished) { _, finished in if finished { dismiss() } }
        .confirmationDialog(L("scriptJournal.sheet.discard.title"), isPresented: $confirmDiscard) {
            // action: sheets.manustextSlangMinText
            Button(L("scriptJournal.sheet.discard.confirm"), role: .destructive) { choose(.discardMine) }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("scriptJournal.sheet.discard.message"))
        }
    }

    /// One place: its scene heading, the two sides, and the two choices for it.
    private func place(_ conflict: ScriptJournalConflict) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(conflict.heading.isEmpty ? L("scriptJournal.sheet.noHeading") : conflict.heading)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            ScriptJournalSides(mine: conflict.mine, theirs: conflict.theirs)
            if model.offers.contains(.keepMine(conflict)) {
                HStack {
                    Spacer()
                    // action: sheets.manustextBehallServerns
                    Button(L("scriptJournal.sheet.keepTheirs"), role: .destructive) { choose(.keepTheirs(conflict)) }
                        .accessibilityIdentifier("scriptJournal.sheet.keepTheirs")
                    // action: sheets.manustextBehallMin
                    Button(L("scriptJournal.sheet.keepMine")) { choose(.keepMine(conflict)) }
                        .accessibilityIdentifier("scriptJournal.sheet.keepMine")
                }
            }
        }
    }

    private func choose(_ choice: ScriptJournalSheet.Choice) {
        Task { await model.choose(choice) }
    }
}

/// "Manuset finns inte längre" (plan 5.5): the screenplay is gone from the server and the project
/// is still there. Spara som nytt manus… (read back before the text goes; the suggested choice),
/// Exportera…, Avbryt (Esc: the text stays on this Mac). No default button.
struct ScriptJournalGoneSheet: View {
    @Bindable var model: ScriptJournalSheet
    @Environment(\.dismiss) private var dismiss
    @State private var exported: String?
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("scriptJournal.gone.title"), systemImage: "doc.badge.ellipsis")
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(L("scriptJournal.gone.message", model.scriptName))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scriptJournal.gone.message")
            TextField(L("scriptJournal.gone.name"), text: $model.name)
                .followsAccessibilityValue($model.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("scriptJournal.gone.name")
            ScriptJournalSheetStatus(failure: model.failure, exported: exported, exportError: exportError)
            HStack {
                // action: sheets.manusjournalenExportera
                Button(L("scriptJournal.export")) { (exported, exportError) = ScriptJournalSheetExport.run(model) }
                    .help(L("scriptJournal.export.help"))
                    .accessibilityIdentifier("scriptJournal.gone.export")
                Spacer()
                if model.working { ProgressView().controlSize(.small) }
                // Esc: nothing chosen, the text stays on this Mac.
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) { choose(.later) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("scriptJournal.gone.cancel")
                // action: sheets.manusetBorttagetSparaSomNyttManus
                Button(L("scriptJournal.gone.saveAsNew")) { choose(.saveAsNewScript) }
                    .help(L("scriptJournal.gone.saveAsNew.help"))
                    .accessibilityIdentifier("scriptJournal.gone.saveAsNew")
            }
        }
        .disabled(model.working)
        .padding(20)
        .frame(width: 520)
        .onChange(of: model.isFinished) { _, finished in if finished { dismiss() } }
    }

    private func choose(_ choice: ScriptJournalSheet.Choice) {
        Task { await model.choose(choice) }
    }
}

/// "Din text" beside "På servern", each as its lines.
private struct ScriptJournalSides: View {
    let mine: [ScreenplayBlock]
    let theirs: [ScreenplayBlock]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            side(L("scriptJournal.sheet.yours"), mine)
            side(L("scriptJournal.sheet.theirs"), theirs)
        }
    }

    private func side(_ title: String, _ blocks: [ScreenplayBlock]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Text(blocks.isEmpty ? L("scriptJournal.sheet.none") : blocks.map(\.text).joined(separator: "\n"))
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What the last choice or export said.
private struct ScriptJournalSheetStatus: View {
    let failure: (any Error)?
    let exported: String?
    let exportError: String?

    var body: some View {
        if let failure {
            StatusLabel(.error, UserFacingError.message(for: failure)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scriptJournal.sheet.error")
        }
        if let exportError {
            StatusLabel(.error, exportError).fixedSize(horizontal: false, vertical: true)
        }
        if let exported {
            StatusLabel(.success, L("scriptJournal.sheet.exported", exported)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scriptJournal.sheet.exported")
        }
    }
}

/// Exportera… in the sheets: "Din text" as Fountain, in a file the user picks; it takes nothing away.
enum ScriptJournalSheetExport {
    @MainActor static func run(_ model: ScriptJournalSheet) -> (exported: String?, error: String?) {
        do {
            let url = try ScreenplayFileExport.export(model.mine, title: model.scriptName, format: .fountain)
            return (url?.lastPathComponent, nil)
        } catch {
            return (nil, UserFacingError.message(for: error))
        }
    }
}
