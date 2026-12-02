import SwiftUI
import SparkKit

/// What the screenplay mode shows in place of the page: the script itself, the relationship
/// graph of its characters, places and props, or who appears in which scene.
enum ScreenplayLens: String, CaseIterable, Identifiable {
    case script, relations, appearances
    var id: String { rawValue }

    var title: String {
        switch self {
        case .script: L("screenplayCast.lens.script")
        case .relations: L("screenplayCast.lens.relations")
        case .appearances: L("screenplayCast.lens.appearances")
        }
    }

    var icon: String {
        switch self {
        case .script: "text.page"
        case .relations: "point.3.connected.trianglepath.dotted"
        case .appearances: "tablecells"
        }
    }
}

extension LibraryEntity.Kind {
    /// The kind's name in the screenplay's graph and matrix: "Karaktär", "Plats", "Rekvisita".
    var castTitle: String {
        switch self {
        case .character: L("screenplayCast.kind.character")
        case .location: L("screenplayCast.kind.location")
        case .prop: L("screenplayCast.kind.prop")
        }
    }

    /// "Karaktärer", "Platser", "Rekvisita".
    var castPlural: String {
        switch self {
        case .character: L("screenplayCast.kind.characters")
        case .location: L("screenplayCast.kind.locations")
        case .prop: L("screenplayCast.kind.props")
        }
    }

    /// The kind's colour in the graph and the matrix (system colours, for light and dark).
    var castColor: Color {
        switch self {
        case .character: .sparkAccent
        case .location: .teal
        case .prop: .indigo   // not orange: that is the accent
        }
    }
}

/// The relationship graph or the appearances matrix of the open script, in place of the page.
/// Read from the live text, so it follows every edit; nothing here costs anything except the
/// graph's optional relationship analysis, which asks first.
struct ScreenplayCastView: View {
    let project: ProjectSession
    let session: ScreenplaySession
    @Binding var lens: ScreenplayLens
    /// The Dramaturg's relationship types, kept by the script pane while it is open.
    @Binding var relations: RelationshipAnalysis?
    let openScene: (ScreenplayCast.Scene) -> Void
    let openEntity: (String) -> Void

