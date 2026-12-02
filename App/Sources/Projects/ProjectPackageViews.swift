import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SparkKit

// MARK: - Files opened from outside (a double-click in Finder)

/// The project packages Flimmer was asked to open (a double-click on a `.flimmerproject`, a
/// file dropped on the Dock icon). The project browser takes them one at a time and asks
/// first: nothing is imported before the user says yes.
@MainActor
@Observable
final class ProjectPackageInbox {
    static let shared = ProjectPackageInbox()
    private(set) var pending: [URL] = []

    func receive(_ urls: [URL]) {
        pending += urls.filter(ProjectPackage.isPackage).filter { url in !pending.contains(url) }
    }

    func take() -> URL? { pending.isEmpty ? nil : pending.removeFirst() }
}

extension UTType {
    /// The project package (project.yml declares it, exported).
    static var flimmerProject: UTType {
        UTType(ProjectPackage.typeIdentifier) ?? UTType(filenameExtension: ProjectPackage.fileExtension, conformingTo: .zip) ?? .zip
    }
}

/// A package the user picked, read, waiting for the question's answer.
struct ProjectPackageCandidate: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let summary: ProjectPackageSummary
}

// MARK: - The flow in the project browser

/// Arkiv › Exportera projekt… and Importera projekt…, the project list's "Exportera projekt…",
/// and a package opened from Finder: the panels, the question before an import, and one sheet
/// with the progress ("Avbryt") and the result. Attached to the project browser, so it is
/// there whether a project is open or not.
struct ProjectPackageFlow: ViewModifier {
    let nav: WorkflowNavigation
    let session: AppSession
    let workspace: Workspace?
    let canCreateProjects: Bool
    let reloadProjects: () async -> Void

    @State private var transfer = ProjectPackageTransfer()
    @State private var candidate: ProjectPackageCandidate?
    @State private var showing = false
    @State private var notice: String?
    private var inbox: ProjectPackageInbox { .shared }

    func body(content: Content) -> some View {
        content
            .onChange(of: nav.packageExportRequest?.id) {
                guard let project = nav.packageExportRequest else { return }
                nav.packageExportRequest = nil
                export(project)
            }
            .onChange(of: nav.packageImportRequest) {
                guard nav.packageImportRequest else { return }
                nav.packageImportRequest = false
                choose()
            }
            .onChange(of: inbox.pending, initial: true) { takeFromInbox() }
            .onChange(of: workspace?.id) { takeFromInbox() }
            .onChange(of: showing) { if !showing { takeFromInbox() } }
            .appSheet(isPresented: $showing, onDismiss: close) {
                Group {
                    if transfer.state == .idle, let candidate {
                        ProjectPackageQuestion(candidate: candidate, workspaceName: workspace?.name ?? "",
                                               start: { start(candidate) }, cancel: { showing = false })
                    } else {
                        ProjectPackageSheet(transfer: transfer, open: open, close: { showing = false })
                    }
                }
            }
            .alert(L("projectPackage.openFailed.title"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                // action: chrome.stangUtanAndring
                Button(L("common.close")) { notice = nil }
            } message: {
                Text(notice ?? "")
            }
    }

    private func close() {
        candidate = nil
        if !transfer.isRunning { transfer.dismiss() }
    }

    // MARK: Export

    private func export(_ project: Project) {
        guard !transfer.isRunning, project.myRole != .viewer else { return }
        // action: sheets.exporteraPaket
        let panel = NSSavePanel()
        panel.title = L("projectPackage.exportPanel.title")
        panel.message = L("projectPackage.exportPanel.message")
        panel.prompt = L("projectPackage.exportPanel.prompt")
        panel.nameFieldLabel = L("packageExportJob.panel.saveAs")
        panel.nameFieldStringValue = ProjectPackage.fileName(project: project.name)
        panel.allowedContentTypes = [.flimmerProject]
        panel.canCreateDirectories = true
        panel.identifier = NSUserInterfaceItemIdentifier("projectPackage.exportPanel")
        guard let destination = panel.chosenURL() else { return }
        candidate = nil
        transfer.onFinish = nil
        // The save panel has asked whether to replace a file that is there. The project's canvas
        // is saved first, and a refused node stops the export with the reason.
        transfer.export(api: session.api, projectId: project.id, to: destination, overwrite: true,
                        saveCanvasFirst: CanvasSaveBeforeExport.openWindows(of: project.id, owner: owner(project)))
        showing = true
    }

    /// The project's journal key, for the saves a closed window of it still has on their way.
    private func owner(_ project: Project) -> DraftOwner? {
        session.user.map { DraftOwner(userId: $0.id, workspaceId: project.workspaceId, projectId: project.id) }
    }

    // MARK: Import

    private func choose() {
        guard canCreateProjects else { notice = L("projectPackage.readerCannotImport"); return }
        // action: sheets.importeraPaket
        let panel = NSOpenPanel()
        panel.title = L("projectPackage.importPanel.title")
        panel.prompt = L("projectPackage.importPanel.prompt")
        panel.allowedContentTypes = [.flimmerProject]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.identifier = NSUserInterfaceItemIdentifier("projectPackage.importPanel")
        guard let url = panel.chosenURL() else { return }
        ask(url)
    }

    private func takeFromInbox() {
        guard !showing, !transfer.isRunning, workspace != nil, !inbox.pending.isEmpty else { return }
        guard canCreateProjects else {
            _ = inbox.take()
            notice = L("projectPackage.readerCannotImport")
            return
        }
        if let url = inbox.take() { ask(url) }
    }

    /// Reads the package's manifest and asks: what comes with it, its size, that nothing is
    /// written over. A file that is no package (or a newer one) is said at once.
    private func ask(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let summary = try ProjectPackageSummary.read(url)
            transfer.dismiss()
            candidate = ProjectPackageCandidate(url: url, summary: summary)
            showing = true
        } catch {
            notice = ProjectPackageText.readFailure(error)
        }
    }

