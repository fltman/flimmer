import SwiftUI
import SparkKit

/// The question before a project goes to the arbetsyta's trash: what goes with it, how long it
/// stays there, and that its share links are revoked and do not come back with a restore.
/// Built on the server's own count (`GET /api/projects/:id/delete-preview`); nothing can be
/// confirmed until that has been read.
struct ProjectTrashQuestionSheet: View {
    let project: Project
    let api: APIClient
    /// Called when the project is in the trash.
    let trashed: (TrashedProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preview: ProjectDeletePreview?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(ProjectTrashQuestion.title(project.name), systemImage: "trash")
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("projectTrash.title")
            if let preview {
                Text(ProjectTrashQuestion.contents(preview))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrash.contents")
                if let links = ProjectTrashQuestion.shareLinks(preview) {
                    StatusLabel(.warning, links)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("projectTrash.shareLinks")
                }
                Text(ProjectTrashQuestion.retention(preview))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrash.retention")
            } else if error == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("projectTrash.counting")).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("projectTrash.loading")
            }
            if let error {
                StatusLabel(.error, error)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrash.error")
            }
            HStack {
                Spacer()
                if working { ProgressView().controlSize(.small) }
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("projectTrash.cancel")
                // Never the default button: Return must not put a project in the trash.
                // action: sheets.laggProjektIPapperskorgen
                Button(ProjectTrashQuestion.confirm, role: .destructive, action: confirm)
                    .disabled(preview == nil || working)
                    .accessibilityIdentifier("projectTrash.confirm")
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            do { preview = try await api.projectDeletePreview(project.id) } catch {
                self.error = L("projectTrash.previewFailed", UserFacingError.message(for: error))
            }
        }
    }

    private func confirm() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let result = try await api.trashProject(project.id)
                trashed(result)
                dismiss()
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }
}

/// The arbetsyta's trash: the projects in it, who put each there and when, and ”Återställ”.
/// Nothing is emptied from the app.
struct WorkspaceTrashSheet: View {
    let workspace: Workspace
    let api: APIClient
    /// Called after a project came back, so the browser reads its list again.
    let restored: () -> Void
    @State private var projects: [TrashedProject] = []
    @State private var loading = true
    @State private var error: String?
    @State private var restoring: TrashedProject.ID?

    var body: some View {
        List {
            ForEach(projects) { project in row(project) }
        }
        .overlay {
            if loading {
                ProgressView()
            } else if projects.isEmpty, error == nil {
                ContentUnavailableView(L("workspaceTrash.empty"), systemImage: "trash",
                                       description: Text(L("workspaceTrash.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                ToolError(message: error)
                Text(ProjectTrashQuestion.trashFooter)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("workspaceTrash.footer")
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolSheet(L("workspaceTrash.title"), subtitle: L("workspaceTrash.subtitle", workspace.name), size: .small)
        .task { await load() }
    }

    private func row(_ project: TrashedProject) -> some View {
        HStack {
            Image(systemName: "film.stack").foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).lineLimit(1).truncationMode(.middle)
                Text(project.detail())
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .help(project.name)
            Spacer()
            // action: sheets.aterstallProjekt
            Button(L("common.restore")) { restore(project) }
                .disabled(restoring != nil)
                .help(L("workspaceTrash.restore.help"))
                .accessibilityLabel(L("workspaceTrash.restore.spoken", project.name))
                .accessibilityIdentifier("workspaceTrash.restore.\(project.id)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspaceTrash.row.\(project.id)")
    }

    private func load() async {
        defer { loading = false }
        do {
            projects = try await api.trashedProjects(workspaceId: workspace.id)
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func restore(_ project: TrashedProject) {
        restoring = project.id
        error = nil
        Task {
            do {
                try await api.restoreProject(project.id)
                restored()
            } catch { self.error = UserFacingError.message(for: error) }
            await load()
            restoring = nil
        }
    }
}
