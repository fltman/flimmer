import Foundation

/// A one-line field that saves on Return or when focus leaves, and gives back what was there on
/// Esc: on a Mac, Esc in a field cancels, as when renaming in the Finder.
///
/// `text` is what the field shows; `original` what is stored. Esc (`cancel`) puts the original
/// back, so the focus leaving afterwards saves nothing (`commitValue` is nil). A change from
/// the server is taken only while nobody types in the field (`follow`).
public struct FieldDraft: Equatable, Sendable {
    public var text: String
    public private(set) var original: String

    public init(original: String) {
        self.original = original
        text = original
    }

    /// The field reads differently from what is stored: Esc belongs to it first.
    public var isEditing: Bool { text != original }

    /// Esc: back to what is stored.
    public mutating func cancel() { text = original }

    /// What to save: the trimmed text, or nil when nothing changed.
    public var commitValue: String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value == original ? nil : value
    }

    /// The value was saved: it is the new original.
    public mutating func committed() {
        original = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The stored value changed (the server, another window): followed only when the field
    /// does not have focus, so what is being typed is never written over.
    public mutating func follow(_ stored: String, focused: Bool) {
        guard !focused else { return }
        original = stored
        text = stored
    }
}
