import SwiftUI
import SparkKit

/// Syncs the script's scene headings to a story's scenes: first a preview of what would be
/// created, updated, unlinked and moved, then the change on confirmation (free, no AI).
struct SceneSyncSheet: View {
    let session: ProjectSession
    let blocks: [ScreenplayBlock]
    /// The story the script belongs to, if any; preselected.
    let scriptStoryId: String?
    @Environment(\.dismiss) private var dismiss
    @State private var storyId: String?
    @State private var preview: SceneSyncPreview?
    @State private var result: SceneSyncResult?
    @State private var busy = false
    @State private var error: String?

    private var headings: [SceneHeadingSync] { SceneHeadingSync.headings(in: blocks) }
    private var stories: [Story] { session.store.stories }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if headings.isEmpty {
                ContentUnavailableView(L("sceneSync.noHeadings.title"), systemImage: "text.page",
                                       description: Text(L("sceneSync.noHeadings.text")))
            } else {
                if stories.isEmpty {
                    Text(L("sceneSync.noStory"))
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    // action: script.synkaScenrubrikerTillScenerMed
                    Picker(L("screenplay.story"), selection: $storyId) {
                        ForEach(stories) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .accessibilityIdentifier("screenplay.sync.story")
                }
                if let result {
                    Label(L("sceneSync.done", Localization.list([L("sceneSync.done.created", count: result.created),
                                                             L("sceneSync.done.updated", count: result.updated),
                                                             L("sceneSync.done.unlinked", count: result.unlinked)])),
                          systemImage: "checkmark.circle")
                } else if let preview {
                    if preview.isEmpty {
                        Text(L("sceneSync.upToDate")).foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                group(L("sceneSync.group.create"), preview.toCreate, icon: "plus.circle")
                                group(L("sceneSync.group.update"), preview.toUpdate, icon: "arrow.triangle.2.circlepath")
                                group(L("sceneSync.group.unlink"), preview.toUnlink, icon: "link.badge.plus")
                                group(L("sceneSync.group.reorder"), preview.toReorder, icon: "arrow.down.to.line")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 120, maxHeight: 320)
                    }
                } else if busy {
                    ProgressView().frame(maxWidth: .infinity)
                }
                Text(L("sceneSync.note"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ToolError(message: error)
        }
        .padding(16)
        .toolSheetForm(L("sceneSync.title"), subtitle: L("sceneSync.headings", count: headings.count), size: .medium) {
            if result != nil {
                // action: chrome.stangUtanAndring
                Button(L("common.done")) { dismiss() }.sparkDefaultAction()
            } else {
                // action: script.synkaScenrubrikerTillScenerMed
                ToolSheetFormActions(confirmTitle: L("sceneSync.sync"),
                                     isDisabled: headings.isEmpty || preview == nil || preview?.isEmpty == true || !session.canEdit,
                                     isWorking: busy) {
                    Task { await apply() }
                }
            }
        }
        .onAppear {
            storyId = stories.first(where: { $0.id == scriptStoryId })?.id ?? stories.first?.id
        }
        .task(id: storyId) { await loadPreview() }
    }

    private func group(_ title: String, _ names: [String], icon: String) -> some View {
        Group {
            if !names.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Label(L("sceneSync.group.count", title, Localization.number(Double(names.count))), systemImage: icon).font(.callout.bold())
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.callout).foregroundStyle(.secondary).padding(.leading, 22)
                    }
                }
            }
        }
    }

    private func loadPreview() async {
        guard !headings.isEmpty else { return }
        busy = true
        defer { busy = false }
        preview = nil
        do {
            preview = try await session.api.previewSceneSync(projectId: session.project.id, headings: headings, storyId: storyId)
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func apply() async {
        busy = true
        defer { busy = false }
        do {
            result = try await session.api.syncScenes(projectId: session.project.id, headings: headings, storyId: storyId)
            error = nil
            await session.store.load()
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}
