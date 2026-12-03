import SwiftUI
import SparkKit

/// Workspace asset search (⇧⌘F, or the last row of the ⌘K palette): text, type and tag
/// filters; add results to the canvas.
struct SearchSheet: View {
    let session: ProjectSession
    /// Text to start with, e.g. what was typed in the command palette.
    var initialText = ""
    var onPlaced: () -> Void = {}
    /// A word in a transcript was chosen: the project shows the timeline, which goes to it.
    var onJump: () -> Void = {}
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = AssetSearchQuery()
    @State private var hits: [SearchHit] = []
    @State private var total = 0
    @State private var tags: [TagCount] = []
    @State private var selection: Set<SearchHit.ID> = []
    @State private var loading = false
    @State private var newTag = ""
    @State private var totalPages = 1
    @State private var loadingMore = false
    @State private var useDates = false
    @State private var fromDate = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var toDate = Date.now
    /// The project's transcripts that say what is typed (`GET …/transcripts/search`, on the server).
    @State private var said: [TranscriptSearchResult] = []
    @FocusState private var focused: Bool

    /// The query as sent: the date range applies only while "Datum" is on.
    private var effectiveQuery: AssetSearchQuery {
        var q = query
        q.page = 1
        q.from = useDates ? min(fromDate, toDate) : nil
        q.to = useDates ? max(fromDate, toDate) : nil
        return q
    }

