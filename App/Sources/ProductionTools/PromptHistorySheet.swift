import SwiftUI
import SparkKit

/// The workspace's prompt history (shared by everyone): search, favorites, ratings and
/// reuse. `onReuse` receives the prompt text, e.g. `{ session.prompt.offer($0, from: .history) }`.
struct PromptHistorySheet: View {
    let session: ProjectSession
    let onReuse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var query = PromptHistoryQuery()
    @State private var entries: [PromptEntry] = []
    @State private var pagination: PromptHistoryPage.Pagination?
    @State private var models: [String] = []
    @State private var templates: [PromptTemplate] = []
    @State private var message: String?
    @State private var loading = false
    @State private var toDelete: PromptEntry?
    @State private var confirmClear = false

    init(session: ProjectSession, onReuse: @escaping (String) -> Void) {
        self.session = session
        self.onReuse = onReuse
    }

    var body: some View {
        Group {
            if tab == 0 { history } else { templateList }
        }
        .toolSheet(L("promptHistory.title"), subtitle: L("promptHistory.subtitle"), size: .large) {
            // action: chrome.valjFlik
            Picker(L("promptHistory.show"), selection: $tab) {
                Text(L("promptHistory.history")).tag(0)
                Text(L("promptHistory.templates")).tag(1)
            }
            .sparkSegmented().labelsHidden().fixedSize()
        }
        .task(id: QueryKey(query)) {
            // Debounce typing.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await load(reset: true)
        }
        .task { templates = (try? await session.api.promptTemplates(workspaceId: session.project.workspaceId)) ?? [] }
        .confirmDelete($toDelete, title: { _ in L("promptHistory.delete.title") },
                       message: L("promptHistory.delete.message")) { e in
            Task { await delete(e) }
        }
        .confirmDestructive(L("promptHistory.clear.title"), isPresented: $confirmClear,
                            message: L("promptHistory.clear.message"),
                            actionTitle: L("promptHistory.clear.action")) {
            Task {
                do {
                    try await session.api.clearUnfavoritedPrompts(workspaceId: session.project.workspaceId)
                    await load(reset: true)
                } catch { message = UserFacingError.message(for: error) }
            }
        }
    }

    /// Everything except the page, so paging doesn't restart the debounce task.
    private struct QueryKey: Hashable {
        let text: String, model: String?, favorites: Bool, rating: Int?, sort: PromptHistoryQuery.Sort
        init(_ q: PromptHistoryQuery) { text = q.text; model = q.model; favorites = q.favoritesOnly; rating = q.minRating; sort = q.sort }
    }

    // MARK: History

    private var history: some View {
        VStack(spacing: 0) {
            // One row when there is room for it, two when the sheet is narrow: the row can never
            // be wider than the sheet (the sheet's own frame gives way too: `SqueezableFrame`).
            ViewThatFits(in: .horizontal) {
                HStack { searchField; filterControls }
                VStack(alignment: .leading, spacing: 6) {
                    searchField
                    HStack { filterControls; Spacer(minLength: 0) }
                }
            }
            .padding(10)
            List {
                // action: sheets.prompthistorikSokFiltreraVisaFler
                ForEach(entries) { entry in row(entry) }
                if let p = pagination, p.page < p.totalPages {
                    // action: sheets.prompthistorikSokFiltreraVisaFler
                    Button(L("promptHistory.more", Localization.number(Double(p.total - entries.count)))) { Task { await load(reset: false) } }
                        .buttonStyle(.borderless).frame(maxWidth: .infinity)
                        .disabled(loading)
                }
            }
            .overlay {
                if entries.isEmpty, !loading {
                    if query.text.isEmpty && !query.favoritesOnly && query.model == nil && query.minRating == nil {
                        ContentUnavailableView(L("promptHistory.empty.title"), systemImage: "text.badge.star",
                                               description: Text(L("promptHistory.empty.text")))
                    } else {
                        ContentUnavailableView(L("promptHistory.noHits.title"), systemImage: "text.magnifyingglass",
                                               description: Text(L("promptHistory.noHits.text")))
                    }
                }
            }
            ToolMessage(text: message)
        }
    }

    private var searchField: some View {
        // action: sheets.prompthistorikSokFiltreraVisaFler
        TextField(L("promptHistory.search"), text: $query.text, prompt: Text(L("promptHistory.search")))
            .followsAccessibilityValue($query.text)
            .textFieldStyle(.roundedBorder).frame(minWidth: 140, idealWidth: 220)
            .accessibilityIdentifier("promptHistory.search")
    }

