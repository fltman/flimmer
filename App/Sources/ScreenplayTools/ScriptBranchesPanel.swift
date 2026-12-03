import SwiftUI
import SparkKit

/// Branches, stash (”Undanlagt”) and production revisions of one script (all free).
///
/// The editor is one shared live document (the main script), so "switching" to a branch
/// loads the branch into that document for everyone. The main text is saved as a version
/// first and comes back with "Tillbaka till huvudspåret"; edits made while a branch is
/// active are saved into the branch when you switch away or merge.
struct ScriptBranchesPanel: View {
    enum Tab: Hashable { case branches, stash, revisions }

    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    /// The open editor's selection, for stashing it and inserting at the cursor.
    var cursor: ScreenplayEditorCursor?
    @State private var tab: Tab = .branches

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker(L("scriptBranches.tab.picker"), selection: $tab) {
                Text(L("scriptBranches.tab.branches")).tag(Tab.branches)
                Text(L("scriptBranches.tab.stash")).tag(Tab.stash)
                Text(L("scriptBranches.tab.revisions")).tag(Tab.revisions)
            }
            .sparkSegmented().labelsHidden().padding(8)
            Divider()
            switch tab {
            case .branches: BranchesView(api: api, scriptId: scriptId, session: session)
            case .stash: StashView(api: api, scriptId: scriptId, session: session, cursor: cursor)
            case .revisions: RevisionsView(api: api, scriptId: scriptId, session: session)
            }
        }
    }
}

/// Which branch the shared editor currently shows, and the version holding main's text.
struct ActiveBranchState: Codable, Equatable {
    var branchId: String
    var branchName: String
    var mainVersionId: String

    private static func key(_ scriptId: String) -> String { "spark.activeBranch.\(scriptId)" }

    static func load(scriptId: String) -> ActiveBranchState? {
        UserDefaults.standard.data(forKey: key(scriptId)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    static func save(_ state: ActiveBranchState?, scriptId: String) {
        if let state, let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: key(scriptId))
        } else {
            UserDefaults.standard.removeObject(forKey: key(scriptId))
        }
    }
}

// MARK: - Branches

