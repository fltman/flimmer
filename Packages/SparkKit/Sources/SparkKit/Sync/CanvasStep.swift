import Foundation

/// What an undo step on the canvas is called: the Edit menu says "Ångra Flytta" / "Undo Move".
/// The names are the menu items' own words, so the menu and the step say the same thing.
public enum CanvasStep: Equatable, Sendable {
    /// The fallback for a change no other name fits (an agent's node update, a colour).
    case change
    case newNote, newText, newPortal, newFrame
    /// Something else added (a picture, a film, a sound): "Lägg till 3 objekt".
    case add(Int)
    case move, resize
    /// "Ta bort 2 objekt" (also `deleteNodes`).
    case delete(Int)
    case duplicate, group, ungroup, leaveGroup, lock, unlock
    case bringToFront, bringForward, sendBackward, sendToBack
    case editText
    case draw(CanvasModel.Tool)
    case arrange, snapToGrid, moveToCanvas, portalFromSelection
    /// A version of the whole board put back (`replaceAll`).
    case restoreVersion
    /// What a generation placed on the board.
    case newResult
    /// A step that also does something outside the canvas (`CanvasUndoHook.name`).
    case named(String)

    public var title: String {
        switch self {
        case .change: L("canvas.step.change")
        case .newNote: L("canvas.step.newNote")
        case .newText: L("canvas.step.newText")
        case .newPortal: L("canvas.step.newPortal")
        case .newFrame: L("canvas.step.newFrame")
        case .add(let n): L("canvas.step.add", count: n)
        case .move: L("canvas.step.move")
        case .resize: L("canvas.step.resize")
        case .delete(let n): L("canvas.step.delete", count: n)
        case .duplicate: L("canvas.step.duplicate")
        case .group: L("canvas.step.group")
        case .ungroup: L("canvas.step.ungroup")
        case .leaveGroup: L("canvas.step.leaveGroup")
        case .lock: L("canvas.step.lock")
        case .unlock: L("canvas.step.unlock")
        case .bringToFront: L("canvas.step.bringToFront")
        case .bringForward: L("canvas.step.bringForward")
        case .sendBackward: L("canvas.step.sendBackward")
        case .sendToBack: L("canvas.step.sendToBack")
        case .editText: L("canvas.step.editText")
        case .draw(let tool):
            switch tool {
            case .line: L("canvas.step.draw.line")
            case .arrow: L("canvas.step.draw.arrow")
            case .rectangle: L("canvas.step.draw.rectangle")
            case .ellipse: L("canvas.step.draw.ellipse")
            case .pen, .select, .pan: L("canvas.step.draw.pen")
            }
        case .arrange: L("canvas.step.arrange")
        case .snapToGrid: L("canvas.step.snapToGrid")
        case .moveToCanvas: L("canvas.step.moveToCanvas")
        case .portalFromSelection: L("canvas.step.portalFromSelection")
        case .restoreVersion: L("canvas.step.restoreVersion")
        case .newResult: L("canvas.step.newResult")
        case .named(let name): name
        }
    }

    /// The name for adding `nodes` (one note: "Ny lapp", three pictures: "Lägg till 3 objekt").
    public static func adding(_ nodes: [CanvasNode]) -> CanvasStep {
        guard nodes.count == 1, let node = nodes.first else { return .add(nodes.count) }
        switch node.type {
        case .stickyNote: return .newNote
        case .textLabel: return .newText
        case .wormhole: return .newPortal
        case .group: return .newFrame
        default: return .add(1)
        }
    }
}
