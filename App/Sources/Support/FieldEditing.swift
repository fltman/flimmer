import SwiftUI

/// Esc goes to the field first. While a field with changed text has focus,
/// the inspector's hidden Esc button and a tool sheet's Klar give up the Esc key, so the field's
/// own Esc (`onExitCommand`) gives back what was there; the next Esc, with nothing changed in
/// the field, closes the panel or the sheet. Only one field has focus at a time in the whole
/// app, so this is one value; each field reports itself with an id of its own, so a field that
/// goes away never clears another's.
@MainActor
@Observable
final class FieldEditing {
    static let shared = FieldEditing()

    /// A field with changed text has focus.
    private(set) var active = false
    @ObservationIgnored private var owner: UUID?

    func set(_ editing: Bool, by id: UUID) {
        if editing {
            owner = id
            if !active { active = true }
        } else if owner == id {
            owner = nil
            active = false
        }
    }
}

extension View {
    /// Tells `FieldEditing` while this field has focus with changed text.
    func reportsFieldEditing(_ editing: Bool, id: UUID) -> some View {
        onChange(of: editing, initial: true) { _, now in FieldEditing.shared.set(now, by: id) }
            .onDisappear { FieldEditing.shared.set(false, by: id) }
    }
}