    /// Workspace tags that complete what is typed in the tag field.
    private var tagSuggestions: [String] {
        let t = newTag.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return [] }
        return tags.map(\.name).filter { $0.lowercased().hasPrefix(t) && $0.lowercased() != t }.prefix(5).map { $0 }
    }

    private var types: [(String?, String)] { [(nil, L("searchSheet.type.all")), ("image", L("assets.type.images")), ("video", L("assets.type.video")), ("reference", L("assets.type.references")), ("3d_model", L("searchSheet.type.model3d"))] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("searchSheet.search"), text: $query.text)
                    .followsAccessibilityValue($query.text)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                // action: sheets.sokTillgangarTextTypDatum
                Picker(L("common.type"), selection: $query.type) {
                    ForEach(types, id: \.1) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().fixedSize()
            }
            .padding(12)
            HStack(spacing: 8) {
                // action: sheets.sokTillgangarTextTypDatum
                Toggle(L("searchSheet.date"), isOn: $useDates)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("search.useDates")
                if useDates {
                    // action: sheets.sokTillgangarTextTypDatum
                    DatePicker(L("searchSheet.date.from"), selection: $fromDate, displayedComponents: .date)
                        .accessibilityIdentifier("search.dateFrom")
                    // action: sheets.sokTillgangarTextTypDatum
                    DatePicker(L("searchSheet.date.to"), selection: $toDate, displayedComponents: .date)
                        .accessibilityIdentifier("search.dateTo")
                }
                Spacer()
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(tags.prefix(30)) { tag in
                            let on = query.tags.contains(tag.name)
                            // action: sheets.sokTillgangarTextTypDatum
                            Button("#\(tag.name) \(tag.count)") {
                                if on { query.tags.removeAll { $0 == tag.name } } else { query.tags.append(tag.name) }
                            }
                            .buttonStyle(.bordered).tint(on ? Color.sparkAccent : nil).controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.bottom, 8)
            }
            if !said.isEmpty { transcriptHits }
            Divider()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(hits) { hit in cell(hit) }
                }
                .padding(16)
                if query.page < totalPages, !hits.isEmpty {
                    // action: sheets.sokTillgangarTextTypDatum
                    Button {
                        Task { await loadMore() }
                    } label: {
                        if loadingMore { ProgressView().controlSize(.small) } else { Text(L("searchSheet.loadMore", Localization.number(Double(hits.count)), Localization.number(Double(total)))) }
                    }
                    .disabled(loadingMore)
                    .padding(.bottom, 16)
                    .accessibilityIdentifier("search.loadMore")
                }
            }
            .overlay {
                if hits.isEmpty, !loading { ContentUnavailableView.search(text: query.text) }
                if loading { ProgressView() }
            }
            if !selection.isEmpty, session.canEdit {
                Divider()
                HStack {
                    Text(L("searchSheet.selected", count: selection.count)).foregroundStyle(.secondary)
                    TextField(L("searchSheet.tag"), text: $newTag, prompt: Text(L("searchSheet.tag.prompt")))
                        .followsAccessibilityValue($newTag)
                        .textFieldStyle(.roundedBorder).frame(width: 160)
                        .onSubmit { Task { await tagSelection() } }
                        .accessibilityIdentifier("search.newTag")
                    ForEach(tagSuggestions, id: \.self) { suggestion in
                        // action: sheets.taggaMarkerade
                        Button("#\(suggestion)") { newTag = suggestion }
                            .buttonStyle(.bordered).controlSize(.small)
                            .help(L("searchSheet.tag.suggestion.help"))
                    }
                    // action: sheets.taggaMarkerade
                    Button(L("searchSheet.tag.apply")) { Task { await tagSelection() } }
                        .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .toolSheetForm(L("searchSheet.title"), subtitle: L("searchSheet.hits", count: total), size: .medium) {
            // action: sheets.laggTillgangenPaCanvasen
            ToolSheetFormActions(confirmTitle: L("searchSheet.place"), isDisabled: selection.isEmpty || !session.canEdit) { place() }
        }
        .task(id: effectiveQuery) {
            try? await Task.sleep(for: .milliseconds(250)) // debounce typing
            await search()
        }
        .task(id: query.text) {
            try? await Task.sleep(for: .milliseconds(250))
            await searchTranscripts()
        }
        .task {
            if query.text.isEmpty, !initialText.isEmpty { query.text = initialText }
            focused = true
            tags = (try? await session.api.workspaceTags(workspaceId: session.project.workspaceId)) ?? []
        }
    }

    private func cell(_ hit: SearchHit) -> some View {
        let selected = selection.contains(hit.id)
        return VStack(alignment: .leading, spacing: 4) {
            // The image is an overlay of a fixed-height box so that scaledToFill can never
            // widen the cell and eat the grid's gutters.
            Color.secondary.opacity(0.12)
                .frame(height: 100).frame(maxWidth: .infinity)
                .overlay {
                    AsyncImage(url: app.api.resolveMediaURL(hit.thumbnailUrl ?? hit.url)) { $0.resizable().scaledToFill() }
                        placeholder: { Image(systemName: hit.type == "video" ? "film" : "photo").foregroundStyle(.secondary) }
                }
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.sparkAccent : .clear, lineWidth: 3))
            Text(hit.prompt ?? hit.name ?? "").font(.caption).lineLimit(2)
            if !hit.tags.isEmpty {
                Text(hit.tags.map { "#\($0)" }.joined(separator: " ")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(.rect)
        .contextMenu {
            if session.canEdit, !hit.tags.isEmpty {
                Section(L("searchSheet.tag.remove")) {
                    ForEach(hit.tags, id: \.self) { tag in
                        // action: sheets.taBortTagg
                        Button("#\(tag)", systemImage: "tag.slash") { Task { await removeTag(tag, from: hit) } }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hit.name ?? hit.prompt ?? L("searchSheet.asset.spoken"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        // action: sheets.laggTillgangenPaCanvasen
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                if selected { selection.remove(hit.id) } else { selection.insert(hit.id) }
            } else {
                selection = [hit.id]
            }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { selection = [hit.id]; place() })
    }

    /// What the project's clips and films say (their transcripts, searched on the server; no text
    /// goes to any service): one row per clip or film, its first hit; choosing it goes there on
    /// the timeline.
    private var transcriptHits: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("search.transcripts.title")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            // action: sheets.sokIDetSomSags
            ForEach(said) { result in
                if let target = result.target, let first = result.hits.first {
                    // action: sheets.hoppaTillStalletITidslinjen
                    Button {
                        session.timelineJump = .init(target: target, seconds: first.start)
                        onJump()
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: target.isClip ? "waveform" : "film").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(L("search.transcripts.hit", name(of: target), TimelineScreen.timecode(first.start)))
                            Spacer()
                            Text(L("search.transcripts.count", count: result.hits.count)).font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(L("search.transcripts.help"))
                    .accessibilityIdentifier("search.transcript.\(result.transcriptId)")
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.transcripts")
    }

    /// A clip by its name, a film by its shot's.
    private func name(of target: TranscriptTarget) -> String {
        switch target {
        case .clip(let id):
            return session.timelineAudio.tracks.first { $0.id == id }?.originalName ?? ""
        case .asset(let id):
            let shot = session.store.allShots.first { shot in
                ((shot.takes ?? []) + (shot.clips ?? []).flatMap { $0.takes ?? [] }).contains { $0.asset?.id == id }
            }
            return L("search.transcripts.film", shot?.name ?? "")
        }
    }

    private func searchTranscripts() async {
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, text.count <= 200, (try? await session.api.account())?.server?.transcripts == true else { said = []; return }
        said = (try? await session.api.searchTranscripts(projectId: session.project.id, query: text)) ?? []
    }

    private func search() async {
        loading = true; defer { loading = false }
        let q = effectiveQuery
        guard let page = try? await session.api.searchAssets(workspaceId: session.project.workspaceId, q) else { return }
        query.page = 1
        hits = page.data
        total = page.pagination.total
        totalPages = page.pagination.totalPages
        selection.formIntersection(Set(hits.map(\.id)))
    }

    /// The next page of the same search, appended (the server gives 40 at a time).
    private func loadMore() async {
        loadingMore = true; defer { loadingMore = false }
        var q = effectiveQuery
        q.page = query.page + 1
        guard let page = try? await session.api.searchAssets(workspaceId: session.project.workspaceId, q) else { return }
        let known = Set(hits.map(\.id))
        hits += page.data.filter { !known.contains($0.id) }
        query.page = q.page
        totalPages = page.pagination.totalPages
        total = page.pagination.total
    }

    private func removeTag(_ tag: String, from hit: SearchHit) async {
        guard let remaining = try? await session.api.removeTag(assetId: hit.id, tag) else { return }
        if let i = hits.firstIndex(where: { $0.id == hit.id }) { hits[i].tags = remaining }
        tags = (try? await session.api.workspaceTags(workspaceId: session.project.workspaceId)) ?? tags
    }

    private func tagSelection() async {
        let tag = newTag.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty else { return }
        for id in selection { _ = try? await session.api.addTags(assetId: id, [tag]) }
        newTag = ""
        tags = (try? await session.api.workspaceTags(workspaceId: session.project.workspaceId)) ?? tags
        await search()
    }

    private func place() {
        let chosen = hits.filter { selection.contains($0.id) && ($0.type == "image" || $0.type == "video" || $0.type == "reference") }
        guard !chosen.isEmpty, session.canEdit else { return }
        let c = session.canvas.visibleCenter
        var x = c.x - Double(chosen.count) * 160
        var ids: Set<String> = []
        for hit in chosen {
            let w = 300.0, h = 300.0 * Double(hit.metadata?["height"]?.doubleValue ?? 9) / Double(hit.metadata?["width"]?.doubleValue ?? 16)
            var data: [String: JSONValue] = ["url": .string(hit.url), "assetId": .string(hit.id)]
            if let p = hit.prompt { data["prompt"] = .string(p) }
            if let name = hit.name { data["filename"] = .string(name) }
            let node = CanvasNode(type: .image, x: x, y: c.y - h / 2, width: w, height: h, data: data)
            session.canvas.add(node)
            ids.insert(node.id)
            x += w + 20
        }
        session.canvas.selection = ids
        onPlaced()
        dismiss()
    }
}

/// Bell with unread badge; popover lists notifications.
struct NotificationsButton: View {
    let session: ProjectSession
    @State private var open = false

    var body: some View {
        // action: chrome.visaEllerDolj
        Button {
            open.toggle()
        } label: {
            Image(systemName: session.unreadNotifications > 0 ? "bell.badge" : "bell")
                .symbolRenderingMode(session.unreadNotifications > 0 ? .multicolor : .monochrome)
        }
        .accessibilityLabel(session.unreadNotifications > 0 ? L("inbox.spoken.unread", count: session.unreadNotifications) : L("inbox.title"))
        .help(session.unreadNotifications > 0 ? L("inbox.help.unread", count: session.unreadNotifications) : L("inbox.title"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L("inbox.title")).font(.headline)
                    Spacer()
                    // action: sheets.notiserMarkeraAllaLasta
                    Button(L("inbox.markAllRead")) { session.markAllRead() }
                        .disabled(session.unreadNotifications == 0).controlSize(.small)
                }
                .padding(10)
                Divider()
                if session.notifications.isEmpty {
                    ContentUnavailableView(L("inbox.empty"), systemImage: "bell.slash").frame(height: 160)
                } else {
                    List(session.notifications) { note in
                        HStack(alignment: .top) {
                            Image(systemName: note.icon).foregroundStyle(note.read ? Color.secondary : Color.sparkAccent).frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).fontWeight(note.read ? .regular : .semibold)
                                if let m = note.message, !m.isEmpty { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                                Text(note.createdAt, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .contentShape(.rect)
                        // action: sheets.notiserMarkeraEnLast
                        .onTapGesture { session.markRead(note) }
                    }
                    .frame(height: 320)
                }
            }
            .frame(width: 340)
        }
    }
}
