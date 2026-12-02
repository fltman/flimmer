import SwiftUI
import SparkKit

/// The project's trash: stories, and the scenes and shots that were deleted on their own.
/// ”Återställ” brings one back in its place, a story with its scenes and shots and a scene
/// with its shots. Nothing here is removed automatically.
struct ProjectTrashSheet: View {
    let session: ProjectSession
    @State private var trash = ProjectTrash()
    @State private var loading = true
    @State private var unsupported = false
    @State private var error: String?
    @State private var restoring: ProjectStore.TrashItem?

    var body: some View {
        List {
            if !trash.stories.isEmpty {
                Section(L("trashSheet.section.stories")) {
                    // action: shotInspector.lasaPapperskorgen
                    ForEach(trash.stories) { story in
                        row(.story(story.id), icon: "book", name: story.name, detail: story.contents, deletedAt: story.deletedAt, blocked: nil)
                    }
                }
            }
            if !trash.scenes.isEmpty {
                Section(L("trashSheet.section.scenes")) {
                    ForEach(trash.scenes) { scene in
                        row(.scene(scene.id), icon: "film", name: scene.name, detail: scene.contents, deletedAt: scene.deletedAt, blocked: scene.blocked)
                    }
                }
            }
            if !trash.shots.isEmpty {
                Section(L("trashSheet.section.shots")) {
                    ForEach(trash.shots) { shot in
                        row(.shot(shot.id), icon: "camera", name: shot.name, detail: shot.contents, deletedAt: shot.deletedAt, blocked: shot.blocked)
                    }
                }
            }
        }
        .overlay {
            if loading {
                ProgressView()
            } else if unsupported {
                ContentUnavailableView(L("trashSheet.unsupported"), systemImage: "trash.slash",
                                       description: Text(L("trashSheet.unsupported.text")))
            } else if trash.isEmpty {
                ContentUnavailableView(L("trashSheet.empty"), systemImage: "trash",
                                       description: Text(L("trashSheet.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                ToolError(message: error)
                // How long the oldest item has been here: the server's owner empties the trash by age.
                if let oldest = trash.oldestLine() {
                    Text(oldest).font(.caption.weight(.semibold)).accessibilityIdentifier("projectTrash.oldest")
                }
                Text(L("trashSheet.note"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolSheet(L("trashSheet.title"), subtitle: session.project.name, size: .small)
        .task { await load() }
    }

    private func row(_ item: ProjectStore.TrashItem, icon: String, name: String, detail: String, deletedAt: Date, blocked: String?) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(L("trashSheet.row.detail", detail, deletedAt.formatted(date: .abbreviated, time: .shortened)))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let blocked { Text(blocked).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            // action: shotInspector.aterstallaBerattelseScenEllerShot
            Button(L("common.restore")) { restore(item) }
                .disabled(!session.canEdit || blocked != nil || restoring != nil)
                .help(blocked ?? (session.canEdit ? L("trashSheet.restore.help") : L("trashSheet.readOnly")))
                .accessibilityLabel(L("trashSheet.restore.named", name))
                .accessibilityIdentifier("projectTrash.restore.\(Self.identifier(item))")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectTrash.row.\(Self.identifier(item))")
    }

    /// "story.<id>", "scene.<id>", "shot.<id>": what a script presses a row's button by.
    static func identifier(_ item: ProjectStore.TrashItem) -> String {
        switch item {
        case .story(let id): "story.\(id)"
        case .scene(let id): "scene.\(id)"
        case .shot(let id): "shot.\(id)"
        }
    }

    private func load() async {
        defer { loading = false }
        do {
            // action: shotInspector.lasaPapperskorgen
            trash = try await session.api.projectTrash(projectId: session.project.id)
            unsupported = false
        } catch APIError.server(404, _, _) {
            unsupported = true
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func restore(_ item: ProjectStore.TrashItem) {
        restoring = item
        error = nil
        Task {
            // One undo step (⌘Z puts it back in the trash); the timeline's audio follows
            // (ProjectSession sets the editor's `onChange`).
            do { try await session.structureTrash.restore(item, undoManager: session.undo.shots) } catch {
                self.error = UserFacingError.message(for: error)
            }
            await load()
            restoring = nil
        }
    }
}
