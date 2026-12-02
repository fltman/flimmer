import SwiftUI
import Charts
import SparkKit

/// Dramaturg: LLM analyses of the open script. Every analysis is paid and runs only when
/// the user clicks its button; results stay in the script's tool memory
/// (`ProjectSession.toolShelf`, saved on this Mac with the project's drafts), also an
/// analysis that lands after a switch to another tool or after the window closed, and one that is
/// on its way is not started twice.
struct DramaturgPanel: View {
    enum Kind: String, CaseIterable, Identifiable {
        case overview, arcs, relationships, voice, themes, space, clock, whatIf, genre
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: L("dramaturg.kind.overview")
            case .arcs: L("dramaturg.kind.arcs")
            case .relationships: L("dramaturg.relationships")
            case .voice: L("dramaturg.kind.voice")
            case .themes: L("dramaturg.kind.themes")
            case .space: L("dramaturg.kind.space")
            case .clock: L("dramaturg.kind.clock")
            case .whatIf: L("dramaturg.kind.whatIf")
            case .genre: L("dramaturg.kind.genre")
            }
        }
        var icon: String {
            switch self {
            case .overview: "chart.bar.doc.horizontal"
            case .arcs: "waveform.path.ecg"
            case .relationships: "person.2.wave.2"
            case .voice: "quote.bubble"
            case .themes: "square.grid.3x3"
            case .space: "cube.transparent"
            case .clock: "clock"
            case .whatIf: "arrow.triangle.branch"
            case .genre: "film.stack"
            }
        }
    }

    let api: APIClient
    let projectId: String
    /// For the price in the confirmation.
    let workspaceId: String
    let scriptId: String
    let session: ScreenplaySession
    /// The script's tool memory (`ProjectSession.toolShelf`): saved with the project's drafts.
    let memory: ScreenplayToolMemory
    /// Passed in (the inspector column has no InspectorContext in its environment).
    let inspector: InspectorContext
    @State private var kind: Kind = .overview
    @State private var paid = PaidActionPresenter()

    private func isRunning(_ kind: Kind) -> Bool { memory.isRunning(kind.rawValue) }
    private var error: String? { memory.errors["dramaturg"] }
    private var scenario: String { memory.whatIfScenario }
    private var overview: ScreenplayStructureAnalysis? { memory.result(Kind.overview.rawValue, as: ScreenplayStructureAnalysis.self) }
    private var arcs: EmotionalArcsAnalysis? { memory.result(Kind.arcs.rawValue, as: EmotionalArcsAnalysis.self) }
    private var relationships: RelationshipAnalysis? { memory.result(Kind.relationships.rawValue, as: RelationshipAnalysis.self) }
    private var voice: DialogueVoiceAnalysis? { memory.result(Kind.voice.rawValue, as: DialogueVoiceAnalysis.self) }
    private var themes: ThemeAnalysis? { memory.result(Kind.themes.rawValue, as: ThemeAnalysis.self) }
    private var space: SpaceLensAnalysis? { memory.result(Kind.space.rawValue, as: SpaceLensAnalysis.self) }
    private var whatIf: WhatIfAnalysis? { memory.result(Kind.whatIf.rawValue, as: WhatIfAnalysis.self) }
    private var genreResult: GenreComparison? { memory.result(Kind.genre.rawValue, as: GenreComparison.self) }

    private var scriptText: String { ScreenplayText.plainText(from: session.blocks) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("dramaturg.picker")).accessibilityHidden(true)   // the menu says it
                // A pull-down menu, not a pop-up: a pop-up puts the chosen item over the button, so
                // with the last choice (Genrejämförelse) chosen and the panel near the top of the
                // screen the first items lay above the screen and the menu stayed open. A
                // pull-down always opens below its button; the inline picker gives the check.
                Menu {
                    // action: script.dramaturgensAttaAnalyser
                    Picker(L("dramaturg.picker"), selection: $kind) {
                        ForEach(Kind.allCases) {
                            Label($0.title, systemImage: $0.icon).tag($0).accessibilityIdentifier("dramaturg.kind.\($0.rawValue)")
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Label(kind.title, systemImage: kind.icon)
                }
                .fixedSize()
                // A real name and id: the old pop-up's id was the symbol of its choice
                // ("chart.bar.doc.horizontal") and "Analys" stood beside it as a separate text.
                .accessibilityLabel(L("dramaturg.picker"))
                .accessibilityValue(kind.title)
                .accessibilityIdentifier("dramaturg.kind")
                Spacer(minLength: 0)
            }
            .padding(10)
            Divider()
            if kind == .clock {
                // Saved per story on the server; has its own load/analyse/assign flow.
                StoryClockPane(api: api, projectId: projectId, workspaceId: workspaceId, scriptId: scriptId, session: session)
            } else {
                Form {
                    Section {
                        controls
                        ToolError(message: error)
                    }
                    result
                }
                .formStyle(.grouped)
            }
        }
        // A palette command (e.g. the space lens) picks the analysis; only showing it, never running it.
        .onChange(of: inspector.requestedDramaturgKind, initial: true) { _, requested in
            guard let requested, let match = Kind(rawValue: requested) else { return }
            kind = match
            inspector.requestedDramaturgKind = nil
        }
    }

    // MARK: Run

    @ViewBuilder private var controls: some View {
        switch kind {
        case .whatIf:
            FormTextArea(L("dramaturg.whatIf.scenario"), text: Binding(get: { memory.whatIfScenario }, set: { memory.whatIfScenario = $0 }),
                         prompt: L("dramaturg.whatIf.prompt"), lines: 2...5)
        case .genre:
            FormTextField(L("dramaturg.genre.field"), text: Binding(get: { memory.genre }, set: { memory.genre = $0 }),
                          prompt: L("dramaturg.genre.prompt"), width: 320)
        default:
            EmptyView()
        }
        HStack {
            // action: script.dramaturgensAttaAnalyser
            Button(hasResult ? L("dramaturg.runAgain") : L("dramaturg.analyze"), systemImage: "sparkles") {
                let k = kind
                paid.ask(.analysis(title: L("dramaturg.confirm.title", k.title),
                                   detail: L("dramaturg.confirm.detail", count: scriptText.count),
                                   characters: scriptText.count + scenario.count, workspaceId: workspaceId)) {
                    Task { await run(k) }
                }
            }
                .disabled(isRunning(kind) || !session.canEdit || session.blocks.isEmpty
                          || (kind == .whatIf && scenario.trimmingCharacters(in: .whitespaces).isEmpty))
                .paidConfirmation(paid)
                .accessibilityIdentifier("dramaturg.analyze")
            if isRunning(kind) { ProgressView().controlSize(.small); Text(L("dramaturg.analyzing")).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 0)
        }
        PaidNote(text: L("dramaturg.paidNote", count: scriptText.count))
        TextPriceLine(.llm(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: workspaceId)
    }

    private var hasResult: Bool {
        switch kind {
        case .overview: overview != nil
        case .arcs: arcs != nil
        case .relationships: relationships != nil
        case .voice: voice != nil
        case .themes: themes != nil
        case .space: space != nil
        case .clock: false
        case .whatIf: whatIf != nil
        case .genre: genreResult != nil
        }
    }

    /// The result goes to the script's memory: it is there when the Dramaturg comes back, also
    /// when it landed after a switch to another tool. A run on its way is not started again.
    private func run(_ kind: Kind) async {
        let text = scriptText, projectId = projectId, api = api, memory = memory
        let scenario = memory.whatIfScenario, genre = memory.genre, key = kind.rawValue
        memory.errors["dramaturg"] = nil
        do {
            switch kind {
            // Each run has its id: a server that keeps runs saves the paid answer under it,
            // so a run Flimmer was quit in is fetched when the project opens again.
            case .overview: try await memory.run(key, message: nil) { try await api.analyzeScreenplay(projectId: projectId, content: text, clientRunId: $0) }
            case .arcs: try await memory.run(key, message: nil) { try await api.analyzeArcs(projectId: projectId, content: text, clientRunId: $0) }
            case .relationships: try await memory.run(key, message: nil) { try await api.analyzeRelationships(projectId: projectId, content: text, clientRunId: $0) }
            case .voice: try await memory.run(key, message: nil) { try await api.analyzeDialogueVoice(projectId: projectId, content: text, clientRunId: $0) }
            case .themes: try await memory.run(key, message: nil) { try await api.analyzeThemes(projectId: projectId, content: text, clientRunId: $0) }
            case .space: try await memory.run(key, message: nil) { try await api.analyzeSpaceLens(projectId: projectId, content: text, clientRunId: $0) }
            case .clock: break
            case .whatIf: try await memory.run(key, message: nil) { try await api.whatIf(projectId: projectId, content: text, scenario: scenario, clientRunId: $0) }
            case .genre: try await memory.run(key, message: nil) { try await api.compareGenre(projectId: projectId, content: text, genre: genre, clientRunId: $0) }
            }
        } catch is ScreenplayToolMemory.AlreadyRunning {
        } catch {
            memory.errors["dramaturg"] = UserFacingError.message(for: error)
        }
    }

    // MARK: Results

    @ViewBuilder private var result: some View {
        switch kind {
        case .overview: if let overview { OverviewResult(a: overview) }
        case .arcs: if let arcs { ArcsResult(a: arcs) }
        case .relationships: if let relationships { RelationshipsResult(a: relationships) }
        case .voice: if let voice { VoiceResult(a: voice) }
        case .themes: if let themes { ThemesResult(a: themes) }
        case .space: if let space { SpaceResult(a: space) }
        case .clock: EmptyView()
        case .whatIf: if let whatIf { WhatIfResult(a: whatIf) }
        case .genre: if let genreResult { GenreResult(a: genreResult) }
        }
    }
}