    var body: some View {
        let cast = ScreenplayCast(blocks: session.blocks, library: project.library.entities)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // action: script.linsernaRelationerOchForekomster
                Picker(L("screenplayCast.show"), selection: $lens) {
                    ForEach([ScreenplayLens.relations, .appearances]) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                .sparkSegmented()
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("screenplay.lensPicker")
                Spacer(minLength: 8)
                Text([L("screenplayCast.count.scenes", count: cast.scenes.count), L("screenplayCast.count.characters", count: cast.characters.count),
                      L("screenplayCast.count.locations", count: cast.locations.count)].joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                // action: script.tillbakaFranLinsTillManus
                Button(L("screenplayCast.back"), systemImage: "text.page") { lens = .script }
                    .help(L("screenplayCast.back"))
                    .accessibilityIdentifier("screenplay.lensBack")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            switch lens {
            case .relations:
                RelationGraphView(project: project, session: session, cast: cast, relations: $relations,
                                  openScene: openScene, openEntity: openEntity)
            case .appearances:
                AppearancesMatrixView(cast: cast, openScene: openScene, openEntity: openEntity)
            case .script:
                EmptyView()
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screenplay.lens.\(lens.rawValue)")
    }
}

// MARK: - Relationship graph

private struct RelationGraphView: View {
    let project: ProjectSession
    let session: ScreenplaySession
    let cast: ScreenplayCast
    @Binding var relations: RelationshipAnalysis?
    let openScene: (ScreenplayCast.Scene) -> Void
    let openEntity: (String) -> Void

    @AppStorage("screenplay.graph.locations") private var showLocations = true
    @AppStorage("screenplay.graph.props") private var showProps = false
    @AppStorage("screenplay.graph.minimum") private var minimum = 1
    /// Where nodes were laid out, in 0…1 of the drawing area.
    @State private var positions: [String: CGPoint] = [:]
    /// Nodes the user has dragged: they stay put when the graph is laid out again.
    @State private var pinned: [String: CGPoint] = [:]
    @State private var selected: String?
    @State private var size: CGSize = .zero
    @State private var paid = PaidActionPresenter()
    @State private var analysing = false
    @State private var error: String?

    private static let inset: CGFloat = 40

    private var graph: ScreenplayEntityGraph {
        var kinds: Set<LibraryEntity.Kind> = [.character]
        if showLocations { kinds.insert(.location) }
        if showProps { kinds.insert(.prop) }
        var g = ScreenplayEntityGraph(cast: cast, kinds: kinds, minimumSharedScenes: minimum)
        if let relations { g.apply(relations, library: project.library.entities) }
        return g
    }

    private var scriptText: String { ScreenplayText.plainText(from: session.blocks) }

    var body: some View {
        let graph = graph
        VStack(spacing: 0) {
            controls(graph)
            if let error { ToolError(message: error).padding(.horizontal, 10).padding(.bottom, 6) }
            Divider()
            if graph.nodes.isEmpty {
                ContentUnavailableView(L("screenplayCast.graph.empty.title"), systemImage: "point.3.connected.trianglepath.dotted",
                                       description: Text(L("screenplayCast.graph.empty.text")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // The detail card and the legend sit beside and below the graph, never on top of its nodes.
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        canvas(graph)
                        Divider()
                        legend(graph)
                    }
                    if let id = selected, let node = graph.node(id) {
                        Divider()
                        detail(node, graph)
                    }
                }
            }
        }
        .onChange(of: layoutKey(graph), initial: true) { relayout(graph) }
    }

    // MARK: Controls

    private func controls(_ graph: ScreenplayEntityGraph) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            controlRow(graph)
            // Every time the price of the relations' analysis is unknown, also once the tick is made.
            TextPriceLine(.llm(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: project.project.workspaceId)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func controlRow(_ graph: ScreenplayEntityGraph) -> some View {
        HStack(spacing: 12) {
            // action: script.grafensOchMatrisensFilter
            Toggle(L("screenplayCast.graph.locations"), isOn: $showLocations).accessibilityIdentifier("screenplay.graph.locations")
            // action: script.grafensOchMatrisensFilter
            Toggle(L("screenplayCast.graph.props"), isOn: $showProps)
                .help(L("screenplayCast.graph.props.help"))
                .accessibilityIdentifier("screenplay.graph.props")
            // action: script.grafensOchMatrisensFilter
            Stepper(L("screenplayCast.minimum", count: minimum), value: $minimum, in: 1...20)
                .fixedSize()
                .accessibilityLabel(L("screenplayCast.minimum.spoken"))
                .accessibilityValue(L("screenplayCast.minimum.value", count: minimum))
                .accessibilityIdentifier("screenplay.graph.minimum")
            Spacer(minLength: 8)
            if analysing { ProgressView().controlSize(.small); Text(L("screenplayCast.analyzing")).font(.caption).foregroundStyle(.secondary) }
            // action: script.relationstyperIGrafen
            Button(relations == nil ? L("screenplayCast.analyze") : L("screenplayCast.analyze.again"), systemImage: "sparkles") {
                paid.ask(.analysis(title: L("screenplayCast.analyze.title"),
                                   detail: L("screenplayCast.analyze.detail", Localization.number(Double(scriptText.count))),
                                   characters: scriptText.count, workspaceId: project.project.workspaceId)) { Task { await analyse() } }
            }
                .disabled(analysing || !project.canEdit || session.blocks.isEmpty)
                .help(L("screenplayCast.analyze.help"))
                .accessibilityIdentifier("screenplay.graph.analyse")
                .paidConfirmation(paid)
            if relations != nil {
                // action: script.doljRelationstyper
                Button(L("screenplayCast.hideRelations"), systemImage: "eye.slash") { relations = nil }
                    .labelStyle(.iconOnly)
                    .help(L("screenplayCast.hideRelations.help"))
                    .accessibilityIdentifier("screenplay.graph.clearRelations")
            }
            // action: script.ordnaOmGrafenDraEn
            Button(L("screenplayCast.relayout"), systemImage: "arrow.triangle.2.circlepath") {
                pinned = [:]
                relayout(graph)
            }
            .labelStyle(.iconOnly)
            .help(L("screenplayCast.relayout.help"))
            .accessibilityIdentifier("screenplay.graph.relayout")
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }

    private func analyse() async {
        analysing = true
        error = nil
        defer { analysing = false }
        do {
            let api = project.api, projectId = project.project.id, content = scriptText
            // The same screenplay again after a lost answer: the same run id, and the server's saved
            // answer. A changed screenplay: a new run, and a new paid call.
            relations = try await ProductionToolsState.of(project).paidRuns.run("relationships", input: content) { runId in
                try await api.analyzeRelationships(projectId: projectId, content: content, clientRunId: runId)
            }
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    // MARK: Layout

    /// Changes when the set of nodes or links does (not when a count on them does).
    private func layoutKey(_ graph: ScreenplayEntityGraph) -> String {
        graph.nodes.map(\.id).joined(separator: ",") + "#" + graph.edges.map(\.id).joined(separator: ",")
    }

    private func relayout(_ graph: ScreenplayEntityGraph) {
        let ids = graph.nodes.map(\.id)
        let links = graph.edges.map { GraphLayout.Link(source: $0.source, target: $0.target, weight: Double(max(1, $0.weight))) }
        let aspect = size.height > 0 ? Double(max(1, size.width - 2 * Self.inset) / max(1, size.height - 2 * Self.inset)) : 1.4
        positions = GraphLayout.positions(nodes: ids, links: links, fixed: pinned.filter { ids.contains($0.key) }, aspect: aspect)
        if let s = selected, !ids.contains(s) { selected = nil }
    }

    private func point(_ id: String, in size: CGSize) -> CGPoint {
        let p = positions[id] ?? CGPoint(x: 0.5, y: 0.5)
        return CGPoint(x: Self.inset + p.x * max(1, size.width - 2 * Self.inset),
                       y: Self.inset + p.y * max(1, size.height - 2 * Self.inset))
    }

    private func unit(_ location: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max((location.x - Self.inset) / max(1, size.width - 2 * Self.inset), 0), 1),
                y: min(max((location.y - Self.inset) / max(1, size.height - 2 * Self.inset), 0), 1))
    }

    // MARK: Drawing

    private func canvas(_ graph: ScreenplayEntityGraph) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let strongest = max(1, graph.edges.map(\.weight).max() ?? 1)
            ZStack {
                Canvas { context, _ in
                    for edge in graph.edges {
                        let a = point(edge.source, in: size), b = point(edge.target, in: size)
                        let touches = selected.map { edge.source == $0 || edge.target == $0 } ?? false
                        let faded = selected != nil && !touches
                        var path = Path()
                        path.move(to: a)
                        path.addLine(to: b)
                        let width = 1 + 4 * CGFloat(edge.weight) / CGFloat(strongest)
                        let color: Color = edge.relation.map { relationColor($0.type) } ?? (touches ? .sparkAccent : .secondary)
                        context.stroke(path, with: .color(color.opacity(faded ? 0.15 : edge.relation == nil ? 0.5 : 0.85)),
                                       style: StrokeStyle(lineWidth: edge.relation == nil ? width : max(2, width),
                                                          lineCap: .round, dash: edge.scenes.isEmpty ? [5, 4] : []))
                        // Labels on the selected node's links, and on every typed relation.
                        if !faded, touches || edge.relation != nil {
                            let label = [edge.relation.map { RelationshipAnalysis.typeTitle($0.type) },
                                         touches && edge.weight > 0 ? "\(edge.weight)" : nil].compactMap { $0 }.joined(separator: " · ")
                            if !label.isEmpty {
                                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                                let text = context.resolve(Text(label).font(.caption2).foregroundStyle(.secondary))
                                let box = text.measure(in: CGSize(width: 200, height: 40))
                                let rect = CGRect(x: mid.x - box.width / 2 - 4, y: mid.y - box.height / 2 - 1,
                                                  width: box.width + 8, height: box.height + 2)
                                context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.9)))
                                context.draw(text, at: mid)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                // action: chrome.visaEllerDolj
                .onTapGesture { selected = nil }
                .accessibilityHidden(true)

                ForEach(graph.nodes) { node in
                    nodeView(node, faded: isFaded(node, graph))
                        // action: script.ordnaOmGrafenDraEn
                        .gesture(
                            DragGesture(minimumDistance: 3, coordinateSpace: .named("relationGraph"))
                                .onChanged { value in
                                    let p = unit(value.location, in: size)
                                    pinned[node.id] = p
                                    positions[node.id] = p
                                }
                        )
                        // action: script.oppnaScenEllerEntitetFran
                        .onTapGesture { open(node) }
                        .position(point(node.id, in: size))
                }
            }
            .coordinateSpace(.named("relationGraph"))
            .onAppear { self.size = size }
            .onChange(of: size) { _, new in self.size = new }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("screenplayCast.lens.relations"))
        .accessibilityIdentifier("screenplay.graph")
    }

    private func nodeView(_ node: ScreenplayEntityGraph.Node, faded: Bool) -> some View {
        let diameter = 26 + min(CGFloat(node.sceneCount), 12) * 2.5
        let color = node.kind.castColor
        let isSelected = selected == node.id
        return VStack(spacing: 3) {
            ZStack {
                Circle().fill(color.opacity(0.22))
                Circle().strokeBorder(color, lineWidth: isSelected ? 3 : 1.5)
                Image(systemName: node.kind.icon).font(.system(size: diameter * 0.36)).foregroundStyle(color)
            }
            .frame(width: diameter, height: diameter)
            VStack(spacing: 0) {
                Text(node.name)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                // The entry's name in the screenplay under its name: one node, not two (COBRA under Otávio "O Cobra" Valente).
                if let cue = node.scriptName {
                    Text(cue).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityIdentifier("screenplay.graph.node.scriptName")
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.85), in: .rect(cornerRadius: 7))
            .fixedSize()
        }
        .opacity(faded ? 0.35 : 1)
        .contentShape(Rectangle())
        .help(Self.help(node))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(node))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        // action: script.oppnaScenEllerEntitetFran
        .accessibilityAction { open(node) }
        .accessibilityIdentifier("screenplay.graph.node")
    }

    /// The node's tooltip: open it, not in the library, or a name in the screenplay that several
    /// entries share (none of them is picked, so the map says so instead of guessing).
    static func help(_ node: ScreenplayEntityGraph.Node) -> String {
        if !node.sharedBy.isEmpty { return L("screenplayCast.node.help.shared", node.name, Localization.list(node.sharedBy)) }
        return node.libraryId == nil ? L("screenplayCast.node.help.missing", node.name) : L("screenplayCast.node.help", node.name)
    }

    /// "Anna, karaktär, 3 scener": the node for VoiceOver, with the name in the screenplay when it has one.
    static func spoken(_ node: ScreenplayEntityGraph.Node) -> String {
        let base = switch node.kind {
        case .character: L("screenplayCast.node.spoken.character", count: node.sceneCount, node.name)
        case .location: L("screenplayCast.node.spoken.location", count: node.sceneCount, node.name)
        case .prop: L("screenplayCast.node.spoken.prop", count: node.sceneCount, node.name)
        }
        return node.scriptName.map { L("screenplayCast.spoken.withScriptName", base, $0) } ?? base
    }

    /// The facts under a selected node's name: kind, scenes, speeches, and the library link: its
    /// name in the screenplay, not in the library, or shared by several entries.
    static func facts(_ node: ScreenplayEntityGraph.Node) -> String {
        var parts = [node.kind.castTitle, L("screenplayCast.scenes", count: node.sceneCount)]
        if node.kind == .character { parts.append(L("screenplayCast.speeches", count: node.speeches)) }
        if let cue = node.scriptName { parts.append(L("screenplayCast.scriptName", cue)) }
        if !node.sharedBy.isEmpty {
            parts.append(L("screenplayCast.sharedBy", Localization.list(node.sharedBy)))
        } else if node.libraryId == nil {
            parts.append(L("screenplayCast.notInLibrary"))
        }
        return parts.joined(separator: " · ")
    }

    /// Dimmed while another node is selected and this one is not linked to it.
    private func isFaded(_ node: ScreenplayEntityGraph.Node, _ graph: ScreenplayEntityGraph) -> Bool {
        guard let selected, selected != node.id else { return false }
        return !graph.edges(of: selected).contains { $0.source == node.id || $0.target == node.id }
    }

    /// Selects the node and shows its library entity in the inspector, when it has one.
    private func open(_ node: ScreenplayEntityGraph.Node) {
        selected = node.id
        if let id = node.libraryId { openEntity(id) }
    }

    // MARK: Detail and legend

    private func detail(_ node: ScreenplayEntityGraph.Node, _ graph: ScreenplayEntityGraph) -> some View {
        let links = graph.edges(of: node.id).sorted { $0.weight > $1.weight }
        let entity = cast.entity(node.id)
        let scenes = cast.scenes.filter { entity?.appearances[$0.id] != nil }
        return ScrollView { VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(node.name, systemImage: node.kind.icon).font(.headline).foregroundStyle(node.kind.castColor)
                Spacer(minLength: 8)
                // action: chrome.stangUtanAndring
                Button(L("common.close"), systemImage: "xmark") { selected = nil }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .accessibilityIdentifier("screenplay.graph.detailClose")
            }
            Text(Self.facts(node))
                .font(.caption).foregroundStyle(.secondary)
            if !links.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(links) { edge in
                            let other = graph.node(edge.source == node.id ? edge.target : edge.source)
                            VStack(alignment: .leading, spacing: 1) {
                                Text([other?.name, edge.relation.map { RelationshipAnalysis.typeTitle($0.type) },
                                      edge.weight > 0 ? L("screenplayCast.scenes", count: edge.weight) : nil]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.callout)
                                if let d = edge.relation?.description, !d.isEmpty {
                                    Text(d).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !scenes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(scenes) { scene in
                            // action: script.oppnaScenEllerEntitetFran
                            Button(scene.number.map { L("screenplayCast.sceneNumber", Localization.number(Double($0))) } ?? scene.heading) { openScene(scene) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .help(L("screenplayCast.goTo", scene.heading))
                                .accessibilityIdentifier("screenplay.graph.scene")
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        } // The column scrolls when a node has many links.
        .frame(width: 260)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screenplay.graph.detail")
    }

    private func legend(_ graph: ScreenplayEntityGraph) -> some View {
        let types = Array(Set(graph.edges.compactMap { $0.relation?.type })).sorted()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { legendItems(types, graph); Spacer(minLength: 8); legendHint }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 12) { legendItems(types, graph) }
                legendHint
            }
        }
        .font(.caption2)
        .labelStyle(LegendLabelStyle())
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func legendItems(_ types: [String], _ graph: ScreenplayEntityGraph) -> some View {
        ForEach([LibraryEntity.Kind.character, .location, .prop].filter { kind in graph.nodes.contains { $0.kind == kind } }, id: \.self) { kind in
            Label(kind.castPlural, systemImage: "circle.fill").foregroundStyle(kind.castColor)
        }
        ForEach(types, id: \.self) { type in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 1).fill(relationColor(type)).frame(width: 14, height: 3)
                Text(RelationshipAnalysis.typeTitle(type))
            }
        }
    }

    private var legendHint: some View {
        Text(L("screenplayCast.legend.hint")).foregroundStyle(.secondary)
    }

    private func relationColor(_ type: String) -> Color {
        switch type {
        case "romantic": .pink
        case "antagonistic", "rival": .red // status:ok category: kind of relation
        case "ally", "friend": .green // status:ok category: kind of relation
        case "mentor": .purple
        case "family": .teal   // not orange: that is the accent
        default: .blue // accent:ok category: kind of relation
        }
    }
}

private struct LegendLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7))
            configuration.title.foregroundStyle(.primary)
        }
    }
}

