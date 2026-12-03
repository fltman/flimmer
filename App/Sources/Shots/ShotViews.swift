import SwiftUI
import SparkKit

// MARK: - Shared pieces

struct ShotThumbnail: View {
    let shot: Shot
    /// The project's report of missing files (read again while the project is open); without
    /// it the take's own answer decides.
    var missing: MissingMediaIndex? = nil
    /// The form of the missing-file mark when a grid decides it for all its cells, so that
    /// cards in one row never differ (`MissingPanelMark.gridForms`); nil: by this thumbnail's size.
    var markForms: MissingPanelMark.GridForms? = nil
    let resolveURL: (String) -> URL?

    var body: some View {
        // The take's original may be gone from the server: its thumbnail then, marked; when
        // nothing is left, a placeholder that says so (never a request for the missing file).
        let gone = missing.map { $0.availability(ofShownTake: shot) } ?? shot.selectedTake?.asset?.availability
        let path = gone == .missing ? nil : gone?.thumbnail ?? shot.thumbnailUrl ?? shot.selectedTake?.asset?.thumbnailUrl ?? shot.selectedTake?.asset?.url
        ZStack {
            Rectangle().fill(.quaternary)
            if gone == .missing {
                MissingMediaTile(form: markForms?.gone)
            } else if let url = path.flatMap(resolveURL), !Self.isVideo(url) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else if phase.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) }
                    else { ProgressView().controlSize(.small) }
                }
            } else if path != nil {
                Image(systemName: "play.rectangle.fill").font(.title2).foregroundStyle(.secondary)
            } else {
                Image(systemName: "film").foregroundStyle(.tertiary)
            }
        }
        .clipped()
        .missingMediaMark(gone == .missing ? nil : gone, compact: markForms.map { $0.thumbnailOnly == .symbol })
    }

    static func isVideo(_ url: URL) -> Bool { APIClient.filmExtensions.contains(url.pathExtension.lowercased()) }
}

/// The new story or scene being named (Ny story…, Ny scen…: the registry's commands, run from
/// the menu bar; ⌘K or the scene menu). The request carries its suggested name,
/// so the sheet is made WITH it. (The name used to be a state of its own, set in the same click
/// that opened the sheet, and the sheet came up with an empty field and a grey L("common.create").)
struct StructureNameRequest: Identifiable {
    let id = UUID()
    /// Nil: a new story. Else: a new scene in this story.
    var story: Story?
    var suggestion: String

    static func scene(in story: Story) -> Self {
        Self(story: story, suggestion: SuggestedName.next(L("shots.defaultName.scene"), among: story.sortedScenes.map(\.name)))
    }

    static func story(among stories: [Story]) -> Self {
        Self(story: nil, suggestion: SuggestedName.next(L("shots.defaultName.story"), among: stories.map(\.name)))
    }
}

/// The sheet that names a new story or scene and makes it (the project window shows it).
struct StructureNameSheet: View {
    let request: StructureNameRequest
    let store: ProjectStore

    var body: some View {
        // Sheets of the app's own and not system alerts: an alert's field and buttons cannot be
        // given identifiers (they were found as "action-button-1").
        if let story = request.story {
            NameSheet(title: L("shots.newScene"), subtitle: L("shots.newScene.in", story.name), confirmTitle: L("common.create"), initialName: request.suggestion,
                      acceptsInitialName: true, identifier: "newScene", prompt: L("shots.sceneName")) { value in
                _ = await store.createScene(named: value, in: story.id)
            }
        } else {
            NameSheet(title: L("shots.newStory.title"), subtitle: nil, confirmTitle: L("common.create"), initialName: request.suggestion,
                      acceptsInitialName: true, identifier: "newStory", prompt: L("shots.storyName")) { value in
                // In the story just made: the list is not in creation order, so its last
                // story can be another one.
                if let storyId = await store.createStory(named: value) { _ = await store.createScene(named: L("project.firstSceneName"), in: storyId) }
            }
        }
    }
}

/// Scene picker with "new scene / new story" actions: the registry's commands (Arkiv's Ny scen…
/// and Ny story…), run the menu bar's way with the story of the section.
struct ScenePicker: View {
    let session: ProjectSession
    @Environment(\.runCommand) private var runCommand
    /// The story or scene to delete: the question is `StructureDeleteDialog`'s.
    @State private var deleteRequest: StructureDeleteRequest?

    var body: some View {
        let store = session.store
        Menu {
            ForEach(store.stories) { story in
                Section(story.name) {
                    ForEach(story.sortedScenes) { scene in
                        // action: shotMenu.valjaScenIScenmenyn
                        Button {
                            store.selectedSceneId = scene.id
                        } label: {
                            if scene.id == store.selectedSceneId { Label(scene.name, systemImage: "checkmark") } else { Text(scene.name) }
                        }
                    }
                    if session.canEdit {
                        // action: command.newScene
                        Button(L("shots.newSceneIn", story.name)) { runCommand(.newScene, on: CommandSubject(story: story.id)) }
                    }
                }
            }
            if session.canEdit {
                Divider()
                // action: command.newStory
                Button(L("shots.newStory")) { runCommand(.newStory) }
                Divider()
                if let current = store.scenes.first(where: { $0.id == store.selectedSceneId }) {
                    // action: shotMenu.raderaValdScen
                    Button(L("shots.deleteSceneNamed", current.scene.name), role: .destructive) {
                        askToDelete(.scene(current.id), name: current.scene.name, fallback: L("confirm.delete.thing.scene"))
                    }
                }
                // A server with the trash takes any story (it can be restored); one from before
                // the trash only an empty one. Until the server has answered, every story is
                // listed and the answer is asked for when one is chosen.
                let onlyEmpty = store.structureTrash == .missing
                let deletable = onlyEmpty ? store.stories.filter { store.canDeleteStory($0.id) } : store.stories
                if !deletable.isEmpty {
                    Menu(onlyEmpty ? L("shots.deleteEmptyStory") : L("shots.deleteStory")) {
                        ForEach(deletable) { story in
                            // action: shotMenu.raderaBerattelse
                            Button("\(story.name)…", role: .destructive) { askToDelete(.story(story.id), name: story.name, fallback: L("confirm.delete.thing.story")) }
                        }
                    }
                }
                Divider()
                // action: command.projectTrash
                Button(L("shots.trash"), systemImage: "trash") { runCommand(.projectTrash) }
                    .accessibilityIdentifier("scenePicker.trash")
            }
        } label: {
            Label(store.selectedSceneId.map(store.sceneName) ?? L("shots.noScene"), systemImage: "film")
                .lineLimit(1)
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityIdentifier("scenePicker")
        // The new story or scene is named in the project window's sheet (`StructureNameSheet`).
        // The question, and what it says for this server: `StructureDeleteDialog`.
        .structureDeleteDialog(session: session, request: $deleteRequest)
        // Which stories the menu offers to delete depends on whether the server has the trash.
        .task { await store.checkStructureTrash() }
    }

    private func askToDelete(_ item: ProjectStore.TrashItem, name: String, fallback: String) {
        deleteRequest = StructureDeleteRequest(item: item, name: name, fallback: fallback)
    }
}

// MARK: - Timeline strip (top of canvas)

struct TimelineStrip: View {
    let session: ProjectSession
    var dropTargeted = false
    @Environment(AppSession.self) private var app
    /// Ny shot and Skapa shots av markerade are the registry's: run the menu bar's way.
    @Environment(\.runCommand) private var runCommand
    @Environment(InspectorContext.self) private var inspector
    /// Id of the shot a dragged shot would be inserted before.
    @State private var dropTarget: String?
    /// Remembered: a slim bar leaves the board free, the full strip shows every scene's shots.
    @AppStorage(TimelineStrip.collapsedKey) private var collapsed = false

    static let collapsedKey = "timelineStripCollapsed"
    /// Height of the strip, for the canvas' drop zone and fit insets.
    static func height(collapsed: Bool) -> CGFloat { collapsed ? 38 : 96 }