private func percent(_ v: Double?) -> String {
    guard let v else { return "–" }
    // Ratios come as 0–1 or 0–100 depending on the model.
    return ((v <= 1 ? v * 100 : v) / 100).formatted(.percent.precision(.fractionLength(0)).locale(Localization.locale))
}

private func emptyNote(_ isEmpty: Bool) -> some View {
    Group { if isEmpty { Text(L("dramaturg.noAnswer")).foregroundStyle(.secondary) } }
}

private struct OverviewResult: View {
    let a: ScreenplayStructureAnalysis
    var body: some View {
        Section(L("dramaturg.acts")) {
            ForEach(Array(a.acts.enumerated()), id: \.offset) { _, act in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(act.label).font(.headline)
                        Spacer()
                        if let s = act.startScene, let e = act.endScene {
                            Text(L("dramaturg.sceneRange", Localization.number(Double(s)), Localization.number(Double(e)))).foregroundStyle(.secondary)
                        }
                    }
                    if !act.description.isEmpty { Text(act.description).foregroundStyle(.secondary) }
                }
            }
            emptyNote(a.acts.isEmpty)
        }
        Section(L("dramaturg.turningPoints")) {
            LabeledContent(L("dramaturg.incitingIncident"), value: a.incitingIncident ?? "–")
            LabeledContent(L("dramaturg.midpoint"), value: a.midpoint ?? "–")
            LabeledContent(L("dramaturg.climax"), value: a.climax ?? "–")
            LabeledContent(L("dramaturg.resolution"), value: a.resolution ?? "–")
        }
        Section(L("dramaturg.characters")) {
            ForEach(Array(a.characters.enumerated()), id: \.offset) { _, c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name)
                    // Separate figures, each a whole text, side by side.
                    Text([c.lineCount.map { L("dramaturg.character.lines", count: $0) }, c.wordCount.map { L("dramaturg.character.words", count: $0) },
                          c.dialoguePercentage.map { L("dramaturg.character.dialogueShare", percent($0)) },
                          c.sceneAppearances.isEmpty ? nil : L("dramaturg.character.scenes", count: c.sceneAppearances.count)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            emptyNote(a.characters.isEmpty)
        }
        if !a.pacing.isEmpty {
            Section(L("dramaturg.pacing")) {
                Chart {
                    ForEach(Array(a.pacing.enumerated()), id: \.offset) { i, p in
                        let scene = p.sceneName.isEmpty ? "\(p.sceneIndex ?? i + 1)" : p.sceneName
                        BarMark(x: .value(L("dramaturg.chart.scene"), scene), y: .value(L("dramaturg.chart.share"), ratio(p.dialogueRatio)))
                            .foregroundStyle(by: .value(L("common.type"), L("dramaturg.chart.dialogue")))
                        BarMark(x: .value(L("dramaturg.chart.scene"), scene), y: .value(L("dramaturg.chart.share"), ratio(p.actionRatio)))
                            .foregroundStyle(by: .value(L("common.type"), L("dramaturg.chart.action")))
                    }
                }
                .chartYAxisLabel("%")
                .frame(height: 200)
            }
        }
    }

    private func ratio(_ v: Double?) -> Double { guard let v else { return 0 }; return v <= 1 ? v * 100 : v }
}