// MARK: - Appearances matrix

private struct AppearancesMatrixView: View {
    let cast: ScreenplayCast
    let openScene: (ScreenplayCast.Scene) -> Void
    let openEntity: (String) -> Void
    @AppStorage("screenplay.appearances.kind") private var kindRaw = LibraryEntity.Kind.character.rawValue

    private var kind: LibraryEntity.Kind { LibraryEntity.Kind(rawValue: kindRaw) ?? .character }

    private var rows: [ScreenplayCast.Entity] {
        switch kind {
        case .character: cast.characters
        case .location: cast.locations
        case .prop: cast.props
        }
    }

    private static let cell = CGSize(width: 34, height: 26)

    /// "Inga karaktärer i manuset", per kind.
    private var emptyTitle: String {
        switch kind {
        case .character: L("screenplayCast.empty.characters")
        case .location: L("screenplayCast.empty.locations")
        case .prop: L("screenplayCast.empty.props")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // action: script.grafensOchMatrisensFilter
                Picker(L("screenplayCast.show"), selection: $kindRaw) {
                    ForEach(LibraryEntity.Kind.allCases, id: \.self) { Label($0.castPlural, systemImage: $0.icon).tag($0.rawValue) }
                }
                .sparkSegmented().labelsHidden().fixedSize()
                .accessibilityIdentifier("screenplay.appearances.kind")
                Spacer(minLength: 8)
                Text(kind == .character ? L("screenplayCast.matrix.hint.character")
                                        : L("screenplayCast.matrix.hint"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            if cast.scenes.isEmpty || rows.isEmpty {
                ContentUnavailableView(cast.scenes.isEmpty ? L("screenplayCast.matrix.empty.noScenes") : emptyTitle,
                                       systemImage: "tablecells",
                                       description: Text(cast.scenes.isEmpty ? L("screenplayCast.matrix.empty.noScenes.text")
                                                         : kind == .prop ? L("screenplayCast.matrix.empty.props.text")
                                                         : L("screenplayCast.matrix.empty.text")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                matrix
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var matrix: some View {
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .center, horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    Text(kind.castTitle).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 170, alignment: .leading)
                    ForEach(cast.scenes) { scene in
                        // action: script.oppnaScenEllerEntitetFran
                        Button { openScene(scene) } label: {
                            Text(scene.number.map(String.init) ?? "–")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(width: Self.cell.width, height: Self.cell.height)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(scene.heading.uppercased())
                        .accessibilityLabel(L("screenplayCast.matrix.scene.spoken", scene.number.map { Localization.number(Double($0)) } ?? "", scene.heading))
                        .accessibilityIdentifier("screenplay.appearances.scene")
                    }
                    Text(L("screenplayCast.matrix.scenes")).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52)
                    if kind == .character {
                        Text(L("screenplayCast.matrix.speeches")).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 60)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(rows) { entity in
                    GridRow {
                        rowHeader(entity)
                        ForEach(cast.scenes) { scene in cell(entity, scene) }
                        Text("\(entity.sceneCount)").font(.callout.monospacedDigit()).frame(width: 52)
                        if kind == .character {
                            Text("\(entity.speeches)").font(.callout.monospacedDigit()).frame(width: 60)
                        }
                    }
                }
            }
            .padding(10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screenplay.appearances")
    }

    @ViewBuilder private func rowHeader(_ entity: ScreenplayCast.Entity) -> some View {
        let label = Label {
            VStack(alignment: .leading, spacing: 0) {
                Text(entity.name).lineLimit(1)
                // The entry's name in the screenplay under its name (COBRA under Otávio "O Cobra" Valente).
                if let cue = entity.scriptName {
                    Text(cue).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: entity.kind.icon)
        }
            .font(.callout)
            .frame(width: 170, alignment: .leading)
        if let id = entity.libraryId {
            // action: script.oppnaScenEllerEntitetFran
            Button { openEntity(id) } label: { label }
                .buttonStyle(.plain)
                .help(L("screenplayCast.entity.open.help", entity.name))
                .accessibilityIdentifier("screenplay.appearances.entity")
        } else if !entity.sharedBy.isEmpty {
            // Several entries have this name in the screenplay: none is picked, and the row says so.
            label.foregroundStyle(.secondary)
                .help(L("screenplayCast.entity.shared.help", entity.name, Localization.list(entity.sharedBy)))
        } else {
            label.foregroundStyle(.secondary)
                .help(L("screenplayCast.entity.missing.help", entity.name))
        }
    }

    private func cell(_ entity: ScreenplayCast.Entity, _ scene: ScreenplayCast.Scene) -> some View {
        let a = entity.appearance(in: scene.id)
        let speeches = a?.speeches ?? 0
        let strength = a == nil ? 0 : 0.2 + min(Double(speeches), 8) / 8 * 0.6
        let text = a == nil ? "" : entity.kind == .character && speeches > 0 ? "\(speeches)" : "•"
        // action: script.oppnaScenEllerEntitetFran
        return Button { openScene(scene) } label: {
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .frame(width: Self.cell.width, height: Self.cell.height)
                .background(a == nil ? Color.secondary.opacity(0.06) : entity.kind.castColor.opacity(strength), in: .rect(cornerRadius: 3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(describe(entity, scene, a))
        .accessibilityLabel(describe(entity, scene, a))
        .accessibilityIdentifier("screenplay.appearances.cell")
    }

    private func describe(_ entity: ScreenplayCast.Entity, _ scene: ScreenplayCast.Scene, _ a: ScreenplayCast.Appearance?) -> String {
        let heading = scene.heading.uppercased()
        let number = scene.number.map { Localization.number(Double($0)) }
        guard let a else {
            return number.map { L("screenplayCast.cell.absent", entity.name, $0, heading) } ?? L("screenplayCast.cell.absent.opening", entity.name, heading)
        }
        let present = number.map { L("screenplayCast.cell.present", entity.name, $0, heading) } ?? L("screenplayCast.cell.present.opening", entity.name, heading)
        var parts: [String] = []
        if a.speeches > 0 { parts.append(L("screenplayCast.speeches", count: a.speeches)) }
        if entity.kind != .location, a.mentions > 0 { parts.append(L("screenplayCast.mentions", count: a.mentions)) }
        return parts.isEmpty ? present : L("screenplayCast.cell.details", present, parts.joined(separator: ", "))
    }
}
