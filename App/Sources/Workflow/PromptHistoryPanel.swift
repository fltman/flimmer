import SwiftUI
import AppKit
import SparkKit

/// Prompt history as a side-panel tab: a narrow list to search, favourite and reuse
/// prompts while working. Ratings, filters per model and deleting stay in the full
/// `PromptHistorySheet` (Hantera prompthistorik och mallar…). Its texts are the sheet's (`promptHistory.…`).
struct PromptHistoryPanel: View {
    let session: ProjectSession
    /// Receives the prompt text to put in the prompt bar.
    let onReuse: (String) -> Void
    /// Opens the full prompt history sheet.
    let onManage: () -> Void

    @State private var tab = 0
    @State private var query = PromptHistoryQuery()
    @State private var entries: [PromptEntry] = []
    @State private var pagination: PromptHistoryPage.Pagination?
    @State private var templates: [PromptTemplate] = []
    @State private var message: String?
    @State private var loading = false
    @State private var reloadToken = 0

    /// Everything that restarts the (debounced) first page.
    private struct LoadKey: Hashable {
        let text: String, favorites: Bool, sort: PromptHistoryQuery.Sort, token: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // action: sheets.panelenSokSorteraUppdateraFler
                TextField(L("promptHistory.search"), text: $query.text).followsAccessibilityValue($query.text).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L("promptHistory.search"))
                    .accessibilityIdentifier("promptHistoryPanel.search")
                // action: sheets.panelenSokSorteraUppdateraFler
                Toggle(L("promptHistory.favoritesOnly"), systemImage: query.favoritesOnly ? "heart.fill" : "heart", isOn: $query.favoritesOnly)
                    .toggleStyle(.button).labelStyle(.iconOnly).help(L("promptHistory.favoritesOnly.help"))
                    .accessibilityIdentifier("promptHistoryPanel.favoritesOnly")
                Menu {
                    // action: sheets.panelenSokSorteraUppdateraFler
                    Picker(L("promptHistory.sort"), selection: $query.sort) {
                        ForEach(PromptHistoryQuery.Sort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    // action: chrome.valjFlik
                    Picker(L("promptHistory.show"), selection: $tab) {
                        Text(L("promptHistory.history")).tag(0)
                        Text(L("promptHistory.templates")).tag(1)
                    }
                    .pickerStyle(.inline)
                    Divider()
                    // action: sheets.panelenSokSorteraUppdateraFler
                    Button(L("promptHistory.refresh"), systemImage: "arrow.clockwise") { reloadToken += 1 }
                    // action: sheets.panelenHantera
                    Button(L("command.promptHistory"), systemImage: "text.badge.star") { onManage() }
                } label: {
                    Label(L("promptHistory.options"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                .help(L("promptHistory.options.help"))
                .accessibilityIdentifier("promptHistoryPanel.options")
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
            Divider()
            if tab == 0 { history } else { templateList }
            ToolMessage(text: message)
        }
        .task(id: LoadKey(text: query.text, favorites: query.favoritesOnly, sort: query.sort, token: reloadToken)) {
            try? await Task.sleep(for: .milliseconds(250)) // debounce typing
            guard !Task.isCancelled else { return }
            await load(reset: true)
        }
        .task { templates = (try? await session.api.promptTemplates(workspaceId: session.project.workspaceId)) ?? [] }
    }

    private var history: some View {
        List {
            ForEach(entries) { entry in row(entry) }
            if let p = pagination, p.page < p.totalPages {
                // action: sheets.panelenSokSorteraUppdateraFler
                Button(L("promptHistory.more", Localization.number(Double(p.total - entries.count)))) { Task { await load(reset: false) } }
                    .buttonStyle(.borderless).frame(maxWidth: .infinity)
                    .disabled(loading)
            }
        }
        .overlay {
            if entries.isEmpty, !loading {
                if query.text.isEmpty && !query.favoritesOnly {
                    ContentUnavailableView(L("promptHistory.empty.title"), systemImage: "text.magnifyingglass",
                                           description: Text(L("promptHistory.empty.text")))
                } else {
                    ContentUnavailableView(L("promptHistory.noHits.title"), systemImage: "text.magnifyingglass",
                                           description: Text(L("promptHistory.noHits.text")))
                }
            }
        }
    }

    private func row(_ e: PromptEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                MediaThumbnail(api: session.api, path: e.resultThumbnail ?? e.resultUrl, availability: session.missingMedia.availability(url: e.resultUrl) ?? session.missingMedia.availability(url: e.resultThumbnail), size: CGSize(width: 54, height: 36))
                Text(e.prompt).font(.callout).lineLimit(4)
            }
            HStack(spacing: 6) {
                Text(e.model).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                if let r = e.rating, r > 0 { Text(String(repeating: "★", count: r)).font(.caption) }
                Spacer(minLength: 4)
                // action: sheets.panelenFavorit
                Button(e.favorited ? L("promptHistory.unfavorite") : L("promptHistory.favorite"), systemImage: e.favorited ? "heart.fill" : "heart") {
                    Task { await toggleFavorite(e) }
                }
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                .foregroundStyle(e.favorited ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                .disabled(!session.canEdit)
                // action: sheets.panelenAteranvand
                Button(L("promptHistory.reuse")) { reuse(e) }
                    .controlSize(.small)
                    .help(L("promptHistory.reuse.help"))
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        // action: sheets.panelenAteranvand
        .simultaneousGesture(TapGesture(count: 2).onEnded { reuse(e) })
        .help(e.prompt)
        .contextMenu {
            // action: sheets.panelenAteranvand
            Button(L("promptHistory.reuse")) { reuse(e) }
            // action: sheets.panelenKopieraPrompt
            Button(L("promptHistory.copy")) { copy(e.prompt) }
        }
    }

    private var templateList: some View {
        List(templates) { t in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(t.name).font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                    // action: sheets.panelenAnvandMall
                    Button(L("promptHistory.use")) { onReuse(t.template) }
                        .controlSize(.small)
                        .help(L("promptHistory.use.help"))
                }
                Text(t.template).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                if let c = t.category { Text(c).font(.caption).foregroundStyle(.tertiary) }
            }
            .padding(.vertical, 3)
            // action: sheets.panelenKopieraMall
            .contextMenu { Button(L("promptHistory.copyTemplate")) { copy(t.template) } }
        }
        .overlay { if templates.isEmpty { ContentUnavailableView(L("promptHistory.noTemplates"), systemImage: "text.badge.star") } }
    }

    // MARK: Actions

    private func load(reset: Bool) async {
        loading = true; defer { loading = false }
        var q = query
        q.page = reset ? 1 : (pagination?.page ?? 0) + 1
        do {
            let page = try await session.api.promptHistory(workspaceId: session.project.workspaceId, q)
            entries = reset ? page.data : entries + page.data.filter { new in !entries.contains { $0.id == new.id } }
            pagination = page.pagination
            message = nil
        } catch { message = UserFacingError.message(for: error) }
    }

    private func reuse(_ e: PromptEntry) {
        onReuse(e.prompt)
        if session.canEdit { Task { try? await session.api.reusePrompt(e.id) } }
    }

    private func toggleFavorite(_ e: PromptEntry) async {
        do {
            let updated = try await session.api.toggleFavoritePrompt(e.id)
            if query.favoritesOnly, !updated.favorited {
                entries.removeAll { $0.id == e.id }
            } else if let i = entries.firstIndex(where: { $0.id == e.id }) {
                entries[i] = updated
            }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