    private func start(_ candidate: ProjectPackageCandidate) {
        guard let workspace else { return }
        transfer.onFinish = { state in
            if case .imported = state { Task { await reloadProjects() } }
        }
        transfer.importPackage(api: session.api, file: candidate.url, workspaceId: workspace.id, summary: candidate.summary,
                               local: session.api.isLocal)
    }

    private func open(_ projectId: String) {
        showing = false
        Task {
            await reloadProjects()
            nav.selection = projectId
        }
    }
}

extension View {
    func projectPackages(nav: WorkflowNavigation, session: AppSession, workspace: Workspace?, canCreateProjects: Bool,
                         reloadProjects: @escaping () async -> Void) -> some View {
        modifier(ProjectPackageFlow(nav: nav, session: session, workspace: workspace, canCreateProjects: canCreateProjects,
                                    reloadProjects: reloadProjects))
    }
}

// MARK: - The question before an import

struct ProjectPackageQuestion: View {
    let candidate: ProjectPackageCandidate
    let workspaceName: String
    let start: () -> Void
    let cancel: () -> Void

    var body: some View {
        let summary = candidate.summary
        VStack(alignment: .leading, spacing: 12) {
            Label(L("projectPackage.question.title", summary.name.isEmpty ? candidate.url.deletingPathExtension().lastPathComponent : summary.name),
                  systemImage: "square.and.arrow.down")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("projectPackage.question.title")
            Text(L("projectPackage.question.contents", ProjectPackageText.contents(summary.counts)))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projectPackage.question.contents")
            Text(L("projectPackage.question.size", ProjectPackageText.size(summary.fileSize)))
                .accessibilityIdentifier("projectPackage.question.size")
            Text(L("projectPackage.question.left"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projectPackage.question.left")
            StatusLabel(.info, L("projectPackage.question.new", workspaceName), prominent: false)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projectPackage.question.new")
            HStack {
                Spacer()
                // action: chrome.stangUtanAndring
                TitledButton(L("common.cancel"), key: .cancelAction, identifier: "projectPackage.question.cancel") { cancel() }
                // action: sheets.importeraPaket
                TitledButton(L("projectPackage.question.import"), kind: .prominent, key: .defaultAction,
                             identifier: "projectPackage.question.import") { start() }
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - Progress and result

struct ProjectPackageSheet: View {
    let transfer: ProjectPackageTransfer
    let open: (String) -> Void
    let close: () -> Void

    private var kind: ProjectPackageTransfer.Kind {
        switch transfer.state {
        case .running(let kind, _, _), .failed(let kind, _), .canceled(let kind): kind
        case .exported: .export
        case .imported: .import
        case .idle: .export
        }
    }

    private func stepText(_ kind: ProjectPackageTransfer.Kind, _ step: ProjectPackageTransfer.Step) -> String {
        switch step {
        case .starting: L("projectPackage.step.starting")
        case .working: kind == .export ? L("projectPackage.step.packing") : L("projectPackage.step.importing")
        case .downloading: L("projectPackage.step.downloading")
        case .uploading: L("projectPackage.step.uploading")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(kind == .export ? L("projectPackage.sheet.exportTitle") : L("projectPackage.sheet.importTitle"),
                  systemImage: kind == .export ? "square.and.arrow.up" : "square.and.arrow.down")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            switch transfer.state {
            case .idle:
                EmptyView()
            case .running(let kind, let step, _):
                let words = stepText(kind, step)
                ProgressView(value: transfer.overallFraction ?? 0) { Text(words) }
                    .accessibilityLabel(L("projectPackage.progress.spoken"))
                    .accessibilityValue(words)
                    .accessibilityIdentifier("projectPackage.progress")
                HStack {
                    Spacer()
                    // action: sheets.avbrytOverforingen
                    TitledButton(L("common.cancel"), key: .cancelAction, identifier: "projectPackage.cancel") { transfer.cancel() }
                }
            case .exported(let url, _):
                StatusLabel(.success, L("projectPackage.exported", url.lastPathComponent))
                    .accessibilityIdentifier("projectPackage.done")
                Text(L("projectPackage.exported.text"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let skipped = SkippedMedia.filesNote(transfer.skippedMedia) {
                    StatusLabel(.warning, skipped).font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("projectPackage.skipped")
                }
                HStack {
                    // activation: the user's press
                    // action: sheets.visaIFinder
                    TitledButton(L("packageExportJob.showInFinder"), identifier: "projectPackage.reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Spacer()
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.done"), key: .defaultAction, identifier: "projectPackage.close", dismisses: true) { close() }
                }
            case .imported(let projectId, let name, let ignored):
                StatusLabel(.success, L("projectPackage.imported", name))
                    .accessibilityIdentifier("projectPackage.done")
                if let ignored = ProjectPackageText.ignored(ignored) {
                    StatusLabel(.info, ignored, prominent: false)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("projectPackage.ignored")
                }
                HStack {
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.close"), key: .cancelAction, identifier: "projectPackage.close", dismisses: true) { close() }
                    Spacer()
                    // action: sheets.oppnaDetImporteradeProjektet
                    TitledButton(L("projectPackage.open"), kind: .prominent, key: .defaultAction, identifier: "projectPackage.open") { open(projectId) }
                }
            case .failed(_, let failure):
                StatusLabel(.error, failure.message)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectPackage.error")
                HStack {
                    Spacer()
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.close"), key: .defaultAction, identifier: "projectPackage.close", dismisses: true) { close() }
                }
            case .canceled:
                StatusLabel(.info, L("projectPackage.canceled"), prominent: false)
                    .accessibilityIdentifier("projectPackage.canceled")
                HStack {
                    Spacer()
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.close"), key: .defaultAction, identifier: "projectPackage.close", dismisses: true) { close() }
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(transfer.isRunning)
        .holdsQuit("projectPackage", L("projectPackage.quitHold"), when: transfer.isRunning)
    }
}
