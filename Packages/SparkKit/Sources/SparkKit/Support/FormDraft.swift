import Foundation
import Observation

/// A form's value beside what is stored: it outlives a tab switch when it is
/// kept above the tabs, follows the server while nobody has changed it, and keeps what was
/// typed when the server's value is read again.
public struct FormDraft<Value: Equatable>: Equatable {
    public private(set) var saved: Value
    public var value: Value

    public init(saved: Value) {
        self.saved = saved
        value = saved
    }

    public var isDirty: Bool { value != saved }

    /// Släng / Återställ: back to what is stored.
    public mutating func revert() { value = saved }

    /// The server took `value`: it is what is stored now (what was typed since stays).
    public mutating func markSaved(_ value: Value) { saved = value }

    /// What is stored was read again: a clean form follows it, a changed one keeps what was typed.
    public mutating func adoptSaved(_ value: Value) {
        let clean = !isDirty
        saved = value
        if clean { self.value = value }
    }
}

extension FormDraft: Sendable where Value: Sendable {}

/// The answer to "Spara ändringarna?": Spara (the default: it costs nothing and destroys
/// nothing), Släng (destructive) or Avbryt (Esc).
public enum CloseAnswer: Sendable, Equatable { case save, discard, cancel }

/// A list whose selection leaves an edited thing (another radio play): with something unsaved
/// the change waits for the question, and Avbryt keeps both the selection and the draft.
public struct SelectionGuard<ID: Hashable>: Equatable {
    public private(set) var current: ID?
    /// What was asked for while the question is showing.
    public private(set) var pending: ID?
    /// The question is showing.
    public private(set) var asking = false

    public init(current: ID?) { self.current = current }

    /// True when the selection changed now; false when the question must come first.
    public mutating func request(_ id: ID?, dirty: Bool) -> Bool {
        guard id != current else { return true }
        if dirty {
            pending = id
            asking = true
            return false
        }
        current = id
        pending = nil
        asking = false
        return true
    }

    /// `.save` after the save went through, `.discard`, or `.cancel` (nothing moves).
    public mutating func resolve(_ answer: CloseAnswer) {
        if asking, answer != .cancel { current = pending }
        pending = nil
        asking = false
    }

    /// A selection the app makes itself (a new play was made, the selected one was deleted).
    public mutating func set(_ id: ID?) {
        current = id
        pending = nil
        asking = false
    }
}

/// The general pane's values in the workspace's settings.
public struct WorkspaceGeneralValues: Equatable, Sendable {
    public var name = "", image = "", video = "", chat = "", script = "", vision = "", continuity = "", lipsync = ""
    /// How lip sync uploads to fal. Only sent when the server says it has the setting.
    public var falAccess = FalUploadAccess.restricted

    public init(name: String = "", image: String = "", video: String = "", chat: String = "", script: String = "",
                vision: String = "", continuity: String = "", lipsync: String = "", falAccess: FalUploadAccess = .restricted) {
        self.name = name; self.image = image; self.video = video; self.chat = chat; self.script = script
        self.vision = vision; self.continuity = continuity; self.lipsync = lipsync; self.falAccess = falAccess
    }
}

/// A custom model being added (its key only in memory, with the sheet).
public struct CustomModelDraft: Equatable, Sendable {
    public var name = "", modelId = "", baseUrl = "", apiKey = ""
    public init() {}
    public var isEmpty: Bool { [name, modelId, baseUrl, apiKey].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    public var isComplete: Bool { !name.isEmpty && !modelId.isEmpty && URL(string: baseUrl)?.scheme != nil && !apiKey.isEmpty }
}

/// A line under a part of the settings: what a save did, or why it failed.
public struct SettingsNote: Equatable, Sendable {
    public var text: String
    public var failed: Bool
    public init(_ text: String, failed: Bool) { self.text = text; self.failed = failed }
}

/// What is unsaved in the workspace's settings, kept above the tabs: the
/// general values, pasted keys, a half-written custom model and a member's address outlive a
/// tab switch, and Klar and Esc ask Spara / Släng / Avbryt with the parts named. A pasted key
/// is only in memory, and goes with Släng and with the sheet.
@MainActor
@Observable
public final class WorkspaceSettingsDraft {
    public enum Part: String, CaseIterable, Sendable {
        case general, keys, custom, members
        public var title: String {
            switch self {
            case .general: L("wsDraft.part.general")
            case .keys: L("wsDraft.part.keys")
            case .custom: L("wsDraft.part.custom")
            case .members: L("wsDraft.part.members")
            }
        }
    }
    public enum Close: Sendable, Equatable { case close, ask }

    public var general = FormDraft(saved: WorkspaceGeneralValues())
    public var keys: [APIProvider: String] = [:]
    public var custom = CustomModelDraft()
    public var memberEmail = ""
    /// What a save did, by part ("general", "custom", "members", "key.<provider>").
    public var notes: [String: SettingsNote] = [:]

    public init() {}

    /// The parts with something unsaved, in the tabs' order.
    public var unsavedParts: [Part] {
        var parts: [Part] = []
        if general.isDirty { parts.append(.general) }
        if keys.values.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { parts.append(.keys) }
        if !custom.isEmpty { parts.append(.custom) }
        if !memberEmail.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(.members) }
        return parts
    }

    /// "Allmänt, API-nycklar och Egna modeller".
    public var unsavedList: String { Localization.list(unsavedParts.map(\.title)) }

    public var closeDecision: Close { unsavedParts.isEmpty ? .close : .ask }

    /// Släng: everything unsaved goes, also a pasted key.
    public func discardAll() {
        general.revert()
        keys = [:]
        custom = CustomModelDraft()
        memberEmail = ""
        notes = [:]
    }
}