private struct ArcsResult: View {
    let a: EmotionalArcsAnalysis
    var body: some View {
        if !a.arcs.isEmpty {
            Section(L("dramaturg.intensityAcross")) {
                Chart {
                    ForEach(Array(a.arcs.enumerated()), id: \.offset) { _, arc in
                        ForEach(Array(arc.points.enumerated()), id: \.offset) { i, p in
                            LineMark(x: .value(L("dramaturg.chart.point"), i + 1), y: .value(L("dramaturg.chart.intensity"), p.intensity ?? 0))
                                .foregroundStyle(by: .value(L("dramaturg.chart.character"), arc.name))
                                .symbol(by: .value(L("dramaturg.chart.character"), arc.name))
                        }
                    }
                }
                .chartYScale(domain: 0...10)
                .frame(height: 220)
            }
        }
        ForEach(Array(a.arcs.enumerated()), id: \.offset) { _, arc in
            Section(arc.name) {
                ForEach(Array(arc.points.enumerated()), id: \.offset) { _, p in
                    LabeledContent(L("dramaturg.scene", p.scene)) {
                        Text("\(p.emotion)\(p.intensity.map { " · \(Int($0))/10" } ?? "")")
                    }
                }
            }
        }
        if a.arcs.isEmpty { Section { emptyNote(true) } }
    }
}

