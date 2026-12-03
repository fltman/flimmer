import SwiftUI
import SparkKit

/// A comment's text, or – while it is being edited – a field with Spara/Avbryt.
/// Only the author may edit (the server refuses anyone else), so callers pass `isEditing`
/// only for the user's own comments.
struct CommentBodyText: View {
    let comment: CommentEntry
    @Binding var editingId: String?
    var font: Font = .body
    let save: (String) async -> Bool
    @State private var draft = ""
    @State private var saving = false

    private var isEditing: Bool { editingId == comment.id }

    var body: some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 6) {
                TextField(L("comments.field"), text: $draft, axis: .vertical)
                    .followsAccessibilityValue($draft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .onSubmit(commit)
                    .accessibilityIdentifier("comment.editField")
                HStack {
                    Spacer()
                    if saving { ProgressView().controlSize(.small) }
                    // action: chrome.stangUtanAndring
                    Button(L("common.cancel")) { editingId = nil }
                        .accessibilityIdentifier("comment.editCancel")
                    // action: sheets.redigeraEgenKommentar
                    Button(L("common.save"), action: commit)
                        .sparkProminentButton()
                        .disabled(trimmed.isEmpty || trimmed == comment.content || saving)
                        .accessibilityIdentifier("comment.editSave")
                }
                .controlSize(.small)
            }
            .onAppear { draft = comment.content }
        } else {
            Text(comment.content).font(font).textSelection(.enabled)
        }
    }

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func commit() {
        guard !trimmed.isEmpty, trimmed != comment.content, !saving else { return }
        saving = true
        Task {
            if await save(trimmed) { editingId = nil }
            saving = false
        }
    }
}

/// The pencil shown next to the user's own comments.
struct EditCommentButton: View {
    let comment: CommentEntry
    @Binding var editingId: String?

    var body: some View {
        // action: sheets.redigeraEgenKommentar
        Button(L("commentEditing.edit"), systemImage: "pencil") { editingId = comment.id }
            .labelStyle(.iconOnlyHitTarget)
            .buttonStyle(.borderless)
            .help(L("commentEditing.edit.help"))
            .accessibilityIdentifier("comment.edit")
    }
}
