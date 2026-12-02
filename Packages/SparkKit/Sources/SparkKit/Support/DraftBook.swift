import Foundation
import Observation

/// Where a draft belongs: the field it was written in, by what it is about (a shot's thread,
/// a script's writer), not by the view that shows it.
public enum DraftTarget: Hashable, Sendable, Codable {
    case teamChat, copilot, newPin
    case scriptWriter(scriptId: String), rewriteChat(scriptId: String), rewriteInstruction(scriptId: String)
    /// A new comment in a shot's, an image's or a scene's thread.
    case comment(targetType: String, targetId: String)
    /// A reply in a thread (also in a pin).
    case reply(commentId: String)
}

/// The id a draft is sent with, and the text it was made for (the Copilot's
/// `clientTurnId`). The same text sent again gets the same id, also after a restart; another text
/// gets a new one.
public struct DraftTurn: Codable, Sendable, Equatable {
    public var id: String
    public var text: String
    public init(id: String, text: String) { self.id = id; self.text = text }
}

/// A draft as the file has it (`DraftBook.saved`).
public struct SavedDraft: Codable, Sendable, Equatable {
    public var target: DraftTarget
    public var text: String
    /// The switch that belongs to it (the team chat's "send as alert"), if set.
    public var flag: Bool?
    /// The id it was last sent with, when that send has no answer yet. Nil in older files.
    public var turn: DraftTurn?
    public init(target: DraftTarget, text: String, flag: Bool? = nil, turn: DraftTurn? = nil) {
        self.target = target; self.text = text; self.flag = flag; self.turn = turn
    }
}

/// One send of a draft: what goes to the receiver, and the field as it was when it was sent.
public struct DraftSend: Sendable, Equatable {
    public let target: DraftTarget
    /// Trimmed: what is sent.
    public let text: String
    /// The field as it was when it was sent: it is emptied on success only if it still is this.
    let field: String
    let id: UUID
}

/// What is written in the project window's fields, per target: the team chat,
/// the Copilot, the screenplay writer and rewrite, comments, replies and a new pin. One per
/// project window (`ProjectSession.drafts`), so a draft outlives the view: a tab switch,
/// another shot, a popover that closes.
///
/// **The text stays in the field until the receiver has taken it** (Glimmer's
/// `if ai.ask(text) { text = "" }`). The field can be typed in while it is sent; a second
/// Return does nothing (`beginSend` is nil). When the receiver took it, the field is emptied
/// only if it still reads as it did when sent; text written meanwhile stays as it was. When it
/// failed, nothing is put back (nothing was taken out) and `error(for:)` says why.
///
/// Saved on this Mac per user, workspace and project, written once a
/// text has been quiet and when the window closes, and read again when the project opens. A
/// sent and confirmed draft goes from the file. No keys or secrets go in it (forms keep their
/// own drafts, which go with the sheet and are never written).
@MainActor
@Observable
public final class DraftBook {
    private var texts: [DraftTarget: String] = [:]
    private var sending: [DraftTarget: UUID] = [:]
    private var errors: [DraftTarget: String] = [:]
    /// The id a target's text was last sent with and has no answer for yet.
    private var turns: [DraftTarget: DraftTurn] = [:]
    /// A switch that belongs to a draft (the team chat's "send as alert").
    public var flags: [DraftTarget: Bool] = [:] { didSet { onChange?() } }
    /// Something written changed (the store writes it once it has been quiet).
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?
    /// How a failure is said (the app gives its `UserFacingError.message`).
    @ObservationIgnored public var describe: @MainActor (any Error) -> String = { $0.localizedDescription }

    public init() {}

    public subscript(target: DraftTarget) -> String {
        get { texts[target] ?? "" }
        set {
            guard texts[target] != (newValue.isEmpty ? nil : newValue) else { return }
            texts[target] = newValue.isEmpty ? nil : newValue
            onChange?()
        }
    }

    /// The draft of `target` is on its way: its button shows a spinner and takes no second press.
    public func isSending(_ target: DraftTarget) -> Bool { sending[target] != nil }

    /// Why the last send of `target` did not arrive (cleared by the next send).
    public func error(for target: DraftTarget) -> String? { errors[target] }

    /// Puts the reason away (the user closed it).
    public func clearError(_ target: DraftTarget) { errors[target] = nil }