    @ViewBuilder private var filterControls: some View {
        // action: sheets.prompthistorikSokFiltreraVisaFler
        Picker(L("promptBar.model"), selection: $query.model) {
            Text(L("promptHistory.allModels")).tag(String?.none)
            ForEach(models, id: \.self) { Text($0).tag(Optional($0)) }
        }
        // Bounded: as wide as the longest model name it made the row wider than the sheet.
        .labelsHidden().frame(minWidth: 110, idealWidth: 170, maxWidth: 200)
        .accessibilityIdentifier("promptHistory.model")
        // action: sheets.prompthistorikSokFiltreraVisaFler
        Picker(L("promptHistory.rating"), selection: $query.minRating) {
            Text(L("promptHistory.allRatings")).tag(Int?.none)
            ForEach(1...5, id: \.self) { Text(L("promptHistory.atLeast", String(repeating: "★", count: $0))).tag(Optional($0)) }
        }
        .labelsHidden().fixedSize()
        .accessibilityIdentifier("promptHistory.rating")
        // action: sheets.prompthistorikSokFiltreraVisaFler
        Picker(L("promptHistory.sort"), selection: $query.sort) {
            ForEach(PromptHistoryQuery.Sort.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        .accessibilityIdentifier("promptHistory.sort")
        // action: sheets.prompthistorikSokFiltreraVisaFler
        Toggle(L("promptHistory.favoritesOnly"), systemImage: query.favoritesOnly ? "heart.fill" : "heart", isOn: $query.favoritesOnly)
            .toggleStyle(.button).labelStyle(.iconOnly).help(L("promptHistory.favoritesOnly.help"))
            .accessibilityIdentifier("promptHistory.favoritesOnly")
        // action: sheets.prompthistorikRensaAlltSomInte
        Button(L("promptHistory.clear"), systemImage: "trash") { confirmClear = true }
            .labelStyle(.iconOnly)
            .help(L("promptHistory.clear.help"))
            .accessibilityIdentifier("promptHistory.clearUnfavorited")
    }

    private func row(_ e: PromptEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            MediaThumbnail(api: session.api, path: e.resultThumbnail ?? e.resultUrl, availability: session.missingMedia.availability(url: e.resultUrl) ?? session.missingMedia.availability(url: e.resultThumbnail), size: CGSize(width: 72, height: 48))
            VStack(alignment: .leading, spacing: 4) {
                Text(e.prompt).lineLimit(3).textSelection(.enabled)
                if let n = e.negativePrompt, !n.isEmpty {
                    Text(L("promptHistory.negative", n)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(e.model).font(.caption.monospaced())
                    if let d = e.dimensions { Text("\(Int(d.width))×\(Int(d.height))").font(.caption) }
                    Text(L("promptHistory.used", count: e.usageCount)).font(.caption)
                    Text(e.createdAt.formatted(.relative(presentation: .named))).font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                HStack {
                    // action: sheets.prompthistorikBetyg
                    StarRatingControl(rating: e.rating ?? 0, enabled: session.canEdit) { r in Task { await rate(e, r) } }
                    // action: sheets.prompthistorikFavorit
                    Button(e.favorited ? L("promptHistory.unfavorite") : L("promptHistory.favorite"), systemImage: e.favorited ? "heart.fill" : "heart") {
                        Task { await toggleFavorite(e) }
                    }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(e.favorited ? L("promptHistory.unfavorite") : L("promptHistory.favorite.help"))
                    .foregroundStyle(e.favorited ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                    .disabled(!session.canEdit)
                }
                HStack {
                    // action: sheets.prompthistorikAteranvand
                    Button(L("promptHistory.reuse")) { reuse(e) }
                        .help(L("promptHistory.reuse.help"))
                    // action: sheets.prompthistorikRadera
                    Button(L("promptHistory.delete"), systemImage: "trash", role: .destructive) { toDelete = e }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        .help(L("promptHistory.delete.help"))
                        .disabled(!session.canEdit)
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            // action: sheets.prompthistorikAteranvand
            Button(L("promptHistory.reuse")) { reuse(e) }
            // action: sheets.prompthistorikKopieraPrompt
            Button(L("promptHistory.copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(e.prompt, forType: .string)
            }
        }
    }

    // MARK: Templates

    private var templateList: some View {
        List(templates) { t in
            HStack {
                VStack(alignment: .leading) {
                    Text(t.name).font(.headline)
                    Text(t.template).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    if let c = t.category { Text(c).font(.caption).foregroundStyle(.tertiary) }
                }
                Spacer()
                // action: sheets.mallarAnvandMall
                Button(L("promptHistory.use")) { onReuse(t.template); dismiss() }
                    .help(L("promptHistory.use.help"))
            }
            .padding(.vertical, 4)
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
            for m in page.data.map(\.model) where !models.contains(m) { models.append(m) }
            models.sort()
            message = nil
        } catch { message = UserFacingError.message(for: error) }
    }

    private func replace(_ e: PromptEntry) {
        if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e }
    }

    private func reuse(_ e: PromptEntry) {
        onReuse(e.prompt)
        if session.canEdit { Task { try? await session.api.reusePrompt(e.id) } }
        dismiss()
    }

    private func rate(_ e: PromptEntry, _ r: Int) async {
        do { replace(try await session.api.ratePrompt(e.id, rating: r)) } catch { message = UserFacingError.message(for: error) }
    }

    private func toggleFavorite(_ e: PromptEntry) async {
        do {
            let updated = try await session.api.toggleFavoritePrompt(e.id)
            if query.favoritesOnly, !updated.favorited { entries.removeAll { $0.id == e.id } } else { replace(updated) }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func delete(_ e: PromptEntry) async {
        do { try await session.api.deletePrompt(e.id); entries.removeAll { $0.id == e.id } }
        catch { message = UserFacingError.message(for: error) }
    }
}
