import SwiftUI
import Observation
import UniformTypeIdentifiers
import SparkKit

/// One export of the timeline as a Final Cut package (a zip with the FCPXML and its media),
/// from Arkiv › Exportera › Final Cut-paket…, the command palette or the timeline's export
/// menu. It asks where to save first, then downloads there; the project window shows the
/// progress and the result (`PackageExportSheet`). Lives on the project session, so the
/// export goes on when the view that started it goes away.
@MainActor
@Observable
final class PackageExportJob {
    private(set) var state: PackageExport.State = .idle
    /// Media files the server left out of the last package (`SkippedMedia`), said with the result.
    private(set) var skippedMedia = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Asks for a place to save, then exports the scenes on the timeline (`sceneIds`; all of
    /// the project when empty).
    /// `warning`: what the export cannot contain (shots whose file the server no longer has),
    /// said in the panel, before anything starts.
    func start(api: APIClient, project: Project, sceneIds: [String], warning: String? = nil, subtitles: (() async -> String?)? = nil) {
        guard !state.isExporting else { return }
        let panel = NSSavePanel()
        panel.title = L("packageExportJob.panel.title")
        panel.message = [L("packageExportJob.panel.message"), warning].compactMap { $0 }.joined(separator: "\n\n")
        panel.prompt = L("packageExportJob.panel.prompt")
        panel.nameFieldLabel = L("packageExportJob.panel.saveAs")
        panel.nameFieldStringValue = PackageExport.fileName(project: project.name)
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        guard let destination = panel.chosenURL() else { return }
        run(api: api, projectId: project.id, sceneIds: sceneIds, destination: destination, subtitles: subtitles)
    }

    /// The export itself (also what tests would drive: no panel).
    func run(api: APIClient, projectId: String, sceneIds: [String], destination: URL, subtitles: (() async -> String?)? = nil) {
        state = .exporting(fraction: nil, bytes: 0)
        skippedMedia = 0
        task = Task { [weak self] in
            do {
                // The story's subtitles, made here from its transcripts (nothing when there are none).
                let srt = await subtitles?()
                let skipped = try await api.exportFinalCutPackage(projectId: projectId, sceneIds: sceneIds.isEmpty ? nil : sceneIds, subtitles: srt,
                                                                  to: destination) { received, total in
                    Task { @MainActor in self?.report(received: received, total: total) }
                }
                self?.skippedMedia = skipped
                self?.state = .finished(destination)
            } catch {
                guard let self else { return }
                // L("common.cancel") already closed the sheet: a cancelled export is not an error to show.
                if error is CancellationError || Task.isCancelled { self.state = .idle } else {
                    self.state = .failed(PackageExport.message(for: error))
                }
            }
        }
    }

    private func report(received: Int64, total: Int64?) {
        guard case .exporting(_, let bytes) = state, received >= bytes else { return }
        state = .exporting(fraction: total.map { $0 > 0 ? min(1, Double(received) / Double($0)) : 0 }, bytes: received)
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    /// Closes the result (finished or failed).
    func dismiss() { if !state.isExporting { state = .idle } }

    var isShowing: Bool { state != .idle }
}

/// Progress, result and errors of a package export.
struct PackageExportSheet: View {
    let job: PackageExportJob
    let projectName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("packageExportJob.title"), systemImage: "shippingbox").font(.headline)
            switch job.state {
            case .idle:
                EmptyView()
            case .exporting(let fraction, _):
                Group {
                    if let fraction {
                        ProgressView(value: fraction) { Text(job.state.status ?? "") }
                    } else {
                        ProgressView { Text(job.state.status ?? "") }.progressViewStyle(.linear)
                    }
                }
                .accessibilityLabel(L("packageExportJob.exporting"))
                .accessibilityValue(job.state.status ?? "")
                .accessibilityIdentifier("packageExport.progress")
                Text(L("packageExportJob.contents", projectName))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    // action: timeline.avbrytPaketexporten
                    TitledButton(L("common.cancel"), key: .cancelAction, identifier: "packageExport.cancel") { job.cancel() }
                }
            case .finished(let url):
                StatusLabel(.success, job.state.status ?? "")
                    .accessibilityIdentifier("packageExport.done")
                Text(L("packageExportJob.done.text"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let skipped = SkippedMedia.filesNote(job.skippedMedia) {
                    StatusLabel(.warning, skipped).font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("packageExport.skipped")
                }
                HStack {
                    // activation: the user's press
                    // action: timeline.visaIFinder
                    TitledButton(L("packageExportJob.showInFinder"), identifier: "packageExport.reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Spacer()
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.done"), key: .defaultAction, identifier: "packageExport.close", dismisses: true) { job.dismiss() }
                }
            case .failed(let message):
                StatusLabel(.error, message)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("packageExport.error")
                HStack {
                    Spacer()
                    // action: chrome.stangUtanAndring
                    TitledButton(L("common.close"), key: .defaultAction, identifier: "packageExport.close", dismisses: true) { job.dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(job.state.isExporting)
        .holdsQuit("packageExport", L("packageExportJob.quitHold"), when: job.state.isExporting)
    }
}