    /// Nil when the field is empty or is already being sent: a second Return does nothing.
    public func beginSend(_ target: DraftTarget) -> DraftSend? {
        guard sending[target] == nil else { return nil }
        let field = self[target]
        let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let send = DraftSend(target: target, text: text, field: field, id: UUID())
        sending[target] = send.id
        errors[target] = nil
        return send
    }

    /// The id to send `text` of `target` with: the one it was sent with last time when the
    /// text is the same (a second send of the same turn runs nothing on the server), else a new
    /// one. Kept with the draft, also in its file, until the turn has its answer.
    public func turnId(for target: DraftTarget, text: String) -> String {
        if let turn = turns[target], turn.text == text { return turn.id }
        let turn = DraftTurn(id: UUID().uuidString.lowercased(), text: text)
        turns[target] = turn
        onChange?()
        return turn.id
    }

    /// The id the next send of `target` would reuse, if any.
    public func turn(for target: DraftTarget) -> DraftTurn? { turns[target] }

    /// The next send of `target` gets a new id (the server still holds the old one).
    public func forgetTurnId(_ target: DraftTarget) {
        guard turns.removeValue(forKey: target) != nil else { return }
        onChange?()
    }

    /// The receiver took it: the field is emptied if it reads as it did when sent. What was
    /// written meanwhile stays as it was.
    public func confirm(_ send: DraftSend) {
        guard sending[send.target] == send.id else { return }
        sending[send.target] = nil
        if turns.removeValue(forKey: send.target) != nil { onChange?() }
        if self[send.target] == send.field {
            self[send.target] = ""
            flags[send.target] = nil
        }
    }

    /// The receiver did not take it: the text stays (nothing was taken out of the field, so
    /// nothing is put back over what was written meanwhile), and the reason is kept.
    public func fail(_ send: DraftSend, error: any Error) {
        fail(send, message: describe(error))
    }

    public func fail(_ send: DraftSend, message: String) {
        guard sending[send.target] == send.id else { return }
        sending[send.target] = nil
        errors[send.target] = message
    }

    /// The whole round: sends the draft of `target` with `deliver` (which throws when the
    /// receiver did not take it). False when nothing was sent (empty, already on its way) or
    /// when it failed.
    @discardableResult
    public func send(_ target: DraftTarget, _ deliver: (String) async throws -> Void) async -> Bool {
        guard let send = beginSend(target) else { return false }
        do {
            try await deliver(send.text)
            confirm(send)
            return true
        } catch {
            fail(send, error: error)
            return false
        }
    }

    /// The same, for a receiver that answers true or false and says why itself.
    @discardableResult
    public func send(_ target: DraftTarget, delivered deliver: (String) async -> Bool) async -> Bool {
        guard let send = beginSend(target) else { return false }
        if await deliver(send.text) {
            confirm(send)
            return true
        }
        sending[target] = nil
        return false
    }

    public enum Dismissal: Equatable, Sendable { case closed, keptAsDraft }

    /// A popover that closes (a click outside): an empty draft simply closes, one with text is
    /// kept for later.
    public func dismiss(_ target: DraftTarget) -> Dismissal {
        self[target].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .closed : .keptAsDraft
    }

    /// Släng: the draft goes.
    public func discard(_ target: DraftTarget) {
        texts[target] = nil
        flags[target] = nil
        errors[target] = nil
        turns[target] = nil
        onChange?()
    }

    // MARK: On disk

    /// What is written, as it goes to the file: only drafts with more than space in them, in a
    /// fixed order.
    public var saved: [SavedDraft] {
        texts.compactMap { target, text in
            text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : SavedDraft(target: target, text: text, flag: flags[target], turn: turns[target])
        }
        .sorted { String(describing: $0.target) < String(describing: $1.target) }
    }

    /// The drafts read from the file when the project opens. A field already written in keeps
    /// its own text.
    public func restore(_ drafts: [SavedDraft]) {
        for draft in drafts where texts[draft.target] == nil {
            texts[draft.target] = draft.text
            if let flag = draft.flag { flags[draft.target] = flag }
            if let turn = draft.turn, turns[draft.target] == nil { turns[draft.target] = turn }
        }
    }

    /// Ta bort at sign-out: everything goes, also from the window that is open.
    public func removeAll() {
        texts = [:]
        flags = [:]
        errors = [:]
        turns = [:]
    }
}
