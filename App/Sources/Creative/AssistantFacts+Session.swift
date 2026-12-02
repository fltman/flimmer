import SparkKit

extension AssistantFacts {
    /// The facts the app has about the open project, for the Copilot, the AI writer and the
    /// dramaturg: the timeline of every scene in story order (as the timeline lays it out), the
    /// counts, the project's frame rate, the missing files once the server has said, and the open
    /// screenplay's pages and words (counted as the editor's status bar counts them).
    @MainActor
    static func of(_ session: ProjectSession, screenplay: ScreenplaySession? = nil) -> AssistantFacts {
        let store = session.store
        let pages = screenplay.map { Double(ScreenplayPagination.pageStarts(in: $0.blocks).count + 1) }
        let words = screenplay.map { ScreenplayPagination.wordCount(of: $0.blocks) }
        return make(shots: store.allShots, sceneName: store.sceneName, stories: store.stories.count, sceneCount: store.scenes.count,
                    rate: store.format.rate, missingFiles: session.missingMedia.wasRead ? session.missingMedia.files.count : nil,
                    screenplay: screenplay.map { _ in Screenplay(pages: pages, words: words) })
    }
}