private struct BranchesView: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    @State private var branches: [ScriptBranch] = []
    @State private var selected: String?
    @State private var details: [String: ScriptBranchDetail] = [:]
    @State private var active: ActiveBranchState?
    @State private var newName = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirm: Confirm?

    enum Confirm: Identifiable {
        case switchTo(ScriptBranch), backToMain, merge(ScriptBranch), delete(ScriptBranch), overwrite(ScriptBranch)
        var id: String {
            switch self {
            case .switchTo(let b): "switch-\(b.id)"
            case .backToMain: "main"
            case .merge(let b): "merge-\(b.id)"
            case .delete(let b): "delete-\(b.id)"
            case .overwrite(let b): "overwrite-\(b.id)"
            }
        }
    }

    private static let mainTag = "__main__"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("scriptBranches.newName"), text: $newName, prompt: Text(L("scriptBranches.newName"))).followsAccessibilityValue($newName).labelsHidden()
                    .textFieldStyle(.roundedBorder).onSubmit { Task { await create() } }
                // action: script.nyGren
                Button(L("scriptBranches.new")) { Task { await create() } }
                    .accessibilityIdentifier("scriptBranches.new")
                    .disabled(busy || !session.canEdit || newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(8)
            if let active {
                HStack {
                    Label(L("scriptBranches.activeBanner", active.branchName), systemImage: "arrow.triangle.branch").font(.callout)
                    Spacer()
                    // action: script.sparaTillAktivGren
                    Button(L("scriptBranches.saveToBranch")) { Task { await saveActive() } }.disabled(busy || !session.canEdit)
                }
                .padding(8)
                .background(Color.sparkAccent.opacity(0.12))
            }
            List(selection: $selected) {
                HStack {
                    Image(systemName: active == nil ? "checkmark.circle.fill" : "circle").foregroundStyle(active == nil ? Color.sparkAccent : .secondary)
                        .accessibilityLabel(active == nil ? L("scriptBranches.shown") : L("scriptBranches.notShown"))
                    Text(L("scriptBranches.main"))
                }
                .tag(Self.mainTag)
                ForEach(branches) { b in
                    HStack {
                        Image(systemName: active?.branchId == b.id ? "checkmark.circle.fill" : "arrow.triangle.branch")
                            .foregroundStyle(active?.branchId == b.id ? Color.sparkAccent : .secondary)
                            .accessibilityLabel(active?.branchId == b.id ? L("scriptBranches.shown") : L("scriptBranches.branch"))
                        VStack(alignment: .leading) {
                            Text(b.name).lineLimit(1)
                            Text(L("scriptBranches.changed", b.updatedAt.formatted(date: .abbreviated, time: .shortened))).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(b.id)
                }
            }
            .frame(minHeight: 140)
            Divider()
            detail
            ToolError(message: error).padding(6)
        }
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task {
            active = ActiveBranchState.load(scriptId: scriptId)
            await load()
        }
        .task(id: selected) {
            guard let id = selected, id != Self.mainTag, details[id] == nil else { return }
            do { details[id] = try await api.scriptBranch(scriptId: scriptId, branchId: id) } catch { self.error = UserFacingError.message(for: error) }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { c in
            switch c {
            // action: script.bytTillGren
            case .switchTo(let b): Button(L("scriptBranches.switch")) { Task { await switchTo(b) } }
            // action: script.tillbakaTillHuvudmanus
            case .backToMain: Button(L("common.back")) { Task { await backToMain() } }
            // action: script.slaIhopGren
            case .merge(let b): Button(L("scriptBranches.merge")) { Task { await merge(b) } }
            // action: script.raderaGren
            case .delete(let b): Button(L("common.delete"), role: .destructive) { Task { await delete(b) } }
            // action: script.skrivOverGrenMedNuvarande
            case .overwrite(let b): Button(L("scriptBranches.overwrite"), role: .destructive) { Task { await overwrite(b) } }
            }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { c in
            switch c {
            case .switchTo(let b):
                Text(active == nil
                     ? L("scriptBranches.switch.fromMain", b.name)
                     : L("scriptBranches.switch.fromBranch", active!.branchName, b.name))
            case .backToMain:
                Text(L("scriptBranches.back.message", active?.branchName ?? ""))
            case .merge(let b):
                Text(L("scriptBranches.merge.message", b.name, b.name))
            case .delete:
                Text(L("scriptBranches.delete.message"))
            case .overwrite:
                Text(L("scriptBranches.overwrite.message"))
            }
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .switchTo(let b): L("scriptBranches.switch.title", b.name)
        case .backToMain: L("scriptBranches.back.title")
        case .merge(let b): L("scriptBranches.merge.title", b.name)
        case .delete(let b): L("confirm.delete.named", b.name)
        case .overwrite(let b): L("scriptBranches.overwrite.title", b.name)
        case nil: ""
        }
    }

    @ViewBuilder private var detail: some View {
        if selected == Self.mainTag {
            VStack(alignment: .leading, spacing: 8) {
                Text(active == nil ? L("scriptBranches.main.shown") : L("scriptBranches.main.hidden"))
                    .foregroundStyle(.secondary)
                if active != nil {
                    // action: script.tillbakaTillHuvudmanus
                    Button(L("scriptBranches.back")) { confirm = .backToMain }.disabled(!session.canEdit)
                }
            }
            .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let id = selected, let branch = branches.first(where: { $0.id == id }) {
            if let d = details[id] {
                let diff = ScriptLineDiff(old: ScriptLineDiff.lines(session.blocks), new: ScriptLineDiff.lines(d.blocks))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("scriptBranches.diff", Localization.number(Double(diff.added)), Localization.number(Double(diff.removed)))).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Menu(L("scriptBranches.actions")) {
                            // action: script.bytTillGren
                            if active?.branchId != id { Button(L("scriptBranches.switch.menu")) { confirm = .switchTo(branch) } }
                            // action: script.skrivOverGrenMedNuvarande
                            Button(L("scriptBranches.overwrite.menu")) { confirm = .overwrite(branch) }
                            // action: script.slaIhopGren
                            Button(L("scriptBranches.merge.menu")) { confirm = .merge(branch) }
                            Divider()
                            // action: script.raderaGren
                            Button(L("scriptBranches.delete.menu"), role: .destructive) { confirm = .delete(branch) }
                        }
                        .fixedSize()
                        .disabled(!session.canEdit)
                    }
                    .padding(.horizontal, 8).padding(.top, 6)
                    LineDiffView(diff: diff)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ContentUnavailableView(branches.isEmpty ? L("scriptBranches.empty.title") : L("scriptBranches.select.title"), systemImage: "arrow.triangle.branch",
                                   description: Text(branches.isEmpty ? L("scriptBranches.empty.text") : L("scriptBranches.select.text")))
        }
    }

    // MARK: Actions

    private func run(_ action: () async throws -> Void) async {
        busy = true
        error = nil
        defer { busy = false }
        do { try await action() } catch { self.error = UserFacingError.message(for: error) }
    }

    private func load() async {
        do {
            branches = try await api.scriptBranches(scriptId: scriptId)
            if let a = active, !branches.contains(where: { $0.id == a.branchId }) { setActive(nil) }
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func setActive(_ state: ActiveBranchState?) {
        active = state
        ActiveBranchState.save(state, scriptId: scriptId)
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        await run {
            // The branch copies the stored script; let the live edits land first.
            await session.flushAndSettle()
            let d = try await api.createScriptBranch(scriptId: scriptId, name: name)
            // While a branch is active the stored script is that branch's text: store the
            // editor's blocks explicitly so the new branch has TipTap JSON either way.
            details[d.id] = try await api.updateScriptBranch(scriptId: scriptId, branchId: d.id, blocks: session.blocks)
            newName = ""
            await load()
            selected = d.id
        }
    }

    private func saveActive() async {
        guard let a = active else { return }
        await run {
            await session.flushNow()
            details[a.branchId] = try await api.updateScriptBranch(scriptId: scriptId, branchId: a.branchId, blocks: session.blocks)
            await load()
        }
    }

    private func overwrite(_ b: ScriptBranch) async {
        await run {
            details[b.id] = try await api.updateScriptBranch(scriptId: scriptId, branchId: b.id, blocks: session.blocks)
            await load()
        }
    }

    private func switchTo(_ b: ScriptBranch) async {
        await run {
            await session.flushAndSettle()
            var mainVersion = active?.mainVersionId
            if let a = active {
                details[a.branchId] = try await api.updateScriptBranch(scriptId: scriptId, branchId: a.branchId, blocks: session.blocks)
            } else {
                mainVersion = try await api.saveScriptVersion(scriptId: scriptId, label: L("scriptBranches.mainVersionLabel", b.name)).id
            }
            let d = try await api.scriptBranch(scriptId: scriptId, branchId: b.id)
            details[b.id] = d
            session.replaceAll(with: d.blocks, name: L("screenplay.step.switchBranch"))
            await session.flushNow()
            setActive(ActiveBranchState(branchId: b.id, branchName: b.name, mainVersionId: mainVersion!))
            await load()
        }
    }

    private func backToMain() async {
        guard let a = active else { return }
        await run {
            await session.flushNow()
            details[a.branchId] = try await api.updateScriptBranch(scriptId: scriptId, branchId: a.branchId, blocks: session.blocks)
            let main = try await api.scriptVersionContent(scriptId: scriptId, versionId: a.mainVersionId)
            session.replaceAll(with: main.blocks, name: L("screenplay.step.switchBranch"))
            await session.flushNow()
            setActive(nil)
            selected = Self.mainTag
            await load()
        }
    }

    private func merge(_ b: ScriptBranch) async {
        await run {
            if active?.branchId == b.id {
                details[b.id] = try await api.updateScriptBranch(scriptId: scriptId, branchId: b.id, blocks: session.blocks)
            }
            await session.flushAndSettle()
            let d = try await api.scriptBranch(scriptId: scriptId, branchId: b.id)
            try await api.mergeScriptBranch(scriptId: scriptId, branchId: b.id)
            // With TipTap JSON the server pushes the merge into the live document itself.
            if d.screenplayJson == nil || d.screenplayJson?.isNull == true {
                session.replaceAll(with: d.blocks, name: L("screenplay.step.mergeBranch"))
                await session.flushNow()
            }
            if active != nil { setActive(nil) }
            selected = Self.mainTag
            await load()
        }
    }

    private func delete(_ b: ScriptBranch) async {
        await run {
            try await api.deleteScriptBranch(scriptId: scriptId, branchId: b.id)
            details[b.id] = nil
            if active?.branchId == b.id { setActive(nil) }
            selected = nil
            await load()
        }
    }
}

// MARK: - Stash

private struct StashView: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    let cursor: ScreenplayEditorCursor?
    @State private var items: [ScriptStashItem] = []
    @State private var note = ""
    @State private var noteKind: ScriptStashItem.Kind = .note
    @State private var error: String?
    @State private var pendingDelete: ScriptStashItem?

    private var scenes: [ScreenplaySceneRange] { ScreenplaySceneRange.scenes(in: session.blocks) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                // Stacked: side by side they are wider than the inspector's narrowest width.
                VStack(alignment: .leading, spacing: 6) { stashMenus }
                FormTextArea(nil, text: $note, prompt: L("scriptBranches.stash.prompt"), lines: 1...4,
                             accessibilityName: L("scriptBranches.stash.field"))
                HStack {
                    // action: script.anteckningIGomman
                    Picker(L("common.type"), selection: $noteKind) {
                        ForEach(ScriptStashItem.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    Spacer()
                    // action: script.anteckningIGomman
                    Button(L("scriptBranches.stash.add")) { Task { await stashNote() } }
                        .disabled(!session.canEdit || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(8)
            Divider()
            List {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.kind.title).font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.15), in: .capsule)
                            if !item.sceneContext.isEmpty { Text(item.sceneContext).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer()
                            Menu {
                                if let cursor {
                                    // action: script.infogaGommepostVidMarkoren
                                    Button(cursor.hasSelection ? L("scriptBranches.stash.replaceSelection") : L("scriptBranches.stash.insertAtCursor")) { insertAtCursor(item, cursor) }
                                        .disabled(!cursor.canInsert)
                                }
                                // action: script.infogaGommepostIScenEller
                                Button(L("scriptBranches.stash.insertInScene")) { insert(item, inScene: true) }
                                    .disabled(scene(named: item.sceneContext) == nil)
                                // action: script.infogaGommepostIScenEller
                                Button(L("scriptBranches.stash.insertInScript")) { insert(item, inScene: false) }
                                // action: script.kopieraGommepost
                                Button(L("common.copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.text, forType: .string)
                                }
                                Divider()
                                // action: script.raderaGommepost
                                Button(L("scriptBranches.stash.delete"), role: .destructive) { pendingDelete = item }
                            } label: { Label(L("scriptBranches.stash.actions"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                            .menuStyle(.borderlessButton).fixedSize()
                            .accessibilityLabel(L("scriptBranches.stash.actions"))
                            .disabled(!session.canEdit)
                        }
                        Text(item.text).font(.system(.callout, design: .monospaced)).lineLimit(6).textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView(L("scriptBranches.stash.empty.title"), systemImage: "tray",
                                           description: Text(L("scriptBranches.stash.empty.text")))
                }
            }
            ToolError(message: error).padding(6)
        }
        .task { await load() }
        .confirmDelete($pendingDelete, title: { _ in L("scriptBranches.stash.delete.title") }) { item in Task { await delete(item) } }
    }

    @ViewBuilder private var stashMenus: some View {
        Menu(L("scriptBranches.stash.scene")) {
            ForEach(scenes) { scene in
                Menu(scene.heading) {
                    // action: script.kopieraScenTillGomman
                    Button(L("scriptBranches.stash.copy")) { Task { await stash(scene, remove: false) } }
                    // action: script.klippUtScenTillGomman
                    Button(L("scriptBranches.stash.cut")) { Task { await stash(scene, remove: true) } }
                }
            }
        }
        .fixedSize()
        .disabled(scenes.isEmpty || !session.canEdit)
        if let cursor {
            Menu(L("scriptBranches.stash.selection")) {
                // action: script.kopieraMarkeringTillGomman
                Button(L("scriptBranches.stash.copy")) { Task { await stashSelection(cursor, remove: false) } }
                // action: script.klippUtMarkeringTillGomman
                Button(L("scriptBranches.stash.cut")) { Task { await stashSelection(cursor, remove: true) } }
            }
            .fixedSize()
            .disabled(!cursor.hasSelection || !session.canEdit)
            .help(cursor.hasSelection ? L("scriptBranches.stash.selection.help") : L("scriptBranches.stash.selection.none"))
        }
    }

    private func scene(named heading: String) -> ScreenplaySceneRange? {
        guard !heading.isEmpty else { return nil }
        return scenes.first { $0.heading.caseInsensitiveCompare(heading) == .orderedSame }
    }

    private func load() async {
        do { items = try await api.scriptStash(scriptId: scriptId) } catch { self.error = UserFacingError.message(for: error) }
    }

    private func stash(_ scene: ScreenplaySceneRange, remove: Bool) async {
        let blocks = session.blocks
        guard scene.range.upperBound <= blocks.count else { return }
        let part = Array(blocks[scene.range])
        do {
            let item = try await api.addToStash(scriptId: scriptId, text: ScreenplayText.plainText(from: part),
                                                kind: ScriptStashItem.detectKind(part), sceneContext: scene.heading)
            items.insert(item, at: 0)
            if remove, session.blocks == blocks {
                var next = blocks
                next.removeSubrange(scene.range)
                session.replaceAll(with: next, name: L("screenplay.step.cutScene"))
            }
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func stashSelection(_ cursor: ScreenplayEditorCursor, remove: Bool) async {
        let part = cursor.selectedBlocks()
        guard !part.isEmpty else { return }
        let selection = cursor.selection
        do {
            let item = try await api.addToStash(scriptId: scriptId, text: ScreenplayText.plainText(from: part),
                                                kind: ScriptStashItem.detectKind(part), sceneContext: cursor.sceneHeading)
            items.insert(item, at: 0)
            // Only cut if the selection is still the one that was stashed.
            if remove, cursor.selection == selection { cursor.deleteSelection() }
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func insertAtCursor(_ item: ScriptStashItem, _ cursor: ScreenplayEditorCursor) {
        if !cursor.insert(blocks(of: item), actionName: L("screenplay.step.insert")) { insert(item, inScene: true) }
    }

    private func blocks(of item: ScriptStashItem) -> [ScreenplayBlock] {
        let parsed = ScreenplayText.blocks(fromFountain: item.text)
        return parsed.isEmpty ? [ScreenplayBlock(type: .action, text: item.text)] : parsed
    }

    private func stashNote() async {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        // Context: the scene at the editor caret, else the last scene heading.
        let atCaret = cursor?.sceneHeading ?? ""
        let context = !atCaret.isEmpty ? atCaret : scenes.last { session.blocks.indices.contains($0.range.lowerBound) && session.blocks[$0.range.lowerBound].element == .sceneHeading }?.heading ?? ""
        do {
            let item = try await api.addToStash(scriptId: scriptId, text: text, kind: noteKind, sceneContext: context)
            items.insert(item, at: 0)
            note = ""
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func insert(_ item: ScriptStashItem, inScene: Bool) {
        let blocks = blocks(of: item)
        var next = session.blocks
        if inScene, let scene = scene(named: item.sceneContext) {
            next.insert(contentsOf: blocks, at: scene.range.upperBound)
        } else {
            next += blocks
        }
        session.replaceAll(with: next, name: L("screenplay.step.insertScene"))
    }

    private func delete(_ item: ScriptStashItem) async {
        do {
            try await api.deleteStashItem(scriptId: scriptId, itemId: item.id)
            items.removeAll { $0.id == item.id }
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

// MARK: - Revisions

private struct RevisionsView: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    @State private var revisions: [ScriptVersion] = []
    @State private var label = ""
    @State private var busy = false
    @State private var error: String?

    private var nextColor: String { RevisionColor.order[revisions.count % RevisionColor.order.count] }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField(L("scriptBranches.revision.label.field"), text: $label, prompt: Text(L("scriptBranches.revision.label.prompt"))).followsAccessibilityValue($label).labelsHidden()
                        .textFieldStyle(.roundedBorder).onSubmit { Task { await create() } }
                    // action: script.nyRevisionFarg
                    Button(L("scriptBranches.revision.new")) { Task { await create() } }
                        .disabled(busy || !session.canEdit || label.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack(spacing: 6) {
                    chip(nextColor)
                    Text(L("scriptBranches.revision.nextColor", RevisionColor.title(nextColor))).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(8)
            Divider()
            List(revisions) { r in
                HStack {
                    chip(r.revisionColor ?? "")
                    VStack(alignment: .leading) {
                        Text(r.label ?? L("scriptBranches.revision.default")).lineLimit(1)
                        // Separate facts side by side: the color, the date and the word count.
                        Text([RevisionColor.title(r.revisionColor ?? ""), r.createdAt.formatted(date: .abbreviated, time: .shortened),
                              r.wordCount.map { L("scriptBranches.revision.words", count: $0) }].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if revisions.isEmpty { ContentUnavailableView(L("scriptBranches.revision.empty"), systemImage: "doc.badge.clock") }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("scriptBranches.revision.note"))
                    .font(.caption).foregroundStyle(.secondary)
                ToolError(message: error)
            }
            .padding(8)
        }
        .task { await load() }
    }

    private func chip(_ color: String) -> some View {
        let (r, g, b) = RevisionColor.rgb(color)
        return RoundedRectangle(cornerRadius: 3).fill(Color(red: r, green: g, blue: b)).frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.4)))
    }

    private func load() async {
        do { revisions = try await api.scriptVersions(scriptId: scriptId).filter { $0.isRevision == true } } catch { self.error = UserFacingError.message(for: error) }
    }

    private func create() async {
        let l = label.trimmingCharacters(in: .whitespaces)
        guard !l.isEmpty else { return }
        busy = true
        error = nil
        defer { busy = false }
        // The revision copies the stored script; let the live edits land first.
        await session.flushAndSettle()
        do {
            _ = try await api.createScriptRevision(scriptId: scriptId, label: l)
            label = ""
            await load()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}
