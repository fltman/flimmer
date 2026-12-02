import Foundation

/// What a picture's or a clip's menu offers for an app it can be edited in (Glimmer, Jämmer).
///
/// The hand-over is offered WHENEVER THE APP IS THERE, also while the thing is already linked:
/// "Redigera i Glimmer" then hands the SAME working copy over again (the series' shared rules: "Lämnas
/// samma fil över igen kommer det befintliga fönstret fram"). Flimmer cannot know that the other
/// app has quit or lost the document, so the way back in must always be in the menu. It was not:
/// a linked picture's menu had only "Sluta redigera i Glimmer", so after Glimmer was quit and
/// started again there was no "Redigera i Glimmer" for the picture (pass 4, 17 November 2026),
/// although `edit` has always re-opened an existing link's file.
public enum LinkedEditMenu {
    public enum Item: Sendable, Equatable {
        /// Open it in the app: a new link, or the existing link's working copy again.
        case edit
        /// End the link.
        case stop
    }

    public static func items(isLinked: Bool, isAvailable: Bool) -> [Item] {
        var items: [Item] = []
        if isAvailable { items.append(.edit) }
        if isLinked { items.append(.stop) }
        return items
    }
}
