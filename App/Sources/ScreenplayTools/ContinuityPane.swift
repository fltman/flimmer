import SwiftUI
import SparkKit

/// Continuity: AI-found issues (resolve/ignore) and per-scene links to characters
/// (costume, makeup), locations (set dressing) and props (quantity) that the check reads.
struct ContinuityPane: View {
    enum Tab: Hashable { case issues, links }
    let session: ProjectSession
    @State private var tab: Tab = .issues

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker(L("continuity.show"), selection: $tab) {
                Text(L("continuity.tab.issues")).tag(Tab.issues)
                Text(L("continuity.tab.links")).tag(Tab.links)
            }
            .sparkSegmented().labelsHidden().fixedSize().padding(10)
            Divider()
            switch tab {
            case .issues: ContinuityIssuesView(session: session)
            case .links: SceneLinksView(session: session)
            }
        }
    }
}

// MARK: - Issues

struct ContinuityIssuesView: View {
    enum Filter: Hashable { case all, status(ContinuityIssue.Status) }
    let session: ProjectSession
    @State private var issues: [ContinuityIssue] = []
    @State private var filter: Filter = .status(.open)
    @State private var running = false
    @State private var paid = PaidActionPresenter()
    @State private var error: String?
    @State private var lastRun: String?

    private var shown: [ContinuityIssue] {
        switch filter {
        case .all: issues
        case .status(let s): issues.filter { $0.status == s }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // action: chrome.visaEllerDolj
                Picker(L("continuity.filter"), selection: $filter) {
                    Text(L("continuity.filter.all", Localization.number(Double(issues.count)))).tag(Filter.all)
                    ForEach(ContinuityIssue.Status.allCases) { s in
                        Text(Self.filterTitle(s, count: issues.filter { $0.status == s }.count)).tag(Filter.status(s))
                    }
                }
                .sparkSegmented().labelsHidden().fixedSize()
                Spacer()
                if running { ProgressView().controlSize(.small) }
                // action: script.korKontinuitetskontrollBetaltSpararArenden
                Button(L("continuity.run"), systemImage: "sparkles") {
                    // Scenes with their cast, costumes, places and props: a rough size for the estimate.
                    let size = session.store.scenes.count * 600 + session.library.entities.count * 200
                    paid.ask(.analysis(title: L("continuity.run.title"),
                                       detail: L("continuity.run.detail"),
                                       role: .continuity, characters: size, workspaceId: session.project.workspaceId)) { Task { await check() } }
                }
                    .disabled(running || !session.canEdit)
                    .accessibilityIdentifier("continuity.run")
            }
            .padding(10)
            List {
                ForEach(shown) { issue in row(issue) }
            }
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView(issues.isEmpty ? L("continuity.empty.title") : L("continuity.empty.filtered"), systemImage: "checkmark.seal",
                                           description: Text(issues.isEmpty ? L("continuity.empty.text") : ""))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let lastRun { Text(lastRun).font(.caption).foregroundStyle(.secondary) }
                ToolError(message: error)
                PaidNote(text: L("continuity.paidNote"))
                TextPriceLine(.llm(.continuity, inputCharacters: 0, outputCharacters: 0), workspaceId: session.project.workspaceId)
            }
            .padding(10)
        }
        .task { await load() }
        .paidConfirmation(paid)
    }

    private func row(_ issue: ContinuityIssue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            StatusSymbol(kind(issue.severity), label: kind(issue.severity).word).frame(width: 18)
                .accessibilityLabel(issue.severityTitle)
            VStack(alignment: .leading, spacing: 3) {
                Text(issue.description).textSelection(.enabled)
                Text(meta(issue)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if issue.status == .open {
                // action: script.losIgnoreraOppnaArendeIgen
                Button(L("continuity.resolve")) { Task { await set(issue, .resolved) } }
                // action: script.losIgnoreraOppnaArendeIgen
                Button(L("continuity.dismiss")) { Task { await set(issue, .dismissed) } }
            } else {
                Text(issue.status.title).font(.caption).foregroundStyle(.secondary)
                // action: script.losIgnoreraOppnaArendeIgen
                Button(L("continuity.reopen")) { Task { await set(issue, .open) } }
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(!session.canEdit)
        .padding(.vertical, 2)
    }

    /// "Öppna (3)": a status's segment with its count.
    static func filterTitle(_ status: ContinuityIssue.Status, count: Int) -> String {
        let n = Localization.number(Double(count))
        return switch status {
        case .open: L("continuity.filter.open", n)
        case .resolved: L("continuity.filter.resolved", n)
        case .dismissed: L("continuity.filter.dismissed", n)
        }
    }

    private func meta(_ issue: ContinuityIssue) -> String {
        let known = issue.sceneIds.compactMap { id in session.store.scenes.first { $0.id == id }?.scene.name }
        let unknown = issue.sceneIds.count - known.count
        var parts = [issue.severityTitle, issue.typeTitle]
        if !known.isEmpty { parts.append(known.joined(separator: ", ")) }
        if unknown > 0 { parts.append(L("continuity.unknownScenes", count: unknown)) }
        parts.append(issue.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)))
        return parts.joined(separator: " · ")
    }

    private func kind(_ severity: String) -> StatusKind { severity == "error" ? .error : severity == "info" ? .info : .warning }

    private func load() async {
        do { issues = try await session.api.continuityIssues(projectId: session.project.id) } catch { self.error = UserFacingError.message(for: error) }
    }

    private func check() async {
        running = true
        error = nil
        defer { running = false }
        do {
            let added = try await session.api.runContinuityCheck(projectId: session.project.id)
            lastRun = added.isEmpty ? L("continuity.found.none") : L("continuity.found", count: added.count)
            await load()
            filter = .status(.open)
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func set(_ issue: ContinuityIssue, _ status: ContinuityIssue.Status) async {
        do {
            let updated = try await session.api.setContinuityIssueStatus(issue.id, status)
            if let i = issues.firstIndex(where: { $0.id == issue.id }) { issues[i] = updated }
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

// MARK: - Scene links

struct SceneLinksView: View {
    let session: ProjectSession
    @State private var sceneId: String?
    @State private var counts: [String: SceneEntityCounts] = [:]

    var body: some View {
        HSplitView {
            List(selection: $sceneId) {
                ForEach(session.store.stories) { story in
                    Section(story.name) {
                        ForEach(story.sortedScenes) { scene in
                            HStack {
                                Text(scene.name).lineLimit(1)
                                Spacer()
                                if let c = counts[scene.id], c.characters + c.locations + c.props > 0 {
                                    Text("\(c.characters)·\(c.locations)·\(c.props)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        .help(Localization.list([L("continuity.counts.characters", count: c.characters),
                                                                 L("continuity.counts.locations", count: c.locations),
                                                                 L("continuity.counts.props", count: c.props)]))
                                }
                            }
                            .tag(scene.id)
                        }
                    }
                }
            }
            .frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
            .overlay {
                if session.store.scenes.isEmpty {
                    ContentUnavailableView(L("continuity.noScenes.title"), systemImage: "film", description: Text(L("continuity.noScenes.text")))
                }
            }
            Group {
                if let sceneId {
                    SceneLinksDetail(session: session, sceneId: sceneId) { await loadCounts() }.id(sceneId)
                } else if !session.store.scenes.isEmpty {
                    ContentUnavailableView(L("continuity.chooseScene"), systemImage: "film")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            if sceneId == nil { sceneId = session.store.selectedSceneId ?? session.store.scenes.first?.id }
            await loadCounts()
        }
    }

    private func loadCounts() async {
        if let c = try? await session.api.sceneEntityCounts(projectId: session.project.id) { counts = c }
    }
}

private struct SceneLinksDetail: View {
    let session: ProjectSession
    let sceneId: String
    var changed: () async -> Void
    @State private var characters: [SceneCharacterLink] = []
    @State private var locations: [SceneLocationLink] = []
    @State private var props: [ScenePropLink] = []
    /// A quantity being stepped: shown from here at once, and sent once the clicks stop
    /// (`QuietCommit`), so two quick clicks are +2, not +1 twice from what the server had.
    @State private var quantityShown: [String: Int] = [:]
    @State private var quantityRun = QuietCommitSlot<String, Int>()
    @State private var error: String?
    @State private var appearancesFor: LibraryEntity?
    @State private var pendingRemoval: PendingRemoval?

    private struct PendingRemoval {
        let name: String
        let action: () async throws -> Void
    }

    private var api: APIClient { session.api }

    var body: some View {
        Form {
            Section {
                ForEach($characters) { $link in characterRow($link) }
                if characters.isEmpty { Text(L("continuity.noCharacters")).foregroundStyle(.secondary) }
            } header: {
                header(L("continuity.characters"), kind: .character, linked: Set(characters.map(\.characterId))) { entity in
                    characters.append(try await api.linkCharacter(sceneId: sceneId, characterId: entity.id))
                }
            }
            Section {
                ForEach($locations) { $link in locationRow($link) }
                if locations.isEmpty { Text(L("continuity.noLocations")).foregroundStyle(.secondary) }
            } header: {
                header(L("continuity.locations"), kind: .location, linked: Set(locations.map(\.locationId))) { entity in
                    locations.append(try await api.linkLocation(sceneId: sceneId, locationId: entity.id))
                }
            }
            Section {
                ForEach($props) { $link in propRow($link) }
                if props.isEmpty { Text(L("continuity.noProps")).foregroundStyle(.secondary) }
            } header: {
                header(L("continuity.props"), kind: .prop, linked: Set(props.map(\.propId))) { entity in
                    props.append(try await api.linkProp(sceneId: sceneId, propId: entity.id, quantity: 1))
                }
            }
            ToolError(message: error)
        }
        .formStyle(.grouped)
        .disabled(!session.canEdit)
        .task { await load() }
        .popover(item: $appearancesFor) { CharacterAppearancesView(api: api, character: $0) }
        .confirmDelete($pendingRemoval, title: { L("continuity.unlink.title", $0.name) },
                       message: L("continuity.unlink.message")) { removal in
            Task { await run(removal.action) }
        }
    }

    private func header(_ title: String, kind: LibraryEntity.Kind, linked: Set<String>,
                        add: @escaping (LibraryEntity) async throws -> Void) -> some View {
        let available = session.library.entities(of: kind).filter { !linked.contains($0.id) }
        return HStack {
            Text(title)
            Spacer()
            Menu(L("common.add"), systemImage: "plus") {
                ForEach(available) { entity in
                    // action: script.kopplaRollfigurPlatsEllerRekvisita
                    Button(entity.name) { Task { await run { try await add(entity) } } }
                }
                if available.isEmpty { Text(L("continuity.allLinked")) }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .disabled(!session.canEdit)
        }
    }

    private func states(_ kind: LibraryEntity.Kind, _ id: String) -> [LibraryEntity.State] {
        session.library.entities(of: kind).first { $0.id == id }?.states ?? []
    }

    private func statePicker(_ kind: LibraryEntity.Kind, entityId: String, selection: String?,
                             set: @escaping (String?) -> Void) -> some View {
        let options = states(kind, entityId)
        // action: script.valjaTillstand
        return Picker(L("continuity.state"), selection: Binding(get: { selection }, set: set)) {
            Text(L("continuity.state.none")).tag(String?.none)
            ForEach(options) { Text($0.label).tag(Optional($0.id)) }
        }
        .disabled(options.isEmpty)
    }

    private func characterRow(_ link: Binding<SceneCharacterLink>) -> some View {
        let l = link.wrappedValue
        return DisclosureGroup {
            statePicker(.character, entityId: l.characterId, selection: l.entityStateId) { id in
                Task { await run { link.wrappedValue = try await api.updateSceneCharacter(l.id, fields: .init(entityStateId: .some(id))) } }
            }
            // action: script.kostymSminkAnteckningRollfigur
            CommitField(L("continuity.costume"), text: l.costume) { v in
                await run { link.wrappedValue = try await api.updateSceneCharacter(l.id, fields: .init(costume: v)) }
            }
            // action: script.kostymSminkAnteckningRollfigur
            CommitField(L("continuity.makeup"), text: l.makeup) { v in
                await run { link.wrappedValue = try await api.updateSceneCharacter(l.id, fields: .init(makeup: v)) }
            }
            // action: script.kostymSminkAnteckningRollfigur
            CommitField(L("continuity.notes"), text: l.notes) { v in
                await run { link.wrappedValue = try await api.updateSceneCharacter(l.id, fields: .init(notes: v)) }
            }
        } label: {
            HStack {
                Text(l.character?.name ?? L("continuity.character"))
                if let s = l.entityState { Text(s.label).font(.caption).foregroundStyle(.secondary) }
                if let c = l.costume, !c.isEmpty { Text("· \(c)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                if let entity = session.library.entities(of: .character).first(where: { $0.id == l.characterId }) {
                    // action: script.rollfigurensScener
                    Button(L("continuity.characterScenes"), systemImage: "list.bullet") { appearancesFor = entity }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("continuity.characterScenes"))
                }
                removeButton(l.character?.name ?? L("continuity.theCharacter")) { try await api.unlinkSceneCharacter(l.id); characters.removeAll { $0.id == l.id } }
            }
        }
    }

    private func locationRow(_ link: Binding<SceneLocationLink>) -> some View {
        let l = link.wrappedValue
        return DisclosureGroup {
            statePicker(.location, entityId: l.locationId, selection: l.entityStateId) { id in
                Task { await run { link.wrappedValue = try await api.updateSceneLocation(l, entityStateId: .some(id)) } }
            }
            // action: script.scenografiAnteckningPlats
            CommitField(L("continuity.setDressing"), text: l.setDressing) { v in
                await run { link.wrappedValue = try await api.updateSceneLocation(l, setDressing: v) }
            }
            // action: script.scenografiAnteckningPlats
            CommitField(L("continuity.notes"), text: l.notes) { v in
                await run { link.wrappedValue = try await api.updateSceneLocation(l, notes: v) }
            }
        } label: {
            HStack {
                Text(l.location?.name ?? L("continuity.location"))
                if let d = l.setDressing, !d.isEmpty { Text("· \(d)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                removeButton(l.location?.name ?? L("continuity.theLocation")) { try await api.unlinkSceneLocation(l.id); locations.removeAll { $0.id == l.id } }
            }
        }
    }

    private func propRow(_ link: Binding<ScenePropLink>) -> some View {
        let l = link.wrappedValue
        return DisclosureGroup {
            statePicker(.prop, entityId: l.propId, selection: l.entityStateId) { id in
                Task { await run { link.wrappedValue = try await api.updateSceneProp(l, entityStateId: .some(id)) } }
            }
            let shown = quantityShown[l.id] ?? l.quantity ?? 1
            // action: script.antalRekvisitaStepper
            Stepper(L("continuity.quantity", Localization.number(Double(shown))), value: Binding(get: { quantityShown[l.id] ?? l.quantity ?? 1 }, set: { q in
                let before = quantityShown[l.id] ?? l.quantity ?? 1
                quantityShown[l.id] = q
                quantityRun { QuietCommit(delay: .milliseconds(600)) { id, _, last in sendQuantity(id, last) } }
                    .push(l.id, before: before, after: q)
            }), in: 1...999)
            // action: script.anteckningRekvisita
            CommitField(L("continuity.notes"), text: l.notes) { v in
                await run { link.wrappedValue = try await api.updateSceneProp(l, notes: v) }
            }
        } label: {
            HStack {
                Text(l.prop?.name ?? L("continuity.prop"))
                Text("× \(quantityShown[l.id] ?? l.quantity ?? 1)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                removeButton(l.prop?.name ?? L("continuity.theProp")) { try await api.unlinkSceneProp(l.id); props.removeAll { $0.id == l.id } }
            }
        }
    }

    private func removeButton(_ name: String, _ action: @escaping () async throws -> Void) -> some View {
        // action: script.taBortKoppling
        Button(L("continuity.unlink", name), systemImage: "minus.circle", role: .destructive) {
            pendingRemoval = PendingRemoval(name: name, action: action)
        }
        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("continuity.unlink.help"))
    }

    /// The quantity a series of clicks reached, sent once.
    private func sendQuantity(_ id: String, _ quantity: Int) {
        guard let link = props.first(where: { $0.id == id }) else { return }
        Task {
            await run {
                let updated = try await api.updateSceneProp(link, quantity: quantity)
                if let i = props.firstIndex(where: { $0.id == id }) { props[i] = updated }
            }
            if quantityShown[id] == quantity { quantityShown[id] = nil }
        }
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
            error = nil
            await changed()
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func load() async {
        do {
            async let c = api.sceneCharacters(sceneId: sceneId)
            async let l = api.sceneLocations(sceneId: sceneId)
            async let p = api.sceneProps(sceneId: sceneId)
            (characters, locations, props) = try await (c, l, p)
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

/// Text field that saves on Return or when focus leaves it.
/// Saves on Return or when focus leaves; Esc gives back what is stored and saves nothing
/// (`FieldDraft`), and has the key before the inspector while the text is changed.
private struct CommitField: View {
    let title: String
    let original: String
    let commit: (String) async -> Void
    @State private var field: FieldDraft
    @State private var editingId = UUID()
    @FocusState private var focused: Bool

    init(_ title: String, text: String?, commit: @escaping (String) async -> Void) {
        self.title = title
        original = text ?? ""
        self.commit = commit
        _field = State(initialValue: FieldDraft(original: text ?? ""))
    }

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $field.text)
                .followsAccessibilityValue($field.text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 320)
                .focused($focused)
                .onSubmit { save() }
                .onExitCommand { field.cancel() }
                .onChange(of: focused) { if !focused { save() } }
                .onChange(of: original) { _, stored in field.follow(stored, focused: focused) }
                .reportsFieldEditing(focused && field.isEditing, id: editingId)
        }
    }

    private func save() {
        guard let value = field.commitValue else { return }
        field.committed()
        Task { await commit(value) }
    }
}

/// A character's scenes across the project.
private struct CharacterAppearancesView: View {
    let api: APIClient
    let character: LibraryEntity
    @State private var rows: [CharacterAppearance]?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("continuity.appearances.title", character.name)).font(.headline)
            if let rows {
                if rows.isEmpty { Text(L("continuity.appearances.none")).foregroundStyle(.secondary) }
                ForEach(rows) { r in
                    VStack(alignment: .leading) {
                        Text(r.scene?.name ?? L("continuity.scene"))
                        let detail = [r.entityState?.label, r.costume, r.makeup].compactMap { $0 }.filter { !$0.isEmpty }
                        if !detail.isEmpty { Text(detail.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .padding(14)
        .frame(minWidth: 260, maxWidth: 360, alignment: .leading)
        .task { rows = (try? await api.characterAppearances(characterId: character.id)) ?? [] }
    }
}
