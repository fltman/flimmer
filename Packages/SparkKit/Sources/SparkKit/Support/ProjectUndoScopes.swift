import Foundation

/// A project window's undo histories, one per document it shows: Canvas, Shots (the
/// storyboard, the shot list and the timeline show the same shots, so they share one),
/// Manus (the open script's own, `ScreenplaySession.undoManager`) and Produktion. The Edit
/// menu and ⌘Z act on the one in front (`current`), so ⌘Z never undoes something in a mode
/// that is not on screen, and the menu never names one step and undoes another.
///
/// A step goes to the history of the document it changes, wherever it was made: a note from
/// the Copilot to Canvas, a shot from the Copilot or the agent to Shots.
@MainActor
public final class ProjectUndoScopes {
    public enum Scope: String, Sendable, CaseIterable {
        case canvas, shots, screenplay, production
    }

    private let canvasModel: CanvasModel
    /// The canvas's history (`CanvasModel.undoManager`).
    public var canvas: UndoManager { canvasModel.undoManager }
    /// The shots' history: the storyboard's, the shot list's and the timeline's steps, the
    /// shots' trash, the sibling takes and the transcripts of the timeline's audio.
    public let shots = UndoManager()
    /// Produktion's history: the library's steps (`LibraryEditor`: the library is a side
    /// panel without a mode of its own, and this is the one mode's history that holds nothing
    /// else), so ⌘Z in another mode never undoes a library change.
    public let production = UndoManager()
    /// The open script's history, set by the screenplay view (nil: no script is open).
    public weak var screenplay: UndoManager?
    /// The mode in front.
    public var active: Scope = .canvas
    /// What the menu reads where nothing can be undone (read-only, no script open).
    private let empty = UndoManager()

    public init(canvas: CanvasModel) {
        canvasModel = canvas
    }

    /// The history of `scope`.
    public func manager(for scope: Scope) -> UndoManager {
        switch scope {
        case .canvas: canvas
        case .shots: shots
        case .screenplay: screenplay ?? empty
        case .production: production
        }
    }

    /// The history the Edit menu and ⌘Z act on: the one in front. While the project can only
    /// be looked at (a viewer, offline, in the trash) an empty one, so the menu is grey
    /// instead of promising what cannot be done.
    public var current: UndoManager? {
        canvasModel.isReadOnly ? empty : manager(for: active)
    }
}
