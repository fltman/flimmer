import Foundation
import Observation

/// What is typed in the Settings window and not saved yet: keys pasted for this Mac's own
/// providers, and the account's name. Only in memory: a key goes to the Keychain when it is
/// saved and nowhere else, and nothing here is ever written to a file or to the defaults. It
/// outlives a switch of tabs; the window asks before it closes with something
/// in it (`SettingsCloseGuard`).
@MainActor
@Observable
public final class SettingsDrafts {
    public enum Part: String, CaseIterable, Sendable {
        case keys, accountName
        public var title: String {
            switch self {
            case .keys: L("settings.unsaved.part.keys")
            case .accountName: L("settings.unsaved.part.name")
            }
        }
    }

    /// Keys pasted and not saved, by provider.
    public var localKeys: [LocalAIKeys.Provider: String] = [:]
    /// The account's name beside the one the server has.
    public var accountName = FormDraft(saved: "")

    public init() {}

    /// The keys that Spara would store: trimmed, the empty ones left out.
    public var keysToSave: [LocalAIKeys.Provider: String] {
        localKeys.compactMapValues { value in
            let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty ? nil : key
        }
    }

    /// The name that Spara would send: changed and not empty (an emptied field is no name to save).
    public var nameToSave: String? {
        let name = accountName.value.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == accountName.saved ? nil : name
    }

    /// The parts with something unsaved, in the tabs' order.
    public var unsavedParts: [Part] {
        var parts: [Part] = []
        if nameToSave != nil { parts.append(.accountName) }
        if !keysToSave.isEmpty { parts.append(.keys) }
        return parts
    }

    public var isDirty: Bool { !unsavedParts.isEmpty }

    /// "Namnet och nycklarna".
    public var unsavedList: String { Localization.list(unsavedParts.map(\.title)) }

    /// Släng: every pasted key and the typed name go.
    public func discardAll() {
        localKeys = [:]
        accountName.revert()
    }
}

/// What the Settings window checks before it closes (⌘W, the red button, Esc) and before Flimmer
/// quits: with something unsaved it asks "Spara ändringarna i inställningarna?" with Spara
/// (the default: it costs nothing and destroys nothing), Släng (destructive) and Avbryt (Esc).
/// `attempt` closes at once when nothing is unsaved.
@MainActor
@Observable
public final class SettingsCloseGuard {
    public static let shared = SettingsCloseGuard(drafts: SettingsDrafts())

    public static let defaultAnswer = CloseAnswer.save
    public static let escapeAnswer = CloseAnswer.cancel

    public let drafts: SettingsDrafts
    /// The question is showing.
    public var asking = false
    /// Saves what is unsaved as the forms' own Spara do (keys to the Keychain, the name to the
    /// server); true when all of it was saved. A failure is said in its form, and the window stays.
    @ObservationIgnored public var save: (@MainActor () async -> Bool)?
    @ObservationIgnored private var then: (@MainActor () -> Void)?

    public init(drafts: SettingsDrafts) { self.drafts = drafts }

    /// True when `close` ran now; false when the question comes first (it runs after Spara, once
    /// saved, or Släng; never after Avbryt).
    @discardableResult
    public func attempt(_ close: @escaping @MainActor () -> Void) -> Bool {
        guard drafts.isDirty else { close(); return true }
        then = close
        asking = true
        return false
    }

    public func answer(_ answer: CloseAnswer) async {
        asking = false
        let action = then
        then = nil
        switch answer {
        case .save:
            if await save?() ?? false { action?() }
        case .discard:
            drafts.discardAll()
            action?()
        case .cancel:
            break
        }
    }

    public var title: String { L("settings.unsaved.title") }
    public var message: String { L("settings.unsaved.message", drafts.unsavedList) }
}
