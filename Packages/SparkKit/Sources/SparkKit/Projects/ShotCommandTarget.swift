import Foundation

/// Where the shot views' commands of the registry act (Ny shot; Ny scen…). The
/// menu bar, ⌘K, commands.run and the views' own buttons all ask here, so the scene of a button
/// ("Ny shot" under a scene of the storyboard) and the menu's selected scene are one rule.
@MainActor
public enum ShotCommandTarget {
    /// The scene a new shot goes in: the button's own, else the selected scene, else the first.
    /// Nil when the project has no scene (the caller makes the first, as the empty shot list did).
    public static func scene(_ requested: String?, in store: ProjectStore) -> String? {
        let scenes = store.scenes.map(\.id)
        if let requested, scenes.contains(requested) { return requested }
        if let selected = store.selectedSceneId, scenes.contains(selected) { return selected }
        return scenes.first
    }

    /// The story a new scene goes in: the menu section's own, else the selected scene's story,
    /// else the first. Nil when the project has no story (Ny scen… is off then: `noStory`).
    public static func story(_ requested: String?, in store: ProjectStore) -> Story? {
        let stories = store.stories
        if let requested, let story = stories.first(where: { $0.id == requested }) { return story }
        if let selected = store.selectedSceneId, let ref = store.scenes.first(where: { $0.id == selected }),
           let story = stories.first(where: { $0.id == ref.story.id }) { return story }
        return stories.first
    }
}
