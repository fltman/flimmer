import SwiftUI
import SparkKit

/// Comments on passages of the script, beside it in the inspector: the web's comments are
/// listed with the passage they are on (click to find it in the text), and can be answered.
///
/// The native bridge carries plain text, so a comment written here is tied to its passage by
/// the quoted text only – it gets no highlight, and the web (which lists only comments that
/// have a highlight) does not show it. Replies are stored like the web's and show there too.
struct ScriptCommentsPanel: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    let cursor: ScreenplayEditorCursor
    let author: String
    let canEdit: Bool

    @State private var comments: [ScriptComment] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var newText = ""
    @State private var quoted = ""
    @State private var replies: [String: String] = [:]
    @State private var deleting: ScriptComment?
    @State private var busy = false

    private var threads: [ScriptCommentThread] { ScriptCommentThread.threads(from: comments) }

    var body: some View {
        VStack(spacing: 0) {
            composer.padding(10)
            Divider()
            List {
                ForEach(threads) { thread in
                    threadView(thread).padding(.vertical, 4)
                }
            }
            .overlay {
                if loaded, comments.isEmpty {
                    ContentUnavailableView(L("scriptComments.empty.title"), systemImage: "text.bubble",
                                           description: Text(L("scriptComments.empty.text")))
                } else if !loaded {
                    ProgressView()
                }
            }
            ToolError(message: error).padding(error == nil ? 0 : 6)
        }
        .task { await load() }
        .onChange(of: cursor.selection) { captureSelection() }
        .confirmDelete($deleting, title: { ConfirmText.delete(String($0.text.prefix(40)), fallback: L("confirm.delete.thing.comment")) },
                       message: L("scriptComments.delete.message")) { comment in
            Task { await delete(comment) }
        }
    }

    // MARK: Writing

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if quoted.isEmpty {
                Text(L("scriptComments.selectPassage"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("scriptComments.quoted", quoted)).font(.caption).italic().lineLimit(2).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom) {
                TextField(L("comments.field"), text: $newText, prompt: Text(L("scriptComments.placeholder")), axis: .vertical)
                    .followsAccessibilityValue($newText)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L("scriptComments.new.spoken"))
                    .accessibilityIdentifier("screenplay.comments.newText")
                // action: script.nyKommentarPaEttCiterat
                Button(L("common.add")) { Task { await add() } }
                    .disabled(!canEdit || busy || quoted.isEmpty || newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("screenplay.comments.add")
            }
            Text(L("scriptComments.note"))
                .font(.caption2).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func captureSelection() {
        let text = cursor.selectedBlocks().map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { quoted = String(text.prefix(500)) }
    }

    // MARK: A thread

    @ViewBuilder private func threadView(_ thread: ScriptCommentThread) -> some View {
        let location = thread.location(in: session.blocks)
        VStack(alignment: .leading, spacing: 6) {
            // action: script.visaStalletITexten
            Button {
                if let location { cursor.reveal(block: location.block, range: location.range) }
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    Rectangle().fill(Color.sparkAccent).frame(width: 2)
                    Text(thread.root.quotedText.isEmpty ? L("scriptComments.noQuote") : thread.root.quotedText)
                        .font(.caption).italic().lineLimit(3).multilineTextAlignment(.leading)
                        .foregroundStyle(location == nil ? .tertiary : .secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
            .disabled(location == nil)
            .help(location == nil ? L("scriptComments.passageGone") : L("scriptComments.showPassage"))
            .accessibilityIdentifier("screenplay.comments.passage")

            entry(thread.root)
            ForEach(thread.replies) { reply in
                entry(reply).padding(.leading, 14)
            }
            HStack {
                TextField(L("comments.reply"), text: Binding(get: { replies[thread.id] ?? "" }, set: { replies[thread.id] = $0 }),
                          prompt: Text(L("comments.reply.placeholder")))
                    .followsAccessibilityValue(Binding(get: { replies[thread.id] ?? "" }, set: { replies[thread.id] = $0 }))
                    .textFieldStyle(.roundedBorder).font(.callout)
                    .accessibilityLabel(L("scriptComments.reply.spoken"))
                    .onSubmit { Task { await reply(to: thread) } }
                    .accessibilityIdentifier("screenplay.comments.reply")
                // action: script.svaraITrad
                Button(L("comments.reply")) { Task { await reply(to: thread) } }
                    .disabled(!canEdit || busy || (replies[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.leading, 14)
        }
    }

    private func entry(_ comment: ScriptComment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(comment.author).font(.caption.bold())
                Text(comment.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                // A web comment's highlight stays in the text; deleting it here would leave the
                // highlight without its comment, so only replies and this app's comments can go.
                if canEdit, comment.isNative || comment.parentId != nil {
                    // action: script.raderaKommentarEllerSvar
                    Button(L("common.delete"), systemImage: "trash") { deleting = comment }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        .help(L("common.delete"))
                        .accessibilityIdentifier("screenplay.comments.delete")
                }
            }
            Text(comment.text.isEmpty ? L("scriptComments.emptyText") : comment.text).font(.callout).textSelection(.enabled)
                .foregroundStyle(comment.text.isEmpty ? .secondary : .primary)
        }
    }

    // MARK: Server

    private func load() async {
        do {
            comments = try await api.scriptComments(scriptId: scriptId)
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
        loaded = true
    }

    private func add() async {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !quoted.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let comment = try await api.saveScriptComment(scriptId: scriptId, text: text, quotedText: quoted, author: author)
            comments.append(comment)
            newText = ""
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func reply(to thread: ScriptCommentThread) async {
        let text = (replies[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let reply = try await api.saveScriptComment(scriptId: scriptId, text: text, quotedText: "", author: author,
                                                        parentId: thread.id)
            comments.append(reply)
            replies[thread.id] = ""
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func delete(_ comment: ScriptComment) async {
        do {
            try await api.deleteScriptComment(scriptId: scriptId, commentId: comment.id)
            comments.removeAll { $0.id == comment.id || $0.parentId == comment.id }
            error = nil
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}