    var body: some View {
        let store = session.store

        HStack(spacing: 10) {
            // action: shotMenu.fallaIhopUtFilmremsan
            Button {
                withAnimation(.snappy(duration: 0.2)) { collapsed.toggle() }
            } label: {
                Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                    .font(.caption.weight(.semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(collapsed ? L("shots.strip.show.help") : L("shots.strip.minimize"))
            .accessibilityLabel(collapsed ? L("shots.strip.show") : L("shots.strip.minimize"))

            ScenePicker(session: session)
                .controlSize(collapsed ? .small : .regular)
                .help(L("shots.scenePicker.help"))

            if collapsed {
                Text(summary(store))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            } else {
                Divider().frame(height: 56)
                filmstrip(store)
            }
            toTimelineButton
                .controlSize(collapsed ? .small : .regular)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, collapsed ? 4 : 8)
        .frame(height: Self.height(collapsed: collapsed))
        .glassEffect(in: .rect(cornerRadius: collapsed ? 12 : 16))
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: collapsed ? 12 : 16)
                    .strokeBorder(Color.sparkAccent, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .overlay { Label(L("shots.dropToCreate"), systemImage: "film.stack")
                        .font(collapsed ? .callout.weight(.semibold) : .headline)
                        .padding(.horizontal, 8).padding(.vertical, collapsed ? 2 : 8)
                        .background(.thinMaterial, in: .capsule) }
            }
        }
    }

    private func summary(_ store: ProjectStore) -> String {
        let shots = store.selectedSceneId.map(store.shots(in:))?.count ?? 0
        let scenes = store.scenes.count
        if scenes == 0 { return L("shots.noScenesYet") }
        return L("shots.summary", L("shots.summary.inScene", count: shots), L("count.scenes.app", count: scenes))
    }

    @ViewBuilder
    private var toTimelineButton: some View {
        let selectedMedia = session.canvas.selectedImages
        if !selectedMedia.isEmpty, session.canEdit {
            // action: command.shotsFromSelection
            Button {
                runCommand(.shotsFromSelection)
            } label: {
                Label(L("shots.toTimeline", count: selectedMedia.count),
                      systemImage: "arrow.up.to.line")
            }
            .sparkProminentButton()
            // ⇧⌘T is Ordna › Skapa shots av markerade's: it works also while this button is not shown.
            .help(L("shots.createFromSelection.help"))
        }
    }

    /// Every scene with its shots, side by side like a filmstrip; the scene that receives
    /// new shots is highlighted, and clicking a scene's name selects it.
    private func filmstrip(_ store: ProjectStore) -> some View {
        let scenes = store.scenes
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(scenes) { ref in
                        sceneGroup(ref, store: store)
                            .id(ref.id)
                        if ref.id != scenes.last?.id { Divider().frame(height: 72) }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .onChange(of: store.selectedSceneId) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .leading) }
            }
            .onAppear {
                if let id = store.selectedSceneId { proxy.scrollTo(id, anchor: .leading) }
            }
        }
        .overlay {
            if scenes.isEmpty {
                Text(L("shots.strip.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sceneGroup(_ ref: ProjectStore.SceneRef, store: ProjectStore) -> some View {
        let shots = store.shots(in: ref.id)
        let selected = ref.id == store.selectedSceneId
        return VStack(alignment: .leading, spacing: 4) {
            // action: shotMenu.klickPaScennamnValjerScen
            Button {
                store.selectedSceneId = ref.id
            } label: {
                HStack(spacing: 4) {
                    Text(ref.scene.name)
                        .font(.caption.weight(selected ? .semibold : .regular))
                        // On the selected scene's wash (`.tint.opacity(0.10)` below): the accent for text on a wash.
                        .foregroundStyle(selected ? AnyShapeStyle(Color.sparkAccentOnWash) : AnyShapeStyle(.secondary))
                    Text("\(shots.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(selected ? L("shots.scene.selected.help", ref.scene.name, ref.story.name) : L("shots.scene.choose.help", ref.scene.name, ref.story.name))
            .accessibilityLabel(L("shots.scene.spoken", count: shots.count, ref.scene.name))
            .accessibilityAddTraits(selected ? .isSelected : [])

            HStack(spacing: 6) {
                ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                    cell(shot, number: index + 1)
                        .overlay(alignment: .leading) {
                            if dropTarget == shot.id {
                                Capsule().fill(Color.sparkAccent).frame(width: 3).offset(x: -4)
                            }
                        }
                        // action: shotMenu.filmremsanDraShot
                        .draggableWhen(session.canEdit, shot.id)
                        // action: shotMenu.filmremsanDraShot
                        .dropDestination(for: String.self) { ids, _ in
                            dropTarget = nil
                            // Reordering works within a scene; a shot from another scene stays put.
                            guard let id = ids.first, id != shot.id, store.shot(id)?.sceneId == ref.id, session.canEdit else { return false }
                            // Before this cell: the timeline's path, with the linked audio and one undo step.
                            Task { await session.moveShot(id, dropBefore: index, in: ref.id) }
                            return true
                        } isTargeted: { dropTarget = $0 ? shot.id : (dropTarget == shot.id ? nil : dropTarget) }
                }
                if session.canEdit {
                    // action: command.newShot
                    Button {
                        runCommand(.newShot, on: CommandSubject(scene: ref.id))
                    } label: {
                        Image(systemName: "plus").frame(width: shots.isEmpty ? 80 : 26, height: 54)
                    }
                    .buttonStyle(.bordered)
                    .help(L("shots.newEmptyShotIn", ref.scene.name))
                    .accessibilityLabel(L("shots.newEmptyShotIn", ref.scene.name))
                    // Dropped after the last cell: last in the scene.
                    // action: shotMenu.filmremsanSlappSistIScenen
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, store.shot(id)?.sceneId == ref.id, session.canEdit else { return false }
                        Task { await session.moveShot(id, dropBefore: shots.count, in: ref.id) }
                        return true
                    }
                } else if shots.isEmpty {
                    Text(L("board.noShots")).font(.caption).foregroundStyle(.tertiary).frame(height: 54)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(selected ? AnyShapeStyle(Color.sparkAccentFill.opacity(0.10)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
    }

    private func cell(_ shot: Shot, number: Int) -> some View {
        ShotThumbnail(shot: shot, missing: session.missingMedia, resolveURL: { app.api.resolveMediaURL($0) })
            .frame(width: 96, height: 54)
            .clipShape(.rect(cornerRadius: 6))
            .inspectedShotOutline(inspector.shotId == shot.id, cornerRadius: 6)
            .overlay(alignment: .topLeading) {
                Text("\(number)")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.65), in: .rect(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(3)
            }
            .overlay(alignment: .bottomTrailing) {
                if shot.status != .none {
                    Circle().fill(shot.status.color).frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                        .help(shot.status.title)
                        .accessibilityLabel(L("status.spoken", shot.status.title))
                        .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                // A change the server refused went back: said here, where it was made.
                if let refused = session.store.refusals.message(for: shot.id) {
                    StatusSymbol(.error, label: refused)
                        .font(.caption)
                        .padding(3)
                        .help(refused)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(SpokenValue.shot(number: number, name: shot.name)), \(shot.status.title)")
            .accessibilityAddTraits(inspector.shotId == shot.id ? [.isButton, .isSelected] : .isButton)
            // action: shotMenu.filmremsanKlickDubbelklickVisaDetaljer
            .accessibilityAction { inspector.showShot(shot.id) }
            .help(shot.description.map { L("shots.cell.help.described", shot.name, shot.status.title, $0) } ?? L("shots.cell.help", shot.name, shot.status.title))
            // action: shotMenu.filmremsanKlickDubbelklickVisaDetaljer
            .onTapGesture(count: 2) { inspector.showShot(shot.id) }
            // With the detail open, one click moves it to another shot.
            // action: shotMenu.filmremsanKlickDubbelklickVisaDetaljer
            .onTapGesture { inspector.switchShot(to: shot.id) }
            .contextMenu {
                // action: shotMenu.filmremsanKlickDubbelklickVisaDetaljer
                Button(L("board.showDetails"), systemImage: "sidebar.right") { inspector.showShot(shot.id) }
                Menu(L("board.status"), systemImage: "circle.lefthalf.filled") {
                    ForEach(ShotStatus.allCases) { status in
                        // action: shotMenu.filmremsanStatus
                        Toggle(status.title, isOn: Binding(get: { shot.status == status }, set: { on in
                            guard on, shot.status != status else { return }
                            Task { await session.updateShots([shot.id], ShotPatch(status: status)) }
                        }))
                    }
                }
                // What a reviewer may not do shows before the attempt, as on the board's cards.
                .disabled(!session.canEdit)
                // action: shotMenu.filmremsanDuplicera
                DuplicateShotButton(session: session, shotId: shot.id)
                if session.canvas.selectedImages.count == 1 {
                    // action: shotMenu.filmremsanLaggTillMarkeradBild
                    Button(L("shots.addSelectedAsTake"), systemImage: "rectangle.stack.badge.plus") {
                        Task { await session.store.addTake(from: session.canvas.selectedImages[0], to: shot.id) }
                    }
                    .disabled(!session.canEdit)
                }
                Divider()
                // action: shotMenu.filmremsanRadera
                DeleteShotButton(session: session, shotId: shot.id)
            }
    }
}

// MARK: - Storyboard

struct StoryboardView: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    /// Ny shot and Exportera PDF… are the registry's: run the menu bar's way.
    @Environment(\.runCommand) private var runCommand
    @AppStorage("storyboardColumns") private var columns = 4
    @Environment(InspectorContext.self) private var inspector
    /// Width of the board, which caps the number of columns.
    @State private var boardWidth: CGFloat = 0
    /// The scene whose header menu asked to delete it (`StructureDeleteDialog`).
    @State private var sceneDelete: StructureDeleteRequest?

    /// Narrowest a card may get: below this the image and the facts stop being readable.
    static let minimumCardWidth: CGFloat = 150

    /// The chosen number of columns, or fewer when the board is narrow (a small window with
    /// the inspector open), so that the cards never shrink to slivers.
    private var shownColumns: Int {
        guard boardWidth > 0 else { return columns }
        let fitting = Int((boardWidth - 48 + 16) / (Self.minimumCardWidth + 16))
        return max(1, min(columns, fitting))
    }

    /// The board's padding on each side of the cards.
    private static let boardPadding: CGFloat = 24

    /// How every card says that its file is gone (nil until the board has a width).
    private var markForms: MissingPanelMark.GridForms? {
        guard boardWidth > 0 else { return nil }
        return MissingPanelMark.gridForms(width: boardWidth - 2 * Self.boardPadding, columns: shownColumns, spacing: 16)
    }

    var body: some View {
        let store = session.store
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28, pinnedViews: [.sectionHeaders]) {
                ForEach(store.scenes) { ref in
                    Section {
                        let shots = store.shots(in: ref.id)
                        // Top-aligned rows: cards of different heights never float in the middle of a row.
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: shownColumns),
                                  alignment: .leading, spacing: 16) {
                            ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                                card(shot, number: index + 1)
                            }
                            if session.canEdit {
                                // action: command.newShot
                                Button {
                                    runCommand(.newShot, on: CommandSubject(scene: ref.id))
                                } label: {
                                    Color.clear
                                        .aspectRatio(16 / 9, contentMode: .fit)
                                        .frame(maxWidth: .infinity)
                                        .overlay { Label(L("shots.newShot"), systemImage: "plus").foregroundStyle(.secondary) }
                                        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10)
                                                .strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                        }
                                        .contentShape(.rect(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .help(L("shots.newShotIn", ref.scene.name))
                                .accessibilityLabel(L("shots.newShotIn", ref.scene.name))
                                .accessibilityIdentifier("storyboard.newShot.\(ref.id)")
                            }
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ref.scene.name).font(.title2.bold())
                            Text(ref.story.name).foregroundStyle(.secondary)
                            Spacer()
                            let count = store.shots(in: ref.id).count
                            Text(L("count.shots.app", count: count)).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        .background(.background)
                        // The scene's own menu: delete it (with the scene menu's question and trash).
                        // action: shotMenu.storyboardensScenrubrikRaderaScen
                        .contextMenu { DeleteSceneButton(session: session, scene: ref, request: $sceneDelete) }
                        // One thing to read (the scene, its story, its number of shots), and no control in it.
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("storyboard.scene.\(ref.id)")
                    }
                }
            }
            .padding(24)
        }
        // The pinned scene headers are opaque; the board behind them has the same colour.
        .background(.background)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boardWidth = $0 }
        .overlay {
            if store.scenes.isEmpty, !store.isLoading {
                ContentUnavailableView {
                    Label(L("shots.noScenesYet"), systemImage: "square.grid.3x2")
                } description: {
                    Text(session.canEdit
                         ? L("storyboard.empty.text")
                         : L("storyboard.empty.readOnly"))
                } actions: {
                    if session.canEdit {
                        // action: shotMenu.storyboardSkapaForstaScen
                        Button(L("storyboard.firstScene")) { Task { _ = await session.ensureFirstScene() } }
                            .sparkProminentButton()
                            .accessibilityIdentifier("storyboard.firstScene")
                    }
                }
            }
        }
        // The view's own controls sit in a bar above the cards, not in the window toolbar,
        // where their titles pushed other items into the overflow menu.
        .safeAreaInset(edge: .top, spacing: 0) {
            ModeOptionsBar {
                let shotCount = store.scenes.reduce(0) { $0 + store.shots(in: $1.id).count }
                Text(L("shots.summary", L("count.scenes.app", count: store.scenes.count), L("count.shots.app", count: shotCount)))
                    .foregroundStyle(.secondary)
                Spacer()
                // action: shotMenu.storyboardAntalKolumner
                Picker(selection: $columns) {
                    ForEach(2...6, id: \.self) { Text(L("storyboard.columns.count", count: $0)).tag($0) }
                } label: {
                    Label(L("storyboard.columns"), systemImage: "square.grid.3x2")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help(shownColumns < columns ? L("storyboard.columns.help.fits", count: shownColumns) : L("storyboard.columns.help"))
                // action: command.exportStoryboardPDF
                Button { runCommand(.exportStoryboardPDF) } label: { Label(L("storyboard.exportPDF"), systemImage: "doc.richtext") }
                    // Off with the registry's reason, as Arkiv › Exportera says it.
                    .disabled(store.scenes.isEmpty)
                    .help(store.scenes.isEmpty ? UnavailableReason.noScenes.text : L("storyboard.exportPDF.help"))
            }
        }
        .structureDeleteDialog(session: session, request: $sceneDelete)
    }

    /// One bordered unit, as on the web: image with number and status, then name, description,
    /// dialogue line and a row of facts (type, length, takes).
    private func card(_ shot: Shot, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // One form of the missing-file mark for the whole board, from the narrowest a card
            // can be: cards in a row are not all exactly as wide.
            ShotThumbnail(shot: shot, missing: session.missingMedia, markForms: markForms, resolveURL: { app.api.resolveMediaURL($0) })
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    Text("\(number)")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: .capsule)
                        .foregroundStyle(.white)
                        .padding(6)
                        .accessibilityLabel(L("shots.number.spoken", Localization.number(Double(number))))
                }
                .overlay(alignment: .topTrailing) { StatusBadge(status: shot.status, onImage: true).padding(6) }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(shot.name).font(.headline).lineLimit(2)
                if let text = shot.description, !text.isEmpty {
                    Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                if let line = shot.dialogue, !line.isEmpty {
                    Label {
                        Text(L("shots.dialogue.quoted", line)).italic().lineLimit(2)
                    } icon: {
                        Image(systemName: "text.bubble")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L("shots.dialogue.spoken", line))
                }
                let takes = shot.takes?.count ?? 0
                if shot.shotType != nil || shot.duration != nil || takes > 0 {
                    // One row when the card is wide enough; two when the inspector makes it narrow.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { typeFact(shot); otherFacts(shot, takes: takes) }
                        VStack(alignment: .leading, spacing: 4) {
                            typeFact(shot)
                            HStack(spacing: 6) { otherFacts(shot, takes: takes) }
                        }
                    }
                    .padding(.top, 2)
                }
                if let refused = session.store.refusals.message(for: shot.id) {
                    StatusLabel(.error, refused, prominent: false)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("storyboard.refused.\(shot.id)")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background.secondary)
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)) }
        .inspectedShotOutline(inspector.shotId == shot.id, cornerRadius: 10)
        .contentShape(.rect(cornerRadius: 10))
        // The cards have nothing else to click: one click shows the shot beside the board.
        // action: shotMenu.storyboardkortKlickVisaDetaljer
        .onTapGesture { inspector.showShot(shot.id) }
        .accessibilityElement(children: .combine)
        // After the combine: before it, every child got the tooltip and VoiceOver read it three times.
        .help(L("storyboard.card.help"))
        .accessibilityAddTraits(inspector.shotId == shot.id ? [.isButton, .isSelected] : .isButton)
        // action: shotMenu.storyboardkortKlickVisaDetaljer
        .accessibilityAction { inspector.showShot(shot.id) }
        .accessibilityIdentifier("storyboard.shot.\(shot.id)")
        .contextMenu {
            // action: shotMenu.storyboardkortKlickVisaDetaljer
            Button(L("board.showDetails")) { inspector.showShot(shot.id) }
            Menu(L("board.status")) {
                ForEach(ShotStatus.allCases) { status in
                    // action: shotMenu.storyboardkortStatus
                    Toggle(status.title, isOn: Binding(get: { shot.status == status }, set: { on in
                        guard on, shot.status != status else { return }
                        Task { await session.updateShots([shot.id], ShotPatch(status: status)) }
                    }))
                }
            }
            .disabled(!session.canEdit)
            // action: shotMenu.storyboardkortDuplicera
            DuplicateShotButton(session: session, shotId: shot.id)
            Divider()
            // action: shotMenu.storyboardkortRadera
            DeleteShotButton(session: session, shotId: shot.id)
        }
    }

    @ViewBuilder private func typeFact(_ shot: Shot) -> some View {
        if let type = shot.shotType { fact(type.title, icon: "camera") }
    }

    @ViewBuilder private func otherFacts(_ shot: Shot, takes: Int) -> some View {
        if let d = shot.duration {
            fact(L("shots.seconds.short", Localization.number(d, fractionDigits: 0...1)), icon: "clock")
        }
        if takes > 0 { fact(L("shots.takes.count", count: takes), icon: "square.stack", tinted: true) }
    }

    private func fact(_ text: String, icon: String, tinted: Bool = false) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(tinted ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
            .background(tinted ? AnyShapeStyle(Color.sparkAccent.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .rect(cornerRadius: 5))
    }
}

// MARK: - Shot list

struct ShotListView: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    /// Ny shot is the registry's: run the menu bar's way.
    @Environment(\.runCommand) private var runCommand
    @State private var selection = RowSelection()
    @State private var sorting: Sorting?
    @State private var onlySelectedScene = false
    /// The scene whose header menu asked to delete it (`StructureDeleteDialog`).
    @State private var sceneDelete: StructureDeleteRequest?
    @Environment(InspectorContext.self) private var inspector
    /// Table or status board (kanban), remembered.
    @AppStorage("shotListLayout") private var layout = ShotListLayout.table

    enum ShotListLayout: String { case table, board }

    struct Row: Identifiable {
        var shot: Shot
        var number: Int
        var sceneName: String
        var sceneIndex: Int
        var id: String { shot.id }
        var name: String { shot.name }
        var statusOrder: Int { ShotStatus.allCases.firstIndex(of: shot.status) ?? 0 }
        var duration: Double { shot.duration ?? 0 }
        /// Shots without a deadline sort last.
        var dueOrder: Date { shot.dueDate ?? .distantFuture }
        var position: Int { sceneIndex * 100_000 + number }
    }

    /// One section per scene, in scene order. Sorting a column sorts within each scene.
    struct Group: Identifiable {
        var id: String
        var title: String
        var rows: [Row]
    }

    var groups: [Group] {
        let store = session.store
        var result: [Group] = []
        for (sceneIndex, ref) in store.scenes.enumerated() {
            if onlySelectedScene, ref.id != store.selectedSceneId { continue }
            let rows = store.shots(in: ref.id).enumerated().map { i, shot in
                Row(shot: shot, number: i + 1, sceneName: ref.scene.name, sceneIndex: sceneIndex)
            }
            guard !rows.isEmpty else { continue }
            result.append(Group(id: ref.id, title: "\(ref.scene.name) · \(ref.story.name)",
                                rows: sorting?.sorted(rows) ?? rows))
        }
        return result
    }

    var body: some View {
        let store = session.store
        let groups = groups
        SwiftUI.Group {
            if layout == .board {
                ShotBoardView(session: session, onlySelectedScene: onlySelectedScene)
            } else {
                // Built anew when the first shot arrives: the table otherwise keeps the empty
                // table's row height for it and cuts the row off.
                table(groups).id(groups.isEmpty)
            }
        }
        .structureDeleteDialog(session: session, request: $sceneDelete)
        .safeAreaInset(edge: .top, spacing: 0) {
            ModeOptionsBar {
                let count = groups.reduce(0) { $0 + $1.rows.count }
                Text(L("count.shots.app", count: count)).foregroundStyle(.secondary)
                Spacer()
                Text(layout == .board ? L("shotList.dragHint") : L("shotList.doubleClickHint"))
                    .foregroundStyle(.tertiary).lineLimit(1)
                // action: shotMenu.shotlistanTabellEllerTavla
                Picker(L("upscaleCompare.view"), selection: $layout) {
                    Label(L("shotList.view.table"), systemImage: "tablecells").tag(ShotListLayout.table)
                        .accessibilityIdentifier("shotList.layout.table")
                    Label(L("shotList.view.board"), systemImage: "rectangle.split.3x1").tag(ShotListLayout.board)
                        .accessibilityIdentifier("shotList.layout.board")
                }
                .sparkSegmented()
                .labelsHidden()
                .fixedSize()
                .help(L("shotList.view.help"))
                .accessibilityValue(layout == .board ? L("shotList.view.board") : L("shotList.view.table"))
                .accessibilityIdentifier("shotList.layout")
                // action: shotMenu.shotlistanBaraValdScen
                Toggle(isOn: $onlySelectedScene) { Label(L("shotList.onlySelectedScene"), systemImage: "line.3.horizontal.decrease.circle") }
                    .toggleStyle(.button)
                    .help(L("shotList.onlySelectedScene.help"))
            }
        }
        .overlay {
            if groups.isEmpty, !store.isLoading {
                ContentUnavailableView {
                    Label(L("shotList.empty"), systemImage: "list.bullet.rectangle")
                } description: {
                    Text(onlySelectedScene ? L("shotList.empty.scene")
                         : L("shotList.empty.text"))
                } actions: {
                    if session.canEdit, !onlySelectedScene {
                        // action: command.newShot
                        Button(L("shots.newShot")) { runCommand(.newShot) }
                        .sparkProminentButton()
                        .accessibilityIdentifier("shotList.firstShot")
                    }
                }
            }
        }
    }

    /// A column that can be sorted by: its header is a button.
    enum SortColumn: String { case number, name, status, length, deadline }
    struct Sorting: Equatable {
        var column: SortColumn
        var ascending = true

        func sorted(_ rows: [Row]) -> [Row] {
            // A stable sort: rows that compare equal keep the scene's own order.
            let ordered = rows.enumerated().sorted { a, b in
                let (x, y) = (a.element, b.element)
                let order: ComparisonResult = switch column {
                case .number: Self.compare(x.position, y.position)
                case .name: x.name.localizedStandardCompare(y.name)
                case .status: Self.compare(x.statusOrder, y.statusOrder)
                case .length: Self.compare(x.duration, y.duration)
                case .deadline: Self.compare(x.dueOrder, y.dueOrder)
                }
                if order == .orderedSame { return a.offset < b.offset }
                return (order == .orderedAscending) == ascending
            }
            return ordered.map(\.element)
        }

        private static func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
        }
    }

    /// First click: ascending; second: descending; third: back to the scene's own order.
    private func sort(by column: SortColumn) {
        if sorting?.column != column { sorting = Sorting(column: column) }
        else if sorting?.ascending == true { sorting?.ascending = false }
        else { sorting = nil }
    }

    /// The rows are a lazy stack and not a `Table`: a table builds the rows below the fold
    /// again for every question accessibility asks (see `LazySectionRows`), and a reading of
    /// this list took a minute. Only the rows near the visible part exist.
    private func table(_ groups: [Group]) -> some View {
        let order = groups.flatMap { $0.rows.map(\.id) }
        // The header and the rows are the same columns (`ShotListCells`), placed
        // for the width they really have, so a row always fills the list: nothing is measured
        // and handed down. The list is as wide as its place: in a narrow window the columns
        // give way together down to their smallest widths (`ShotListColumns.metrics`), and
        // only below that does it keep the narrowest width and scroll sideways.
        let list = VStack(spacing: 0) {
            header()
            Divider()
            ScrollViewReader { proxy in
                LazySectionRows(groups, rows: \.rows) { group in
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, ShotListColumns.edge)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .background(.bar)
                        .accessibilityAddTraits(.isHeader)
                        .contextMenu {
                            if let scene = session.store.scenes.first(where: { $0.id == group.id }) {
                                // action: shotMenu.shotlistansScenrubrikRaderaScen
                                DeleteSceneButton(session: session, scene: scene, request: $sceneDelete)
                            }
                        }
                        .accessibilityIdentifier("shotList.scene.\(group.id)")
                } row: { row in
                    ShotListRow(row: row, session: session, selected: selection.selected.contains(row.id),
                                select: { command, shift in selection.click(row.id, order: order, command: command, shift: shift) },
                                targets: { selection.selected.contains(row.id) ? selection.selected : [row.id] })
                }
                .focusable()
                .focusEffectDisabled()
                // action: shotMenu.shotlistanMarkeraRader
                .onMoveCommand { direction in
                    let step = direction == .up ? -1 : direction == .down ? 1 : 0
                    guard step != 0, let id = selection.move(step, order: order) else { return }
                    proxy.scrollTo(id)
                }
                // action: shotMenu.shotlistanOppnaDetalj
                .onKeyPress(.return) {
                    guard selection.selected.count == 1, let id = selection.selected.first else { return .ignored }
                    inspector.showShot(id)
                    return .handled
                }
            }
        }
        return ViewThatFits(in: .horizontal) {
            list.frame(minWidth: ShotListColumns.minimumWidth, idealWidth: ShotListColumns.minimumWidth, maxWidth: .infinity,
                       maxHeight: .infinity, alignment: .top)
            ScrollView(.horizontal) {
                list.frame(width: ShotListColumns.minimumWidth).frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("command.modeShotList"))
        .accessibilityIdentifier("shotList.table")
        // The row of the shot in the inspector is the selected one, and with the detail open,
        // selecting another row moves the inspector to it.
        .onChange(of: selection.selected) { _, ids in
            if ids.count == 1, let id = ids.first { inspector.switchShot(to: id) }
        }
        .onChange(of: inspector.shotId, initial: true) { _, id in
            if let id, selection.selected != [id] { selection = RowSelection(selected: [id], anchor: id) }
        }
        .onChange(of: order) { _, new in selection.keep(only: new) }
    }

    /// The header row: the same columns as every row (`ShotListCells`), with a title each.
    private func header() -> some View {
        ShotListCells(height: 26) { column in
            switch column {
            case .number: headerCell("#", sort: .number, spoken: L("shotList.column.number"))
            case .picture: headerCell(L("shotList.column.image"))
            case .name: headerCell(L("common.name"), sort: .name)
            case .type: headerCell(L("common.type"))
            case .status: headerCell(L("board.status"), sort: .status)
            case .length: headerCell(L("promptInfo.length"), sort: .length)
            case .deadline: headerCell(L("dueDate.label"), sort: .deadline)
            case .description: headerCell(L("shotList.column.description"))
            case .dialogue: headerCell(L("shotList.column.dialogue"))
            }
        }
        .frame(height: 26)
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .background(.bar)
    }

    /// A column's title; it fills the column's slot (the slot has the column's width).
    @ViewBuilder
    private func headerCell(_ title: String, sort column: SortColumn? = nil, spoken: String? = nil) -> some View {
        if let column {
            let sorted: Bool? = sorting?.column == column ? sorting?.ascending : nil
            // action: shotMenu.shotlistanSorteraPaKolumn
            Button { sort(by: column) } label: {
                HStack(spacing: 3) {
                    Text(title).lineLimit(1)
                    if let sorted { Image(systemName: sorted ? "chevron.up" : "chevron.down").imageScale(.small) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 26)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(L("shotList.sort.help", (spoken ?? title).lowercased()))
            .accessibilityLabel(L("shotList.sort.spoken", (spoken ?? title).lowercased()))
            .accessibilityValue(sorted == true ? L("shotList.sort.ascending") : sorted == false ? L("shotList.sort.descending") : L("shotList.sort.none"))
            .accessibilityIdentifier("shotList.sort.\(column.rawValue)")
        } else {
            Text(title).lineLimit(1)
        }
    }
}

/// One row of the shot list: the same cells the table had, in the columns' widths.
private struct ShotListRow: View {
    let row: ShotListView.Row
    let session: ProjectSession
    let selected: Bool
    /// A click on the row (with ⌘ or ⇧ held).
    let select: (_ command: Bool, _ shift: Bool) -> Void
    /// The rows a menu choice applies to: the selection when this row is part of it.
    let targets: () -> Set<String>
    @Environment(AppSession.self) private var app
    @Environment(InspectorContext.self) private var inspector

    var body: some View {
        ShotListCells { column in cell(column) }
        .frame(height: ShotListColumns.rowHeight)
        .background {
            // What is not a field or a menu is the row itself: a click selects, two open the detail.
            Rectangle()
                .fill(selected ? AnyShapeStyle(Color(nsColor: .unemphasizedSelectedContentBackgroundColor)) : AnyShapeStyle(.clear))
                .contentShape(.rect)
                // action: shotMenu.shotlistanOppnaDetalj
                .gesture(TapGesture(count: 2).onEnded { inspector.showShot(row.id) })
                // action: shotMenu.shotlistanMarkeraRader
                .simultaneousGesture(TapGesture().onEnded {
                    let flags = NSEvent.modifierFlags
                    select(flags.contains(.command), flags.contains(.shift))
                })
        }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .contextMenu {
            let ids = targets()
            if ids.count == 1 {
                // action: shotMenu.shotlistanOppnaDetalj
                Button(L("board.showDetails")) { inspector.showShot(row.id) }
                // action: shotMenu.shotlistanDuplicera
                DuplicateShotButton(session: session, shotId: row.id)
            }
            Menu(L("board.status")) {
                ForEach(ShotStatus.allCases) { status in
                    // The marked rows in one step: one ⌘Z takes them all back.
                    // action: shotMenu.shotlistanStatusForFleraRader
                    Button(status.title) { Task { await session.updateShots(Array(ids), ShotPatch(status: status)) } }
                }
            }
            .disabled(!session.canEdit)
            // One shot at a time, like the timeline: each delete is its own undo step.
            if ids.count == 1 {
                Divider()
                // action: shotMenu.shotlistanRadera
                DeleteShotButton(session: session, shotId: row.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(SpokenValue.shot(number: row.number, name: row.shot.name)), \(row.sceneName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        // action: shotMenu.shotlistanMarkeraRader
        .accessibilityAction(named: L("shotList.selectAction")) { select(false, false) }
        // action: shotMenu.shotlistanOppnaDetalj
        .accessibilityAction(named: L("board.showDetails")) { inspector.showShot(row.id) }
        .accessibilityIdentifier("shotList.row.\(row.id)")
    }

    /// The row's cell in `column`. A text field is only as wide as its text (`HugsItsText`),
    /// so the rest of its column is the row: a double click there opens the detail, and a
    /// double click in the field marks a word.
    @ViewBuilder
    private func cell(_ column: ShotListColumn) -> some View {
        let store = session.store
        switch column {
        case .number:
            Text("\(row.number)").monospacedDigit().foregroundStyle(.secondary)
                .allowsHitTesting(false)
        case .picture:
            ShotThumbnail(shot: row.shot, missing: session.missingMedia, resolveURL: { app.api.resolveMediaURL($0) })
                .frame(width: 64, height: 36)
                .clipShape(.rect(cornerRadius: 4))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .name:
            HStack(spacing: 4) {
                if let refused = session.store.refusals.message(for: row.id) {
                    StatusSymbol(.error, label: refused).help(refused)
                }
                HugsItsText {
                    // action: shotMenu.shotlistanNamn
                    EditableText(text: row.shot.name, editable: session.canEdit, accessibilityName: L("shotList.shotName")) { value in
                        Task { await session.updateShots([row.id], ShotPatch(name: value)) }
                    }
                }
            }
        case .type:
            // action: shotMenu.shotlistanShottyp
            Picker(L("common.type"), selection: Binding(
                get: { row.shot.shotType },
                set: { value in Task { await session.updateShots([row.id], ShotPatch(shotType: value)) } })) {
                Text("–").tag(ShotType?.none)
                ForEach(ShotType.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .labelsHidden()
            .disabled(!session.canEdit)
        case .status:
            // action: shotMenu.shotlistanStatus
            Picker(L("board.status"), selection: Binding(
                get: { row.shot.status },
                set: { value in Task { await session.updateShots([row.id], ShotPatch(status: value)) } })) {
                ForEach(ShotStatus.allCases) { status in
                    Label {
                        Text(status == .none ? "–" : status.title)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(status.color)
                    }
                    .tag(status)
                }
            }
            .labelsHidden()
            .disabled(!session.canEdit)
        case .length:
            HugsItsText(minimum: 36) {
                // "abc" is no length: a red frame and the help, and nothing is saved (it used to look saved).
                // action: shotMenu.shotlistanLangd
                EditableText(text: row.shot.duration.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "",
                             editable: session.canEdit, accessibilityName: L("shotList.length.spoken", row.shot.name),
                             validate: { ShotLengthText.validate($0) }) { value in
                    // A new length moves the later shots' linked audio: one undo step (ShotLengthEditor).
                    if case .seconds(let seconds) = ShotLengthText.parse(value) { Task { await session.setShotLength(row.id, to: seconds) } }
                }
                .monospacedDigit()
            }
        case .deadline:
            ShotDueDateLabel(shot: row.shot, font: .callout)
                .allowsHitTesting(false)
        case .description:
            HugsItsText {
                // action: shotMenu.shotlistanBeskrivning
                EditableText(text: row.shot.description ?? "", editable: session.canEdit, accessibilityName: L("shotList.description.spoken", row.shot.name)) { value in
                    Task { await session.updateShots([row.id], ShotPatch(description: value)) }
                }
            }
        case .dialogue:
            HugsItsText {
                // action: shotMenu.shotlistanRepliker
                EditableText(text: row.shot.dialogue ?? "", editable: session.canEdit, accessibilityName: L("shotList.dialogue.spoken", row.shot.name)) { value in
                    Task { await session.updateShots([row.id], ShotPatch(dialogue: value)) }
                }
            }
        }
    }
}

/// A text cell that commits on ⏎ or when focus leaves, and only if the value changed. Esc gives
/// back what is stored, and the focus leaving afterwards saves nothing (`FieldDraft`); while the
/// text is changed the field has Esc before the inspector (`FieldEditing`).
struct EditableText: View {
    let text: String
    var editable = true
    var placeholder = ""
    /// What the cell holds, for VoiceOver – so empty cells need no placeholder text.
    var accessibilityName: String?
    /// A visible field border, for fields outside tables (where a plain field reads as a label).
    var bordered = false
    /// Why the text cannot be saved (nil: it can): a red frame, the reason as help and for
    /// VoiceOver, and nothing is saved; Esc and an empty field go back to what is stored.
    var validate: ((String) -> String?)? = nil
    /// Told what is typed while it differs from what is stored (nil when it does not), before it
    /// is committed: the shot inspector keeps it to save when it is left mid-edit.
    var onType: ((String?) -> Void)? = nil
    let commit: (String) -> Void
    @State private var draft = FieldDraft(original: "")
    @State private var editingId = UUID()
    @FocusState private var focused: Bool

    var body: some View {
        field
            .disabled(!editable)
            .focused($focused)
            .onAppear { draft = FieldDraft(original: text) }
            .onChange(of: text) { _, new in draft.follow(new, focused: focused) }
            .onChange(of: draft) { _, new in onType?(new.isEditing ? new.text : nil) }
            .onSubmit(save)
            .onExitCommand { draft.cancel() }
            .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
            .reportsFieldEditing(focused && draft.isEditing, id: editingId)
            .overlay {
                if invalid != nil {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(StatusKind.error.color, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .help(invalid ?? "")
            .accessibilityHint(invalid ?? "")
    }

    private var invalid: String? { validate?(draft.text) }

    @ViewBuilder
    private var field: some View {
        // An explicit (possibly empty) prompt: without one the field shows its accessibility name as a
        // placeholder, truncated in narrow cells ("Längd i…").
        // `.labelsHidden()` hides the title from the eye only: it stays the field's spoken name, and a
        // second `.accessibilityLabel` would be read as well (Namn").
        let base = TextField(accessibilityName ?? placeholder, text: $draft.text, prompt: Text(placeholder))
            .followsAccessibilityValue($draft.text)
            .labelsHidden()
            .lineLimit(1)
            .truncationMode(.tail)
        if bordered, editable { base.textFieldStyle(.roundedBorder) } else { base.textFieldStyle(.plain) }
    }

    private func save() {
        guard let value = draft.commitValue else { return }
        if validate?(value) != nil { return }
        // An empty value where a check applies goes back to what is stored.
        if validate != nil, value.isEmpty { draft.cancel(); return }
        draft.committed()
        if value != text { commit(value) }
    }
}

// MARK: - Shot detail

/// A shot's detail in the project inspector. Edits are saved as you go (a moment after the
/// last change, and when you move to another shot or close), like the cells of the shot list.
struct ShotInspector: View {
    let session: ProjectSession
    let shotId: String
    var escCloses = true
    /// Moves the inspector to another shot (previous/next, a new duplicate).
    var show: ((String) -> Void)?
    let close: () -> Void
    @Environment(AppSession.self) private var app
    /// The edited copy while there are unsaved changes; nil when the store's shot is shown.
    @State private var draft: Shot?
    /// What is typed in Length and not yet committed (nil: nothing). Kept beside the draft, not in
    /// it, so typing never starts the save that redraws the field (I9); saved when the inspector
    /// is left mid-edit (`save(leaving:)`).
    @State private var typedLength: String?
    /// The clip whose takes are shown (nil: the first).
    @State private var selectedClipId: String?
    @State private var pendingTakeDelete: Take?
    @State private var members: [ProjectMember] = []
    @State private var takeDropTargeted = false
    @State private var actionError: String?
    @State private var busy = false
    /// The project's mode, shared with `ProjectScreen`: "use as reference" goes to the canvas.
    @AppStorage private var projectMode: String

    init(session: ProjectSession, shotId: String, escCloses: Bool = true, show: ((String) -> Void)? = nil,
         close: @escaping () -> Void) {
        self.session = session
        self.shotId = shotId
        self.escCloses = escCloses
        self.show = show
        self.close = close
        _projectMode = AppStorage(wrappedValue: "canvas", "projectMode.\(session.project.id)")
    }

    var body: some View {
        let store = session.store
        if let original = store.shot(shotId) {
            let binding = Binding(get: { draft ?? original }, set: { draft = $0 == original ? nil : $0 })
            VStack(spacing: 0) {
                InspectorHeader(escCloses: escCloses, close: close) {
                    InspectorTitle(title: original.name.isEmpty ? L("shotInspector.title") : original.name,
                                   subtitle: store.sceneName(original.sceneId))
                } accessory: {
                    headerActions(original)
                }
                Divider()
                if let refused = store.refusals.message(for: shotId) {
                    HStack(spacing: 8) {
                        StatusLabel(.error, refused, prominent: false)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        // action: chrome.stangUtanAndring
                        Button(L("common.close"), systemImage: "xmark") { store.refusals.clear(shotId) }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                            .accessibilityIdentifier("inspector.shot.refused.close")
                    }
                    .font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("inspector.shot.refused")
                }
                Form {
                    previewSection(original, status: binding.wrappedValue.status)
                    ShotGenerateSection(session: session, shot: original) { save(); projectMode = "canvas" }
                    Section {
                        // action: shotInspector.namn
                        FormTextField(L("common.name"), text: binding.name, width: nil)
                        // action: shotInspector.status
                        Picker(L("board.status"), selection: binding.status) {
                            ForEach(ShotStatus.allCases) { Text($0.title).tag($0) }
                        }
                        // action: shotInspector.prioritet
                        Picker(L("board.priority"), selection: Binding(get: { ShotPriority(binding.wrappedValue.priority) },
                                                               set: { binding.wrappedValue.priority = $0.rawValue })) {
                            ForEach(ShotPriority.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("inspector.shot.priority")
                        // action: shotInspector.ansvarig
                        assigneePicker(binding)
                        ShotDueDateField(shot: binding)
                        // action: shotInspector.shottyp
                        Picker(L("common.type"), selection: binding.shotType) {
                            Text("–").tag(ShotType?.none)
                            ForEach(ShotType.allCases) { Text($0.title).tag(Optional($0)) }
                        }
                        HStack {
                            // action: shotInspector.langd
                            lengthField(binding)
                            // action: shotInspector.anpassaLangdenTillVideon
                            fitToVideoButton(original)
                        }
                    }
                    Section(L("shots.cameraMovement")) {
                        // action: shotInspector.kamerarorelse
                        FormTextArea(nil, text: binding.cameraMovement.orEmpty, prompt: L("shots.cameraMovement.placeholder"), lines: 1...3,
                                     accessibilityName: L("shots.cameraMovement"))
                    }
                    Section(L("shotList.column.description")) {
                        // action: shotInspector.beskrivning
                        FormTextArea(nil, text: binding.description.orEmpty, prompt: L("shots.description.placeholder"), lines: 3...8,
                                     accessibilityName: L("shotList.column.description"))
                    }
                    Section(L("shotList.column.dialogue")) {
                        // action: shotInspector.repliker
                        FormTextArea(nil, text: binding.dialogue.orEmpty, prompt: L("shots.dialogue.placeholder"), lines: 2...8,
                                     accessibilityName: L("shotList.column.dialogue"))
                    }
                    if original.hasMultipleClips {
                        Section(L("shots.clips")) {
                            ShotClipsSection(session: session, shot: original, selectedClipId: $selectedClipId)
                        }
                    }
                    takesSection(original)
                    // action: shotInspector.filmensTranskriptLasaRattaRadera
                    filmTranscriptSection(original)
                    Section(L("shots.comments")) {
                        CommentsSection(api: session.api, drafts: session.drafts, targetType: "shot", targetId: shotId,
                                        workspaceId: session.project.workspaceId, currentUserId: session.userId)
                    }
                    Section(L("shots.references")) {
                        ReferencePinsSection(session: session, shotId: shotId)
                    }
                }
                .formStyle(.grouped)
                .disabled(!session.canEdit)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("inspector.shot")
            .task(id: draft) {
                guard draft != nil else { return }
                try? await Task.sleep(for: .milliseconds(700))
                // Saved outside this task: the next keystroke cancels it, and must not cancel a request.
                // Never with a length that is still being typed (`typedLength`).
                if !Task.isCancelled { save(leaving: false) }
            }
            // action: shotInspector.lasaProjektetsMedlemmarForAnsvarig
            .task { members = (try? await session.api.projectMembers(session.project.id)) ?? [] }
            .onDisappear { save() }
            .confirmDelete($pendingTakeDelete, title: { L("shots.take.delete.title", Localization.number(Double($0.version))) },
                           message: L("shots.take.delete.message")) { take in
                Task { if await !session.store.deleteTake(take) { actionError = session.store.lastError } }
            }
        } else {
            VStack(spacing: 0) {
                InspectorHeader(escCloses: escCloses, close: close) { InspectorTitle(title: L("shotInspector.title")) }
                Divider()
                ContentUnavailableView(L("shots.gone"), systemImage: "film")
                    .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: Header

    @ViewBuilder
    private func headerActions(_ shot: Shot) -> some View {
        let previous = session.store.neighbour(of: shot.id, offset: -1)
        let next = session.store.neighbour(of: shot.id, offset: 1)
        HStack(spacing: 2) {
            // action: shotInspector.foregaendeNastaShot
            Button(L("shotInspector.previous"), systemImage: "chevron.up") { if let previous { save(); show?(previous.id) } }
                .disabled(previous == nil || show == nil)
                .help(previous.map { L("shotInspector.previous.named", $0.name) } ?? L("shotInspector.first"))
                .accessibilityIdentifier("inspector.shot.previous")
            // action: shotInspector.foregaendeNastaShot
            Button(L("shotInspector.next"), systemImage: "chevron.down") { if let next { save(); show?(next.id) } }
                .disabled(next == nil || show == nil)
                .help(next.map { L("shotInspector.next.named", $0.name) } ?? L("shotInspector.last"))
                .accessibilityIdentifier("inspector.shot.next")
            Menu {
                // action: shotInspector.duplicera
                Button(L("board.duplicate"), systemImage: "plus.square.on.square") { duplicate(shot) }
                    .disabled(!session.canEdit || busy)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("shotInspector.more"))
            .accessibilityLabel(L("shotInspector.more"))
            .accessibilityIdentifier("inspector.shot.more")
        }
        .labelStyle(.iconOnlyHitTarget)
        .buttonStyle(.borderless)
    }

    private func duplicate(_ shot: Shot) {
        save()
        busy = true
        Task {
            defer { busy = false }
            if let copy = await session.duplicateShot(shot.id) { show?(copy.id) } else { actionError = session.store.lastError }
        }
    }

    // MARK: Preview

    /// The media shown at the top: the selected take's video playing (with sound), or its picture.
    @ViewBuilder
    private func previewSection(_ shot: Shot, status: ShotStatus) -> some View {
        let take = shot.selectedTake
        if let gone = session.missingMedia.availability(of: take?.asset) {
            // The take's file is not on the server: say so instead of playing black.
            Section {
                MissingMediaPlaceholder(availability: gone, isVideo: take?.isVideo ?? false, resolveURL: { app.api.resolveMediaURL($0) })
                    .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 260)
            }
        } else if let take, take.isVideo, let url = take.asset.flatMap({ app.api.resolveMediaURL($0.url) }) {
            Section {
                // action: shotInspector.spelaValdTakeMedLjud
                ShotVideoPreview(url: url)
                    .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 220)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) { StatusBadge(status: status, onImage: true).padding(8) }
            }
        } else if let url = Self.imagePath(shot).flatMap({ app.api.resolveMediaURL($0) }), !ShotThumbnail.isVideo(url) {
            Section {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() }
                    else if phase.error != nil { Image(systemName: "photo").font(.title).foregroundStyle(.secondary) }
                    else { ProgressView() }
                }
                .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 200)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .topTrailing) { StatusBadge(status: status, onImage: true).padding(8) }
                .accessibilityLabel(L("shotInspector.image"))
            }
        }
    }

    /// Sets the shot's length to the selected video take's (single-clip shots; clips have their own).
    @ViewBuilder
    private func fitToVideoButton(_ shot: Shot) -> some View {
        if !shot.hasMultipleClips, let take = shot.selectedTake, take.isVideo,
           let url = take.asset.flatMap({ app.api.resolveMediaURL($0.url) }) {
            // action: shotInspector.anpassaLangdenTillVideon
            Button(L("shotInspector.fitToVideo"), systemImage: "arrow.left.and.right") {
                Task {
                    guard let seconds = await mediaDuration(of: url) else { actionError = L("clips.durationFailed"); return }
                    save()
                    await session.setShotLength(shot.id, to: seconds)
                    if let clip = shot.sortedClips.first, (clip.clipStartOffset ?? 0) > 0 {
                        await session.store.updateClip(clip.id, ClipPatch(clipStartOffset: 0))
                    }
                }
            }
            .labelStyle(.iconOnlyHitTarget)
            .buttonStyle(.borderless)
            .help(L("shotInspector.fitToVideo.help"))
            .accessibilityIdentifier("inspector.shot.fitToVideo")
        }
    }

    @ViewBuilder
    private func assigneePicker(_ binding: Binding<Shot>) -> some View {
        let current = binding.wrappedValue.assigneeId
        // action: shotInspector.ansvarig
        Picker(L("shotInspector.assignee"), selection: Binding(get: { current }, set: { binding.wrappedValue.assigneeId = $0 })) {
            Text(L("shotInspector.assignee.none")).tag(String?.none)
            ForEach(members) { member in
                Text(member.user.displayName).tag(Optional(member.user.id))
            }
            if let current, !members.contains(where: { $0.user.id == current }) {
                Text(L("shotInspector.assignee.unknown")).tag(Optional(current))
            }
        }
        .disabled(members.isEmpty && current == nil)
        .help(members.isEmpty ? L("shotInspector.assignee.noMembers") : L("shotInspector.assignee.help"))
        .accessibilityIdentifier("inspector.shot.assignee")
    }

    // MARK: Takes

    /// The clip whose takes are shown: the chosen one, else the first.
    private func activeClip(_ shot: Shot) -> Clip? {
        let clips = shot.sortedClips
        return clips.first { $0.id == selectedClipId } ?? clips.first
    }

    private func takes(_ shot: Shot) -> [Take] {
        guard shot.hasMultipleClips, let clip = activeClip(shot) else {
            return (shot.takes ?? []).sorted { $0.version < $1.version }
        }
        return shot.takes(for: clip)
    }

    /// The chosen take's film has its own sound's transcript (the take's asset): shown, searched
    /// and corrected as a clip's is (`TranscriptSection`).
    @ViewBuilder
    private func filmTranscriptSection(_ shot: Shot) -> some View {
        if let chosen = takes(shot).first(where: \.isSelected), chosen.isVideo, let id = chosen.asset?.id {
            TranscriptSection(film: id, name: chosen.asset?.filename ?? "",
                              context: .init(api: session.api, projectId: session.project.id, canEdit: session.canEdit, undoManager: session.undo.shots))
        }
    }

    @ViewBuilder
    private func takesSection(_ shot: Shot) -> some View {
        let list = takes(shot)
        let clip = shot.hasMultipleClips ? activeClip(shot) : nil
        let clipLabel = clip.flatMap { c in ClipLayout.segments(for: shot, shotDuration: shot.duration ?? TimelineLayout.defaultShotDuration).first { $0.clip?.id == c.id }?.label }
        Section {
            if list.isEmpty {
                Text(L("shots.takes.empty"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        // action: shotInspector.lasaEnShotsTakesOch
                        ForEach(list) { take in takeCell(take, shot: shot) }
                    }
                }
                // The chosen take is an HDR film: shown here and rendered in SDR (`HDRVideo`).
                if let chosen = list.first(where: \.isSelected), chosen.hdrKind(resolveURL: { app.api.resolveMediaURL($0) }) != nil {
                    StatusLabel(.info, HDRVideo.notice(serverToneMaps: app.serverInfo?.hdrToSdr), prominent: false)
                        .font(.caption)
                        .accessibilityIdentifier("inspector.shot.take.hdr")
                }
            }
            if session.canvas.selectedImages.count == 1, let node = session.canvas.selectedImages.first, let url = node.url {
                // action: shotInspector.laggTillMarkeradCanvasbildSom
                Button(L("shots.addCanvasImageAsTake"), systemImage: "rectangle.stack.badge.plus") {
                    Task {
                        if await !session.store.addTake(url: url, thumbnailUrl: node.thumbnailUrl,
                                                        filename: node.data["filename"]?.stringValue,
                                                        to: shot.id, clipId: clip?.id) {
                            actionError = session.store.lastError
                        }
                    }
                }
                .accessibilityIdentifier("inspector.shot.addTakeFromCanvas")
            }
            if let actionError { StatusLabel(.error, actionError).font(.caption) }
        } header: {
            Text(clipLabel.map { L("shots.takes.header.clip", $0) } ?? L("shots.takes.header"))
        } footer: {
            if !list.isEmpty { Text(L("shots.takes.footer")).font(.caption) }
        }
        // action: shotInspector.slappaFilerFranFinderSom
        .dropDestination(for: URL.self) { urls, _ in
            addTakes(from: urls, to: shot, clipId: clip?.id)
            return session.canEdit
        } isTargeted: { takeDropTargeted = $0 }
        .listRowBackground(takeDropTargeted ? Color.sparkAccent.opacity(0.15) : nil)
    }

    /// Media files dropped from Finder: uploaded, then added as takes (the last one selected).
    private func addTakes(from urls: [URL], to shot: Shot, clipId: String?) {
        let files = urls.filter { APIClient.uploadMimeType(for: $0) != nil }
        guard session.canEdit, !files.isEmpty else {
            actionError = L("shots.takes.unsupported")
            return
        }
        Task {
            do {
                // The user's own files, new in the project: the server's setting on analysis applies.
                let uploaded = try await session.api.upload(files: files, workspaceId: session.project.workspaceId,
                                                            projectId: session.project.id, as: .newMaterial)
                // An HDR film among them: the notice above the project says it is shown and rendered in SDR.
                session.noteUploadedHDR(uploaded)
                for file in uploaded {
                    if await !session.store.addTake(url: file.url, filename: file.filename, to: shot.id, clipId: clipId) {
                        actionError = session.store.lastError
                        return
                    }
                }
                actionError = nil
            } catch { actionError = UserFacingError.message(for: error) }
        }
    }

    /// The image shown at the top: the selected take, else the shot's thumbnail.
    static func imagePath(_ shot: Shot) -> String? {
        shot.selectedTake?.asset?.url ?? shot.selectedTake?.asset?.thumbnailUrl ?? shot.thumbnailUrl
    }

    private func takeCell(_ take: Take, shot: Shot) -> some View {
        // action: shotInspector.valjaTake
        Button {
            Task { await session.store.selectTake(take) }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Rectangle().fill(.quaternary)
                    // A take whose file is gone says so in the picker too (the sign on its thumbnail, or
                    // in its place when nothing is left); the missing original is never asked for.
                    let gone = session.missingMedia.availability(of: take)
                    PanelThumbnail(availability: gone, shown: take.stillPath, resolveURL: { app.api.resolveMediaURL($0) }) { Color.clear }
                    if take.isVideo, gone != .missing {
                        Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.white).shadow(radius: 2)
                    }
                }
                .overlay(alignment: .topLeading) {
                    // An HDR film: the words are in the take's label and help (`HDRVideo.notice`).
                    if take.hdrKind(resolveURL: { app.api.resolveMediaURL($0) }) != nil {
                        Text(L("hdr.badge")).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 3).background(.black.opacity(0.6), in: .rect(cornerRadius: 3)).padding(3)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 112, height: 63)
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).stroke(take.isSelected ? Color.sparkAccent : .clear, lineWidth: 3)
                }
                Text(L("shots.take.number", Localization.number(Double(take.version)))).font(.caption)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            // action: shotInspector.valjaTake
            Button(L("shots.take.choose"), systemImage: "checkmark.circle") { Task { await session.store.selectTake(take) } }
                .disabled(take.isSelected || !session.canEdit)
            Divider()
            // Both put the take on the canvas, which viewers can't change.
            // action: shotInspector.anvandTakeSomReferensbild
            Button(L("shots.take.useAsReference"), systemImage: "photo.on.rectangle") { use(take, asVideoSource: false, shot: shot) }
                .disabled(!session.canEdit)
            // action: shotInspector.anvandTakeSomVideokalla
            Button(L("shots.take.useAsVideoSource"), systemImage: "film") { use(take, asVideoSource: true, shot: shot) }
                .disabled(!session.canEdit)
            // action: shotInspector.kopieraTakensAdress
            Button(L("shots.take.copyAddress"), systemImage: "doc.on.doc") {
                guard let path = take.asset?.url, let url = app.api.resolveMediaURL(path) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
            Divider()
            // action: shotInspector.raderaTake
            Button(L("shots.take.delete"), systemImage: "trash", role: .destructive) { pendingTakeDelete = take }
                .disabled(!session.canEdit)
        }
        .accessibilityLabel(take.hdrKind(resolveURL: { app.api.resolveMediaURL($0) }) != nil
                            ? "\(TakeSpoken.label(version: take.version, video: take.isVideo, selected: take.isSelected)), \(HDRVideo.notice(serverToneMaps: app.serverInfo?.hdrToSdr))"
                            : TakeSpoken.label(version: take.version, video: take.isVideo, selected: take.isSelected))
        // action: shotInspector.raderaTake
        .accessibilityAction(named: L("shots.take.deleteAction")) { if session.canEdit { pendingTakeDelete = take } }
        .accessibilityIdentifier("inspector.shot.take.\(take.id)")
        .help(take.isSelected ? L("shots.take.selected.help") : L("shots.take.choose.help"))
    }

    private func use(_ take: Take, asVideoSource: Bool, shot: Shot) {
        session.useTakeOnCanvas(take, asVideoSource: asVideoSource, shotDescription: shot.description)
        projectMode = "canvas"
    }

    /// Length: the length goes into the draft only when editing ends (⏎, Tab, the focus leaving),
    /// never per keystroke. The field it replaced (a number field bound to the draft) changed the
    /// draft as it was typed, the autosave stored it 0,7 s later, and the stored shot redrew the
    /// field mid-typing and took its focus. It reads as the shot list's length
    /// cell does ("4,5", "1:30"; a red frame and the help for anything else).
    private func lengthField(_ binding: Binding<Shot>) -> some View {
        LabeledContent(L("promptInfo.length")) {
            HStack(spacing: 6) {
                EditableText(text: ShotLengthText.text(binding.wrappedValue.duration), editable: session.canEdit,
                             accessibilityName: L("promptInfo.length"), bordered: true,
                             validate: { ShotLengthText.validate($0) }, onType: { typedLength = $0 }) { value in
                    typedLength = nil
                    binding.wrappedValue = ShotLengthText.applying(value, to: binding.wrappedValue)
                }
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .accessibilityIdentifier("inspector.shot.length")
                Text(verbatim: "s").foregroundStyle(.secondary)  // i18n:ok: the unit of seconds, the same in both languages
            }
        }
    }

    /// Sends what differs from the stored shot. The draft is dropped once it is stored, so the
    /// form follows the shot again (also when someone else changes it). `leaving`: the inspector
    /// is being left (another shot, closed, the canvas), and a length still being typed goes
    /// with the shot; the autosave passes false.
    private func save(leaving: Bool = true) {
        if leaving, let typed = typedLength, let base = draft ?? session.store.shot(shotId) {
            typedLength = nil
            let withLength = ShotLengthText.applying(typed, to: base)
            if withLength != base { draft = withLength }
        }
        guard let draft, session.canEdit, let original = session.store.shot(shotId) else { return }
        var edited = draft
        // A shot keeps its name while the field is empty mid-edit.
        if edited.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { edited.name = original.name }
        // A new length goes on its own: it moves the later shots' linked audio and is one undo
        // step (ShotLengthEditor); the other fields are a plain update.
        let (patch, duration) = Self.patch(from: original, to: edited).splittingDuration()
        let store = session.store
        let session = session
        let id = shotId
        Task {
            var saved = true
            if edited != original {
                // The form is one step: "Ändra shot" (or what the one field changed).
                if let patch { saved = await session.updateShots([id], patch) }
                if let duration { await session.setShotLength(id, to: duration) }
                if duration != nil, store.refusals.message(for: id) != nil { saved = false }
            }
            // Dropped only once the server took it: a refused form stays, with the reason, and
            // the next change tries again.
            if saved, self.draft == draft, edited == draft { self.draft = nil }
        }
    }

    static func patch(from a: Shot, to b: Shot) -> ShotPatch {
        ShotPatch(
            name: a.name != b.name ? b.name : nil,
            description: a.description != b.description ? (b.description ?? "") : nil,
            dialogue: a.dialogue != b.dialogue ? (b.dialogue ?? "") : nil,
            status: a.status != b.status ? b.status : nil,
            shotType: a.shotType != b.shotType ? b.shotType : nil,
            cameraMovement: a.cameraMovement != b.cameraMovement ? (b.cameraMovement ?? "") : nil,
            duration: a.duration != b.duration ? b.duration : nil,
            priority: (a.priority ?? 0) != (b.priority ?? 0) ? (b.priority ?? 0) : nil,
            assigneeId: a.assigneeId != b.assigneeId ? PatchField(b.assigneeId) : nil,
            dueDate: a.dueDate != b.dueDate ? ShotPatch.dueDay(b.dueDate.map { ShotDueDate.localDate(fromStored: $0) }) : nil)
    }
}

extension Binding where Value == String? {
    /// Treats nil as "" for text fields.
    var orEmpty: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0 })
    }
}

/// Threaded comments on a target (shot, asset or scene).
struct CommentsSection: View {
    let api: APIClient
    /// The project window's drafts: a comment or a reply outlives a switch to another shot, and
    /// stays in its field until the server took it (one Return, one comment).
    let drafts: DraftBook
    let targetType: String
    let targetId: String
    let workspaceId: String
    /// The signed-in user: only their own comments can be edited or deleted.
    var currentUserId: String?
    @State private var threads: [CommentThread] = []
    @State private var editingId: String?
    @State private var pendingDelete: CommentEntry?
    /// The thread whose reply field is open. "Svara" on another thread never empties a reply
    /// begun in this one: each thread's reply is its own draft.
    @State private var replyTo: String?
    @State private var error: String?
    @State private var showResolved = false

    private var newTarget: DraftTarget { .comment(targetType: targetType, targetId: targetId) }
    private func text(_ target: DraftTarget) -> Binding<String> {
        Binding(get: { drafts[target] }, set: { drafts[target] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                // action: shotInspector.skickaKommentar
                TextField(L("comments.field"), text: text(newTarget), prompt: Text(L("comments.placeholder")), axis: .vertical)
                    .followsAccessibilityValue(text(newTarget))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit { Task { await add(parent: nil) } }
                    .accessibilityIdentifier("comment.field")
                if drafts.isSending(newTarget) {
                    // Within 100 ms, and no second comment: the text stays until the server took it.
                    SendingMark()
                } else {
                    // action: shotInspector.skickaKommentar
                    Button(L("comments.send")) { Task { await add(parent: nil) } }
                        .disabled(drafts[newTarget].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("comment.send")
                }
            }
            if let failed = drafts.error(for: newTarget) {
                StatusLabel(.error, L("drafts.notSent", failed)).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let visible = threads.filter { showResolved || !$0.root.resolved }
            // action: shotInspector.lasaKommentarstradarna
            ForEach(visible) { thread in
                VStack(alignment: .leading, spacing: 6) {
                    commentRow(thread.root, isRoot: true)
                    ForEach(thread.replies) { commentRow($0, isRoot: false).padding(.leading, 18) }
                    if replyTo == thread.id || !drafts[.reply(commentId: thread.id)].isEmpty {
                        HStack {
                            // action: shotInspector.svaraPaKommentar
                            TextField(L("comments.reply.field"), text: text(.reply(commentId: thread.id)), prompt: Text(L("comments.reply.placeholder")))
                                .followsAccessibilityValue(text(.reply(commentId: thread.id)))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { Task { await add(parent: thread.id) } }
                                .accessibilityIdentifier("comment.replyField")
                            if drafts.isSending(.reply(commentId: thread.id)) {
                                SendingMark()
                            } else {
                                // action: shotInspector.svaraPaKommentar
                                Button(L("comments.reply")) { Task { await add(parent: thread.id) } }
                                    .disabled(drafts[.reply(commentId: thread.id)].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    .accessibilityIdentifier("comment.replySend")
                            }
                        }
                        .padding(.leading, 18)
                        if let failed = drafts.error(for: .reply(commentId: thread.id)) {
                            StatusLabel(.error, L("drafts.notSent", failed)).font(.caption).padding(.leading, 18)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .opacity(thread.root.resolved ? 0.55 : 1)
                Divider()
            }
            if threads.contains(where: \.root.resolved) {
                // action: shotInspector.visaLosta
                Toggle(L("comments.showResolved"), isOn: $showResolved).toggleStyle(.checkbox).font(.caption)
                    .accessibilityIdentifier("comment.showResolved")
            }
            if let error { StatusLabel(.error, error).font(.caption) }
        }
        .task { await load() }
        .confirmDelete($pendingDelete, title: { $0.parentId == nil ? L("comments.delete.thread.title") : L("comments.delete.reply.title") },
                       message: L("comments.delete.message")) { c in
            Task {
                do { try await api.deleteComment(c.id) } catch { self.error = UserFacingError.message(for: error) }
                await load()
            }
        }
    }

    private func commentRow(_ c: CommentEntry, isRoot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(c.user?.name ?? L("comments.unknownAuthor")).font(.caption.bold())
                Text(c.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                if c.resolved { StatusLabel(.success, L("comments.resolved")).font(.caption) }
                Spacer()
                if isRoot {
                    // action: shotInspector.svaraPaKommentar
                    Button { replyTo = c.id } label: { Text(L("comments.reply")).minimumHitTarget() }
                        .sparkLinkButton().font(.caption)
                        .accessibilityIdentifier("comment.reply")
                    if !c.resolved {
                        // action: shotInspector.markeraSomLost
                        Button { Task { await resolve(c) } } label: { Text(L("comments.resolve")).minimumHitTarget() }
                            .sparkLinkButton().font(.caption)
                            .accessibilityIdentifier("comment.resolve")
                    }
                }
                if let currentUserId, c.userId == currentUserId {
                    // action: shotInspector.redigeraEgenKommentar
                    EditCommentButton(comment: c, editingId: $editingId)
                    // action: shotInspector.raderaEgenKommentar
                    Button(isRoot ? L("comments.deleteThread") : L("comments.deleteReply"), systemImage: "trash", role: .destructive) {
                        pendingDelete = c
                    }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(isRoot ? L("comments.deleteThread.help") : L("comments.deleteReply.help"))
                    .accessibilityIdentifier("comment.delete")
                }
            }
            CommentBodyText(comment: c, editingId: $editingId, font: .callout) { text in
                do {
                    try await api.editComment(c.id, content: text)
                    await load()
                    return true
                } catch {
                    self.error = UserFacingError.message(for: error)
                    return false
                }
            }
        }
    }

    private func resolve(_ c: CommentEntry) async {
        do { try await api.resolveComment(c.id) } catch { self.error = UserFacingError.message(for: error) }
        await load()
    }

    private func load() async {
        do {
            threads = CommentThread.build(try await api.comments(targetType: targetType, targetId: targetId))
            error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }

    /// Sends the draft of the new comment or of `parent`'s reply. It stays in its field until
    /// the server took it, and a second Return meanwhile sends nothing (`DraftBook`).
    private func add(parent: String?) async {
        let target: DraftTarget = parent.map { .reply(commentId: $0) } ?? newTarget
        let api = api, targetType = targetType, targetId = targetId, workspaceId = workspaceId
        let sent = await drafts.send(target) { content in
            _ = try await api.addComment(targetType: targetType, targetId: targetId, content: content,
                                         parentId: parent, workspaceId: workspaceId)
        }
        guard sent else { return }
        if parent != nil, drafts[target].isEmpty { replyTo = nil }
        await load()
    }
}

/// "Skickar…": the small spinner a send button gives way to while its text is on its way.
struct SendingMark: View {
    var body: some View {
        ProgressView().controlSize(.small)
            .help(L("drafts.sending"))
            .accessibilityLabel(L("drafts.sending"))
    }
}

extension View {
    /// Draggable only for someone who may change it: a reviewer's drag would be refused
    /// silently after the drop.
    @ViewBuilder
    func draggableWhen(_ enabled: Bool, _ id: String) -> some View {
        if enabled { draggable(id) } else { self }
    }

    @ViewBuilder
    func draggableWhen<Preview: View>(_ enabled: Bool, _ id: String, @ViewBuilder preview: () -> Preview) -> some View {
        if enabled { draggable(id, preview: preview) } else { self }
    }
}

/// A slim bar for a mode's own options (columns, filters, export), directly above its content.
struct ModeOptionsBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { content }
                .font(.callout)
                .controlSize(.small)
                .padding(.horizontal, 16)
                .frame(height: 36)
            Divider()
        }
        .background(.bar)
    }
}

/// What VoiceOver says for a take: one whole text per case ("Take 3, video, vald").
enum TakeSpoken {
    static func label(version: Int, video: Bool, selected: Bool) -> String {
        let number = Localization.number(Double(version))
        switch (video, selected) {
        case (false, false): return L("shots.take.spoken", number)
        case (true, false): return L("shots.take.spoken.video", number)
        case (false, true): return L("shots.take.spoken.selected", number)
        case (true, true): return L("shots.take.spoken.videoSelected", number)
        }
    }
}