private struct RelationshipsResult: View {
    let a: RelationshipAnalysis
    var body: some View {
        Section(L("dramaturg.characters")) {
            Text(a.characters.isEmpty ? "–" : a.characters.joined(separator: ", "))
        }
        Section(L("dramaturg.relationships")) {
            ForEach(Array(a.relationships.enumerated()), id: \.offset) { _, r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("\(r.from) → \(r.to)").font(.headline)
                        Text(RelationshipAnalysis.typeTitle(r.type))
                            .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(color(r.type).opacity(0.2), in: .capsule)
                    }
                    if !r.description.isEmpty { Text(r.description).foregroundStyle(.secondary) }
                }
            }
            emptyNote(a.relationships.isEmpty)
        }
    }

    private func color(_ type: String) -> Color {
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

private struct VoiceResult: View {
    let a: DialogueVoiceAnalysis
    var body: some View {
        Section {
            LabeledContent(L("dramaturg.voice.overallScore"), value: a.overallScore.map { "\(Localization.number($0, fractionDigits: 0...1)) / 10" } ?? "–")
        }
        Section(L("dramaturg.voices")) {
            ForEach(Array(a.characters.enumerated()), id: \.offset) { _, v in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(v.name).font(.headline)
                        Spacer()
                        if let d = v.distinctiveness {
                            ProgressView(value: min(max(d, 0), 10), total: 10).frame(width: 60)
                            Text("\(Int(d))/10").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text([v.tone.isEmpty ? nil : L("dramaturg.voice.tone", v.tone), v.vocabulary.isEmpty ? nil : L("dramaturg.voice.vocabulary", v.vocabulary),
                          v.avgWordCount.map { L("dramaturg.voice.wordsPerLine", Localization.number($0, fractionDigits: 0...1)) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                    if !v.sample.isEmpty { Text(L("dramaturg.voice.sample", v.sample)).italic() }
                }
            }
            emptyNote(a.characters.isEmpty)
        }
        if !a.similarities.isEmpty {
            Section(L("dramaturg.voice.similar")) {
                ForEach(Array(a.similarities.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading) {
                        LabeledContent(Localization.list([s.charA, s.charB]), value: s.similarity.map { percent($0) } ?? "–")
                        if !s.reason.isEmpty { Text(s.reason).font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        if !a.suggestions.isEmpty {
            Section(L("dramaturg.suggestions")) { ForEach(a.suggestions, id: \.self) { Label($0, systemImage: "lightbulb") } }
        }
    }
}

private struct ThemesResult: View {
    let a: ThemeAnalysis
    var body: some View {
        Section(L("dramaturg.themesPerScene")) {
            if a.themes.isEmpty { emptyNote(true) } else {
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 3) {
                        GridRow {
                            Text("")
                            ForEach(a.sceneLabels, id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary).frame(width: 30) }
                        }
                        ForEach(Array(a.themes.enumerated()), id: \.offset) { _, theme in
                            GridRow {
                                Text(theme.name).font(.callout).lineLimit(1).frame(minWidth: 90, alignment: .leading)
                                ForEach(a.sceneLabels, id: \.self) { label in
                                    let cell = theme.scenes.first { $0.scene == label }
                                    let v = min(max(cell?.presence ?? 0, 0), 10)
                                    // Up to 78 % of the fill: the number on the cell keeps 4.5:1 in
                                    // both appearances (4.64:1 light, 5.11:1 dark at the top).
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color.sparkAccentFill.opacity(0.08 + v / 10 * 0.70))
                                        .frame(width: 30, height: 22)
                                        .overlay { Text(cell?.presence.map { "\(Int($0))" } ?? "").font(.caption2) }
                                        .help(cell?.note.isEmpty == false ? cell!.note : L("dramaturg.scene", label))
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

private struct SpaceResult: View {
    let a: SpaceLensAnalysis
    /// The scene opened below (a bar in the chart opens it too).
    @State private var expanded: Int?
    @State private var chartSelection: Int?

    var body: some View {
        let bars = a.energyBars
        if !bars.isEmpty {
            Section(L("dramaturg.space.energyPerScene")) {
                // The web's space lens timeline: one bar per scene, its height the spatial energy
                // and its colour how close the people in it are. Clicking a bar opens the scene.
                Chart(bars) { bar in
                    BarMark(x: .value(L("dramaturg.chart.scene"), bar.id + 1), y: .value(L("dramaturg.space.energy"), bar.energy), width: .ratio(0.8))
                        .foregroundStyle(by: .value(L("dramaturg.space.proximity"), SpaceLensAnalysis.proximityTitle(bar.proximity)))
                        .opacity(expanded == nil || expanded == bar.id ? 1 : 0.45)
                }
                .chartForegroundStyleScale(domain: proximityDomain(bars).map(SpaceLensAnalysis.proximityTitle),
                                           range: proximityDomain(bars).map(proximityColor))
                .chartYScale(domain: 0...10)
                .chartXAxisLabel(L("dramaturg.chart.scene"))
                .chartYAxisLabel(L("dramaturg.space.energy"))
                .chartXSelection(value: $chartSelection)
                .onChange(of: chartSelection) { _, number in
                    guard let number, let bar = bars.min(by: { abs($0.id + 1 - number) < abs($1.id + 1 - number) }) else { return }
                    expanded = bar.id
                }
                .frame(height: 160)
                .accessibilityIdentifier("dramaturg.space.chart")
            }
        }
        if !a.diagnostics.isEmpty {
            Section(L("dramaturg.space.diagnosis")) {
                ForEach(Array(a.diagnostics.enumerated()), id: \.offset) { _, d in
                    Label {
                        VStack(alignment: .leading) {
                            Text(d.message)
                            if !d.affectedScenes.isEmpty {
                                Text(affected(d.affectedScenes)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: d.severity == "warning" ? StatusKind.warningSymbol : d.severity == "praise" ? "hand.thumbsup" : "lightbulb")
                            .foregroundStyle((d.severity == "warning" ? StatusKind.warning : d.severity == "praise" ? .success : .info).color)
                            .accessibilityLabel(d.severity == "warning" ? L("dramaturg.diagnostic.warning")
                                                : d.severity == "praise" ? L("dramaturg.diagnostic.praise") : L("dramaturg.diagnostic.suggestion"))
                    }
                }
            }
        }
        if !a.actSpatialProfile.isEmpty {
            Section(L("dramaturg.space.actSpaces")) {
                ForEach(Array(a.actSpatialProfile.enumerated()), id: \.offset) { _, p in
                    LabeledContent(L("dramaturg.act", p.act)) { Text([p.profile, p.dominantProximity].filter { !$0.isEmpty }.joined(separator: " · ")) }
                }
            }
        }
        Section(L("dramaturg.space.scenes")) {
            ForEach(Array(a.scenes.enumerated()), id: \.offset) { i, s in
                DisclosureGroup(isExpanded: Binding(get: { expanded == i }, set: { expanded = $0 ? i : nil })) {
                    VStack(alignment: .leading, spacing: 4) {
                        field(L("dramaturg.space.proximity"), s.proximity)
                        field(L("dramaturg.space.verticality"), s.verticality)
                        field(L("dramaturg.space.light"), s.lightGeography)
                        field(L("dramaturg.space.movement"), s.movement)
                        field(L("dramaturg.space.subtext"), s.subtextNote)
                        ForEach(Array(s.barriers.enumerated()), id: \.offset) { _, b in field(L("dramaturg.space.barrier"), "\(b.object): \(b.symbolism)") }
                        ForEach(Array(s.thresholds.enumerated()), id: \.offset) { _, t in
                            field(L("dramaturg.space.threshold"), t.crossed != true ? t.description
                                  : t.crossedBy.isEmpty ? L("dramaturg.threshold.crossed", t.description)
                                  : L("dramaturg.threshold.crossedBy", t.description, t.crossedBy))
                        }
                    }
                } label: {
                    HStack {
                        Text(s.sceneName.isEmpty ? L("dramaturg.scene", Localization.number(Double(s.sceneIndex ?? i + 1))) : s.sceneName)
                        Spacer()
                        if let e = s.spatialEnergy { Text(L("dramaturg.space.energyValue", Localization.number(Double(Int(e))))).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            emptyNote(a.scenes.isEmpty)
        }
        if !a.visualCallbacks.isEmpty {
            Section(L("dramaturg.space.callbacks")) {
                ForEach(Array(a.visualCallbacks.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading) {
                        Text(c.motif).font(.headline)
                        ForEach(c.variations, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    /// "Scen 3" / "Scener 3 och 5": the scenes a diagnostic is about.
    private func affected(_ scenes: [Int]) -> String {
        let numbers = scenes.map { Localization.number(Double($0)) }
        return scenes.count == 1 ? L("dramaturg.scene", numbers[0]) : L("dramaturg.scenes", Localization.list(numbers))
    }

    @ViewBuilder private func field(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            Text("\(Text("\(title): ").bold())\(value)").font(.callout)
        }
    }

    /// The proximities in the chart (the model's own words, lowercased), closest first; unknown values after.
    private func proximityDomain(_ bars: [SpaceLensAnalysis.EnergyBar]) -> [String] {
        let present = Set(bars.map(\.proximity))
        let known = SpaceLensAnalysis.proximities.filter(present.contains)
        let other = present.subtracting(SpaceLensAnalysis.proximities).sorted()
        return known + other
    }

    /// System colours, so the bars read in light and dark; by the proximity, not by its title.
    private func proximityColor(_ proximity: String) -> Color {
        switch proximity {
        case "claustrophobic": .red // status:ok category: the scale of closeness
        case "intimate": .pink   // warm and close, and not orange: that is the accent
        case "neutral": .gray
        case "distant": .blue // accent:ok category: the scale of closeness
        case "isolated": .purple
        default: .secondary
        }
    }
}

private struct WhatIfResult: View {
    let a: WhatIfAnalysis
    var body: some View {
        Section(L("dramaturg.whatIf.summary")) { Text(a.summary.isEmpty ? "–" : a.summary).textSelection(.enabled) }
        Section(L("dramaturg.whatIf.impacts")) {
            ForEach(Array(a.impacts.enumerated()), id: \.offset) { _, i in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(i.area).font(.headline)
                        Text(severity(i.severity)).font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(color(i.severity).opacity(0.2), in: .capsule)
                    }
                    Text(i.description).foregroundStyle(.secondary)
                }
            }
            emptyNote(a.impacts.isEmpty)
        }
    }

    private func severity(_ s: String) -> String { s == "high" ? L("dramaturg.whatIf.high") : s == "low" ? L("dramaturg.whatIf.low") : L("dramaturg.whatIf.medium") }
    private func color(_ s: String) -> Color { s == "high" ? .red : s == "low" ? .green : .indigo } // status:ok category: how large a consequence is (a tint behind the word); the middle is not orange (the accent) or yellow (a warning)
}

private struct GenreResult: View {
    let a: GenreComparison
    var body: some View {
        Section(L("dramaturg.genre.films")) {
            ForEach(Array(a.films.enumerated()), id: \.offset) { _, f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(f.title).font(.headline)
                        Spacer()
                        if let v = f.similarityValue { ProgressView(value: min(max(v <= 1 ? v * 100 : v, 0), 100), total: 100).frame(width: 60) }
                        Text(f.similarity).font(.caption).foregroundStyle(.secondary)
                    }
                    if !f.notes.isEmpty { Text(f.notes).foregroundStyle(.secondary) }
                }
            }
            emptyNote(a.films.isEmpty)
        }
        Section(L("dramaturg.genre.strengths")) { ForEach(a.strengths, id: \.self) { Label($0, systemImage: "checkmark.circle") }; emptyNote(a.strengths.isEmpty) }
        Section(L("dramaturg.genre.gaps")) { ForEach(a.gaps, id: \.self) { Label($0, systemImage: "circle.dashed") }; emptyNote(a.gaps.isEmpty) }
    }
}
