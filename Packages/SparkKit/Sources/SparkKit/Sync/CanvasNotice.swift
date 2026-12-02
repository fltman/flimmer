import Foundation

/// What the board says when something the user did could not be done in full: ⌫ left locked
/// nodes, or a note's text could not be saved because the board
/// became read-only, the node was locked or deleted while it was being
/// typed. Shown as a line on the board (`CanvasNoticeLine` in the app), never a dialog.
public struct CanvasNotice: Identifiable, Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// ⌫ or Radera left `count` locked nodes; `nothingDeleted`: they were all that was selected.
        case lockedNotDeleted(count: Int, nothingDeleted: Bool)
        /// The text of a note, frame or portal that could not be saved, and why.
        case textNotSaved(CanvasTextCommit)
    }

    public let id: UUID
    public let reason: Reason
    /// The text the user wrote that could not be saved: kept here until the line is closed, and
    /// offered for copying. Nil for a line that only says something.
    public let unsavedText: String?

    public init(_ reason: Reason, unsavedText: String? = nil, id: UUID = UUID()) {
        self.reason = reason
        self.unsavedText = unsavedText
        self.id = id
    }

    /// A line about text stays until it is closed: the text is in it.
    public var staysUntilClosed: Bool { unsavedText != nil }

    public var kind: StatusKind {
        switch reason {
        case .lockedNotDeleted: .info
        case .textNotSaved: .warning
        }
    }

    public var text: String {
        switch reason {
        case .lockedNotDeleted(let count, true): L("canvas.locked.notDeleted.all", count: count)
        case .lockedNotDeleted(let count, false): L("canvas.locked.notDeleted.some", count: count)
        case .textNotSaved(.readOnly): L("canvas.text.notSaved.readOnly")
        case .textNotSaved(.locked): L("canvas.text.notSaved.locked")
        case .textNotSaved(.gone): L("canvas.text.notSaved.gone")
        case .textNotSaved: ""
        }
    }
}

/// What a delete of some nodes does: the ones that go, and the locked ones that stay.
public struct CanvasDeletion: Equatable, Sendable {
    public var removable: Set<String>
    public var locked: Set<String>
    /// Nothing goes: everything asked for is locked (or unknown).
    public var removesNothing: Bool { removable.isEmpty }
}

/// What became of a note's text when its editor closed (`CanvasModel.commitText`).
public enum CanvasTextCommit: Equatable, Sendable {
    case saved, unchanged
    /// The board became read-only while the text was typed (a viewer now, offline, the project
    /// in the trash).
    case readOnly
    /// The node was locked meanwhile (by someone else).
    case locked
    /// The node was deleted meanwhile.
    case gone

    public var isSaved: Bool { self == .saved || self == .unchanged }
}

public extension CanvasModel {
    /// The one rule for deleting nodes, for ⌫, Redigera › Radera, the context menu and the
    /// agent: a locked node never goes. Ids that are not on the board are neither.
    func deletion(of ids: Set<String>) -> CanvasDeletion {
        var deletion = CanvasDeletion(removable: [], locked: [])
        for id in ids {
            guard let node = nodesByID[id] else { continue }
            if node.locked { deletion.locked.insert(id) } else { deletion.removable.insert(id) }
        }
        return deletion
    }

    /// Whether a delete of `ids` would remove anything (the menus' enabled state).
    func canDelete(_ ids: Set<String>) -> Bool { !isReadOnly && !deletion(of: ids).removesNothing }

    /// ⌫, Redigera › Radera and the context menu's Radera: removes what may go, as one step, and
    /// says what stayed (`notice`). Returns what happened, so that the view can sound the alert
    /// when nothing went.
    @discardableResult
    func deleteNodes(_ ids: Set<String>) -> CanvasDeletion {
        let deletion = deletion(of: ids)
        guard !isReadOnly else { return CanvasDeletion(removable: [], locked: deletion.locked) }
        remove(deletion.removable)
        if !deletion.locked.isEmpty {
            notice = CanvasNotice(.lockedNotDeleted(count: deletion.locked.count, nothingDeleted: deletion.removesNothing))
        }
        return deletion
    }

    /// Saves the text of a note, frame or portal when its editor closes. Text that cannot be
    /// saved is never dropped in silence: the board says why and keeps it to be copied
    /// (`notice`), whatever made it unsaveable while it was typed. `original`: the text when the
    /// editor opened; text the user did not change is never "not saved".
    @discardableResult
    func commitText(_ text: String, to id: String, key: String, original: String? = nil) -> CanvasTextCommit {
        let outcome: CanvasTextCommit
        if text == original {
            outcome = .unchanged
        } else if let node = nodesByID[id] {
            if node.data[key]?.stringValue == text { outcome = .unchanged }
            else if isReadOnly { outcome = .readOnly }
            else if node.locked { outcome = .locked }
            else {
                update(id, step: .editText) { $0.data[key] = .string(text) }
                outcome = nodesByID[id]?.data[key]?.stringValue == text ? .saved : .readOnly
            }
        } else {
            outcome = .gone
        }
        if !outcome.isSaved, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            notice = CanvasNotice(.textNotSaved(outcome), unsavedText: text)
        }
        return outcome
    }
}
