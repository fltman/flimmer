import Foundation
import SparkKit

extension ProjectSession {
    /// The selected story's timeline as the timeline view lays it out when nothing is being
    /// dragged: what an agent's `timeline.seek` measures against, also while the view is not shown.
    var storyTimelineLayout: TimelineLayout {
        let storyId = store.scenes.first { $0.id == store.selectedSceneId }?.story.id ?? store.scenes.first?.story.id
        let scenes = store.scenes.filter { $0.story.id == storyId }
        let shots = scenes.flatMap { store.shots(in: $0.id) }
        let tracks = TimelineLayout.visibleClips(timelineAudio.tracks, sceneIds: Set(scenes.map(\.id)))
        return TimelineLayout(shots: shots, tracks: tracks, lanes: timelineAudio.lanes, expanded: [])
    }
}
