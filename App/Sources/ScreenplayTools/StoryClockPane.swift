import SwiftUI
import Charts
import SparkKit

/// Story Clock (Dramaturg): the saved clock of a story (free to read), a paid "Analysera"
/// that maps the script onto the eight beats and saves it to the story, and free manual
/// placement of the story's scenes on the beats.
struct StoryClockPane: View {
    let api: APIClient
    let projectId: String
    /// For the price in the confirmation.
    let workspaceId: String
    let scriptId: String
    let session: ScreenplaySession
    @State private var stories: [StoryClockState] = []
    @State private var paid = PaidActionPresenter()
    @State private var scriptStoryId: String?
    @State private var targetId: String?
    @State private var loading = true
    @State private var running = false
    @State private var saving = false
    @State private var error: String?
    /// The last result when the server had no story to save it to.
    @State private var unsaved: StoryClockAnalysis?

    private var target: StoryClockState? { stories.first { $0.id == targetId } }
    private var clock: StoryClockAnalysis? { target?.clock ?? unsaved }
    private var scriptText: String { ScreenplayText.plainText(from: session.blocks) }

    var body: some View {
        Form {
            Section {
                // action: script.analyseraBerattelseklockanBetaltSparas
                Picker(L("storyClock.story"), selection: $targetId) {
                    if targetId == nil { Text(L("storyClock.chooseStory")).tag(String?.none) }
                    ForEach(stories) { s in
                        Text(s.id == scriptStoryId ? L("storyClock.story.ofScript", s.name) : s.name).tag(Optional(s.id))
                    }
                }
                .disabled(stories.isEmpty)
                Text(targetNote).font(.caption).foregroundStyle(.secondary)
                HStack {
                    // action: script.analyseraBerattelseklockanBetaltSparas
                    Button(clock == nil ? L("storyClock.analyze") : L("storyClock.analyzeAgain"), systemImage: "sparkles") {
                        paid.ask(.analysis(title: L("storyClock.confirm.title"),
                                           detail: L("dramaturg.confirm.detail", count: scriptText.count),
                                           characters: scriptText.count, workspaceId: workspaceId)) { Task { await analyze() } }
                    }
                        .disabled(running || loading || !session.canEdit || session.blocks.isEmpty)
                        .paidConfirmation(paid)
                    if running || loading || saving { ProgressView().controlSize(.small) }
                    Spacer(minLength: 4)
                    // action: chrome.visaEllerDolj
                    Button(L("storyClock.reload"), systemImage: "arrow.clockwise") { Task { await load() } }
                        .labelStyle(.iconOnly)
                        .help(L("storyClock.reload.help"))
                        .disabled(loading)
                }
                PaidNote(text: L("storyClock.paidNote", count: scriptText.count))
                TextPriceLine(.llm(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: workspaceId)
                if !session.canEdit { Text(L("storyClock.readOnly")).font(.caption).foregroundStyle(.secondary) }
                ToolError(message: error)
            }
            if let clock {
                if target?.clock == nil {
                    Section { StatusLabel(.info, L("storyClock.unsaved")) }
                }
                Section(L("storyClock.dial.section")) {
                    StoryClockDial(clock: clock, state: target).frame(height: 280).frame(maxWidth: .infinity)
                }
            }
            if clock != nil || target != nil { beatsSection }
            if let clock { analysisSections(clock) }
            if clock == nil, !loading, target != nil {
                Section { Text(L("storyClock.noClock")).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .task { await load() }
    }

    private var targetNote: String {
        if stories.isEmpty { return L("storyClock.note.noStories") }
        if targetId == nil { return L("storyClock.note.noTarget") }
        return L("storyClock.note.target")
    }

    // MARK: Beats

    private var beatsSection: some View {
        Section {
            ForEach(StoryClock.beats) { beat in
                let analysed = clock?.beat(at: beat.position)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(beat.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                        Text(beat.title).font(.headline)
                        Text(L("storyClock.act", Localization.number(Double(StoryClock.act(forPosition: beat.position))))).font(.caption)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(actColor(StoryClock.act(forPosition: beat.position)).opacity(0.2), in: .capsule)
                        Spacer(minLength: 0)
                    }
                    // On its own row: scene names are long and the inspector is narrow.
                    if let target {
                        // action: script.knytScenTillTakt
                        Picker(L("storyClock.sceneFor", beat.title), selection: sceneBinding(beat.position, in: target)) {
                            Text(L("storyClock.noScene")).tag(String?.none)
                            ForEach(target.scenes) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .labelsHidden()
                        .disabled(!session.canEdit || saving || target.scenes.isEmpty)
                    }
                    if let analysed, !analysed.description.isEmpty { Text(analysed.description).foregroundStyle(.secondary) }
                    if target == nil, let name = analysed?.sceneName, !name.isEmpty {
                        Text(L("storyClock.scene", name)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(L("storyClock.beats"))
        } footer: {
            if let target, target.scenes.isEmpty {
                Text(L("storyClock.noScenes")).font(.caption)
            }
        }
    }

    private func sceneBinding(_ position: Int, in state: StoryClockState) -> Binding<String?> {
        Binding(get: { state.scene(at: position)?.id },
                set: { id in Task { await assign(id, to: position, in: state) } })
    }

    @ViewBuilder private func analysisSections(_ clock: StoryClockAnalysis) -> some View {
        let b = clock.balance
        let acts = [b.act1, b.act2, b.act3, b.act4]
        if acts.contains(where: { $0 != nil }) {
            Section(L("storyClock.balance")) {
                Chart {
                    ForEach(Array(acts.enumerated()), id: \.offset) { i, v in
                        BarMark(x: .value(L("storyClock.chart.share"), v ?? 0), y: .value(L("storyClock.chart.act"), L("storyClock.act", Localization.number(Double(i + 1)))))
                            .foregroundStyle(actColor(i + 1))
                            .annotation(position: .trailing) {
                                Text(v.map { ($0 / 100).formatted(.percent.precision(.fractionLength(0)).locale(Localization.locale)) } ?? "–").font(.caption)
                            }
                    }
                }
                .chartXScale(domain: 0...max(50, (acts.compactMap { $0 }.max() ?? 0) + 10))
                .frame(height: 130)
            }
        }
        if !clock.symmetryPairs.isEmpty {
            Section(L("storyClock.mirrors")) {
                ForEach(Array(clock.symmetryPairs.enumerated()), id: \.offset) { _, p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(title(p.posA)) ↔ \(title(p.posB))").font(.headline)
                        if !p.relationship.isEmpty { Text(p.relationship).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        if !clock.suggestions.isEmpty {
            Section(L("storyClock.suggestions")) { ForEach(clock.suggestions, id: \.self) { Label($0, systemImage: "lightbulb") } }
        }
    }

    private func title(_ position: Int?) -> String {
        guard let position, let beat = StoryClock.beats.first(where: { $0.position == position }) else { return "–" }
        return beat.title
    }

    // MARK: Actions

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let clocks = api.storyClocks(projectId: projectId)
            async let docs = api.scriptDocuments(projectId: projectId)
            stories = try await clocks
            scriptStoryId = try await docs.first { $0.id == scriptId }?.storyId
            if targetId == nil || !stories.contains(where: { $0.id == targetId }) {
                // Where the server would save without an explicit story.
                targetId = scriptStoryId.flatMap { id in stories.first { $0.id == id }?.id } ?? (stories.count == 1 ? stories[0].id : nil)
            }
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func analyze() async {
        running = true
        error = nil
        defer { running = false }
        do {
            let r = try await api.analyzeStoryClock(projectId: projectId, content: scriptText, storyId: targetId, scriptId: scriptId)
            if let saved = r.storyId {
                unsaved = nil
                targetId = saved
                await load()
            } else {
                unsaved = r.analysis
            }
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func assign(_ sceneId: String?, to position: Int, in state: StoryClockState) async {
        guard sceneId != state.scene(at: position)?.id else { return }
        saving = true
        error = nil
        defer { saving = false }
        let change = state.assignment(sceneId: sceneId, toPosition: position)
        do {
            if !change.assignments.isEmpty || change.storyClockData != nil {
                try await api.saveClockAssignments(projectId: projectId, storyId: state.id,
                                                   assignments: change.assignments, storyClockData: change.storyClockData)
            }
            await load()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

func actColor(_ act: Int) -> Color {
    switch act {
    case 1: .blue // accent:ok category: the act's colour
    case 2: .green // status:ok category: the act's colour
    case 3: .pink   // not orange: that is the accent
    default: .purple
    }
}

/// The circular clock: act quadrants, the eight beats with their scenes, mirror lines.
private struct StoryClockDial: View {
    let clock: StoryClockAnalysis
    let state: StoryClockState?

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2 - 56
            func point(_ position: Int, _ r: CGFloat) -> CGPoint {
                let angle = Double(position) / 8 * 2 * .pi - .pi / 2
                return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            }
            // Act quadrants (two beats each, starting at 12:00).
            for act in 0..<4 {
                var wedge = Path()
                wedge.move(to: center)
                wedge.addArc(center: center, radius: radius, startAngle: .degrees(Double(act) * 90 - 90),
                             endAngle: .degrees(Double(act) * 90), clockwise: false)
                wedge.closeSubpath()
                ctx.fill(wedge, with: .color(actColor(act + 1).opacity(0.08)))
                let mid = Double(act) * 90 - 45
                let label = CGPoint(x: center.x + radius * 0.45 * cos(mid * .pi / 180), y: center.y + radius * 0.45 * sin(mid * .pi / 180))
                ctx.draw(Text(L("storyClock.act.dial", Localization.number(Double(act + 1)))).font(.caption2.bold()).foregroundStyle(actColor(act + 1)), at: label)
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                       with: .color(.secondary.opacity(0.4)), lineWidth: 1)
            // Mirror pairs.
            for a in 0..<4 {
                var line = Path()
                line.move(to: point(a, radius))
                line.addLine(to: point(StoryClock.mirror(of: a), radius))
                ctx.stroke(line, with: .color(.secondary.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            for beat in StoryClock.beats {
                let p = point(beat.position, radius)
                let scene = state?.scene(at: beat.position)?.name ?? clock.beat(at: beat.position)?.sceneName
                let filled = scene?.isEmpty == false
                let color = actColor(StoryClock.act(forPosition: beat.position))
                let dot = CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)
                ctx.fill(Path(ellipseIn: dot), with: .color(filled ? color : Color.secondary.opacity(0.2)))
                ctx.stroke(Path(ellipseIn: dot), with: .color(color), lineWidth: 1.5)
                ctx.draw(Text("\(beat.position)").font(.caption2.bold()).foregroundStyle(filled ? .white : .secondary), at: p)
                let outer = point(beat.position, radius + 30)
                ctx.draw(Text("\(beat.time) \(beat.title)").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: outer.x, y: outer.y - 7))
                if let scene, filled {
                    ctx.draw(Text(scene).font(.caption2.bold()), at: CGPoint(x: outer.x, y: outer.y + 7))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L("storyClock.title"))
        .accessibilityValue(StoryClock.beats.map { b in
            "\(b.title): \(state?.scene(at: b.position)?.name ?? clock.beat(at: b.position)?.sceneName ?? L("storyClock.noScene.spoken"))"
        }.joined(separator: ", "))
    }
}
