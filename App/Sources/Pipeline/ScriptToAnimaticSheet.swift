import SwiftUI
import SparkKit

/// "Från manus till animatic": one guided flow from a screenplay to scenes, shots, a radio
/// play and an animatic linked to it. Everything here is free (the script is parsed locally,
/// no AI model is called); generating voices is the only paid step and is not started here.
///
/// `scriptId` preselects a script (nil = the project's newest). `liveBlocks` is the open
/// editor's current text for that script; without it the stored script is read.
struct ScriptToAnimaticSheet: View {
    let session: ProjectSession
    let scriptId: String?
    let liveBlocks: [ScreenplayBlock]?

    @Environment(\.dismiss) private var dismiss
    @State private var scripts: [ScriptDocument] = []
    @State private var selectedScript: String?
    @State private var plan = ScriptAnimaticPlan(scenes: [])
    @State private var options = ScriptAnimaticPlan.Options()
    @State private var name = ""
    @State private var storyId = ""
    @State private var loading = true
    @State private var loadError: String?
    @State private var phase: Phase = .preview
    @State private var run: ScriptAnimaticRun
    @State private var runTask: Task<Void, Never>?
    @State private var opened: Destination?

    enum Phase { case preview, run }

    enum Destination: String, Identifiable {
        case radioPlay, animatic
        var id: String { rawValue }
    }

    init(session: ProjectSession, scriptId: String?, liveBlocks: [ScreenplayBlock]? = nil) {
        self.session = session
        self.scriptId = scriptId
        self.liveBlocks = liveBlocks
        _run = State(initialValue: ScriptAnimaticRun(api: session.api, projectId: session.project.id))
    }

    /// The project's current scenes and shots, as the store has them.
    private var existing: ProjectStructureSnapshot {
        ProjectStructureSnapshot(scenes: session.store.scenes.map {
            .init(id: $0.id, name: $0.scene.name, sortOrder: $0.scene.sortOrder, shots: session.store.shots(in: $0.id))
        })
    }

    private var title: String {
        let t = name.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? (scripts.first { $0.id == selectedScript }?.name ?? L("scriptToAnimatic.defaultName")) : t
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch phase {
            case .preview: preview
            case .run: progress
            }
        }
        .toolSheetForm(L("scriptToAnimatic.title"), subtitle: L("scriptToAnimatic.subtitle"), size: .large) { footer }
        .task { await load() }
        .onDisappear { runTask?.cancel() }
        .appSheet(item: $opened) { destination in
            switch destination {
            case .radioPlay: RadioPlaySheet(session: session)
            case .animatic: AnimaticSheet(session: session)
            }
        }
    }

    // MARK: Header

    private var currentStep: Int {
        if phase == .preview { return 1 }
        return run.isFinished ? 3 : 2
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Array([L("scriptToAnimatic.step.script"), L("scriptToAnimatic.step.review"),
                                L("scriptToAnimatic.step.create"), L("scriptToAnimatic.step.done")].enumerated()), id: \.offset) { i, label in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).accessibilityHidden(true) }
                    Text(label)
                        .font(.callout.weight(i == currentStep ? .semibold : .regular))
                        .foregroundStyle(i <= currentStep ? .primary : .secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(i == currentStep ? AnyShapeStyle(Color.sparkAccentFill.opacity(0.18)) : AnyShapeStyle(.clear), in: .capsule)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("scriptToAnimatic.step.spoken", (currentStep + 1).formatted(.number.locale(Localization.locale))))
    }

    /// The sheet's one button row (the shared chrome puts it bottom right).
    @ViewBuilder
    private var footer: some View {
        switch phase {
        case .preview:
            if !session.canEdit {
                Label(L("scriptToAnimatic.readOnly"), systemImage: "lock").font(.callout).foregroundStyle(.secondary)
            }
            // action: sheets.franManusTillAnimaticSkapa
            ToolSheetFormActions(
                confirmTitle: ScriptAnimaticDiff(plan: plan, existing: existing).isSatisfied
                    ? L("scriptToAnimatic.create.radioPlayAndAnimatic") : L("scriptToAnimatic.create.all"),
                isDisabled: plan.isEmpty || !session.canEdit || loading) { start() }
        case .run:
            if run.isRunning {
                ProgressView().controlSize(.small)
                Text(L("scriptToAnimatic.creating")).foregroundStyle(.secondary)
                // action: sheets.franManusTillAnimaticAvbryt
                Button(L("common.cancel")) { runTask?.cancel() }
            } else {
                // action: chrome.visaEllerDolj
                Button(L("scriptToAnimatic.backToPlan")) { phase = .preview }
                if run.failure != nil {
                    // action: sheets.franManusTillAnimaticForsok
                    Button(L("common.retry")) { start() }.sparkDefaultAction()
                }
                // action: chrome.stangUtanAndring
                Button(run.isFinished ? L("common.done") : L("common.close")) { dismiss() }
                    // The default button is filled with white text: the readable fill then (SparkTheme).
                    .keyboardShortcut(run.isFinished ? .defaultAction : .cancelAction).tint(run.isFinished ? Color.sparkAccentFill : Color.sparkAccent)
            }
        }
    }

    // MARK: Steps 1–2: script and preview

    private var preview: some View {
        let diff = ScriptAnimaticDiff(plan: plan, existing: existing)
        let existingShots = Set(diff.scenes.flatMap(\.shots).filter(\.exists).map(\.id))
        let existingScenes = Set(diff.scenes.filter(\.exists).map(\.id))
        return VStack(spacing: 0) {
            Form {
                // action: sheets.franManusTillAnimaticSkapa
                Picker(L("scriptToAnimatic.script"), selection: $selectedScript) {
                    ForEach(scripts) { Text($0.name).tag(Optional($0.id)) }
                }
                .disabled(scripts.isEmpty)
                // action: sheets.franManusTillAnimaticSkapa
                FormTextField(L("scriptToAnimatic.name"), text: $name, prompt: title, width: 300)
                if session.store.stories.count > 1 {
                    // action: sheets.franManusTillAnimaticSkapa
                    Picker(L("scriptToAnimatic.story"), selection: $storyId) {
                        ForEach(session.store.stories) { Text($0.name).tag($0.id) }
                    }
                }
                // action: sheets.franManusTillAnimaticSkapa
                Toggle(L("scriptToAnimatic.includeAction"), isOn: $options.includeAction)
                // action: sheets.franManusTillAnimaticSkapa
                Toggle(L("scriptToAnimatic.mergeAction"), isOn: $options.mergeConsecutiveAction)
                    .disabled(!options.includeAction)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selectedScript) { rebuild() }
            .onChange(of: options) { rebuild() }

            Divider()
            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    ContentUnavailableView(L("scriptToAnimatic.loadFailed"), systemImage: StatusKind.errorSymbol, description: Text(loadError))
                } else if scripts.isEmpty {
                    ContentUnavailableView(L("scriptToAnimatic.noScripts"), systemImage: "text.page",
                                           description: Text(L("scriptToAnimatic.noScripts.text")))
                } else if plan.scenes.isEmpty {
                    ContentUnavailableView(L("scriptToAnimatic.emptyScript"), systemImage: "text.page",
                                           description: Text(L("scriptToAnimatic.emptyScript.text")))
                } else {
                    List {
                        ForEach($plan.scenes) { $scene in
                            Section {
                                if scene.isIncluded {
                                    ForEach($scene.shots) { $shot in
                                        ShotRow(shot: $shot, exists: existingShots.contains(shot.id))
                                    }
                                }
                            } header: {
                                HStack {
                                    // action: sheets.franManusTillAnimaticSkapa
                                    Toggle(L("scriptToAnimatic.scene.include", scene.name), isOn: $scene.isIncluded).labelsHidden()
                                    // action: sheets.franManusTillAnimaticSkapa
                                    TextField(L("scriptToAnimatic.scene.name"), text: $scene.name).followsAccessibilityValue($scene.name).textFieldStyle(.plain).font(.headline)
                                        .disabled(!scene.isIncluded)
                                    Spacer()
                                    Text(L("count.shots.app", count: scene.includedShots.count)).font(.caption).foregroundStyle(.secondary)
                                    StatusTag(exists: existingScenes.contains(scene.id), included: scene.isIncluded)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if !plan.scenes.isEmpty {
                    Text(diff.summary).font(.callout.weight(.medium))
                    Text(L("scriptToAnimatic.preview.footer", count: plan.segments.count,
                           L("scriptToAnimatic.preview.voices", count: plan.speakers.count),
                           L("scriptToAnimatic.preview.characters", count: plan.billableCharacters)))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if liveBlocks == nil || selectedScript != scriptId {
                        Text(L("scriptToAnimatic.preview.stored"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, plan.scenes.isEmpty ? 0 : 10)
        }
    }

    private struct StatusTag: View {
        let exists: Bool
        let included: Bool
        var body: some View {
            Text(!included ? L("scriptToAnimatic.tag.skipped") : exists ? L("scriptToAnimatic.tag.exists") : L("scriptToAnimatic.tag.new"))
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(included && !exists ? AnyShapeStyle(Color.sparkAccentFill.opacity(0.2)) : AnyShapeStyle(.quaternary), in: .capsule)
                .foregroundStyle(included ? .primary : .secondary)
        }
    }

    private struct ShotRow: View {
        @Binding var shot: ScriptAnimaticPlan.PlannedShot
        let exists: Bool

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // action: sheets.franManusTillAnimaticSkapa
                Toggle(L("scriptToAnimatic.shot.include"), isOn: $shot.isIncluded).labelsHidden()
                Image(systemName: shot.kind == .dialogue ? "text.bubble" : "film")
                    .foregroundStyle(.secondary).frame(width: 18)
                    .accessibilityLabel(shot.kind == .dialogue ? L("scriptToAnimatic.shot.line") : L("scriptToAnimatic.shot.action"))
                    .help(shot.kind == .dialogue ? L("scriptToAnimatic.shot.line") : L("scriptToAnimatic.shot.action.help"))
                if shot.kind == .dialogue {
                    TextField(L("scriptToAnimatic.shot.speaker"), text: $shot.speaker).followsAccessibilityValue($shot.speaker).textFieldStyle(.plain).fontWeight(.semibold).frame(width: 130)
                    TextField(L("scriptToAnimatic.shot.line"), text: $shot.line, axis: .vertical).followsAccessibilityValue($shot.line).textFieldStyle(.plain).lineLimit(1...4)
                } else {
                    TextField(L("scriptToAnimatic.shot.action"), text: $shot.description, axis: .vertical).followsAccessibilityValue($shot.description).textFieldStyle(.plain).lineLimit(1...4)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(shot.estimatedDuration, format: .number.precision(.fractionLength(1))).font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary).help(L("scriptToAnimatic.shot.duration.help"))
                StatusTag(exists: exists, included: shot.isIncluded)
            }
            .opacity(shot.isIncluded ? 1 : 0.45)
        }
    }

    // MARK: Steps 3–4: create and summary

    private var progress: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(ScriptAnimaticRun.Step.allCases) { step in
                        StepRow(title: step.title, state: run.state(of: step))
                    }
                    if let failure = run.failure, !run.isRunning {
                        VStack(alignment: .leading, spacing: 6) {
                            StatusLabel(.error, L("scriptToAnimatic.failed", failure.step.title))
                                .font(.headline)
                            Text(UserFacingError.message(for: failure.message)).textSelection(.enabled)
                            Text(L("scriptToAnimatic.failed.text"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StatusKind.error.bandBackground, in: .rect(cornerRadius: 10))
                    }
                    if run.isFinished { summary }
                }
                .padding(20)
            }
        }
    }

    private struct StepRow: View {
        let title: String
        let state: ScriptAnimaticRun.StepState

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                icon.frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    switch state {
                    case .pending:
                        Text(L("scriptToAnimatic.step.waiting")).font(.callout).foregroundStyle(.secondary)
                    case .running(let done, let total):
                        if total > 0 {
                            ProgressView(value: Double(done), total: Double(total)) {
                                Text(L("scriptToAnimatic.step.progress", done.formatted(.number.locale(Localization.locale)),
                                       total.formatted(.number.locale(Localization.locale)))).font(.callout)
                            }
                                .frame(maxWidth: 320)
                        } else {
                            Text(L("scriptToAnimatic.step.working")).font(.callout).foregroundStyle(.secondary)
                        }
                    case .done(let text), .skipped(let text):
                        Text(text).font(.callout).foregroundStyle(.secondary)
                    case .failed:
                        Text(L("scriptToAnimatic.step.failed")).font(.callout)
                    }
                }
            }
        }

        @ViewBuilder private var icon: some View {
            switch state {
            case .pending: Image(systemName: "circle").foregroundStyle(.tertiary).accessibilityHidden(true)
            case .running: ProgressView().controlSize(.small)
            case .done: StatusSymbol(.success)
            case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
            case .failed: StatusSymbol(.error)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusLabel(.success, L("scriptToAnimatic.done")).font(.title3.bold())
            Text(L("scriptToAnimatic.summary.created", Localization.list([L("count.scenes.app", count: run.createdScenes),
                                                                L("count.shots.app", count: run.createdShots)])))
            if let play = run.radioPlay {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("scriptToAnimatic.summary.cost.title"), systemImage: "creditcard").font(.headline)
                    Text(L("scriptToAnimatic.summary.cost.text", count: play.characters.count))
                        .fixedSize(horizontal: false, vertical: true)
                    CostNote(L("scriptToAnimatic.summary.cost.lines", count: play.segments.count), elevenLabsCharacters: play.billableCharacters)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StatusKind.warning.bandBackground, in: .rect(cornerRadius: 10))
            } else {
                Text(L("scriptToAnimatic.summary.noDialogue")).foregroundStyle(.secondary)
            }
            HStack {
                if run.radioPlay != nil {
                    // action: sheets.oppnaHorspeletEllerAnimaticen
                    Button(L("scriptToAnimatic.openRadioPlay"), systemImage: "theatermasks") { opened = .radioPlay }
                }
                if run.animatic != nil {
                    // action: sheets.oppnaHorspeletEllerAnimaticen
                    Button(L("scriptToAnimatic.openAnimatic"), systemImage: "film.stack") { opened = .animatic }
                }
            }
            if let animatic = run.animatic {
                Text(L("scriptToAnimatic.summary.animatic", count: animatic.timeline.count, animatic.name,
                       Localization.number(animatic.duration.rounded(), fractionDigits: 0...0)))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 6)
    }

    // MARK: Actions

    private func load() async {
        defer { loading = false }
        if storyId.isEmpty { storyId = session.store.stories.first?.id ?? "" }
        do {
            scripts = try await session.api.scriptDocuments(projectId: session.project.id)
            selectedScript = scripts.first { $0.id == scriptId }?.id ?? scripts.first?.id
            loadError = nil
            rebuild()
        } catch {
            loadError = UserFacingError.message(for: error)
        }
    }

    /// Parses the selected script again (edits made in the preview are replaced).
    private func rebuild() {
        guard let script = scripts.first(where: { $0.id == selectedScript }) else {
            plan = ScriptAnimaticPlan(scenes: [])
            return
        }
        let blocks = (script.id == scriptId ? liveBlocks : nil) ?? script.blocks
        plan = ScriptAnimaticPlan(blocks: blocks, options: options)
    }

    private func start() {
        guard !run.isRunning else { return }
        phase = .run
        let plan = plan, title = title, story = storyId.isEmpty ? nil : storyId
        runTask = Task {
            await run.run(plan: plan, name: title, storyId: story)
            // Show the new scenes and shots in the rest of the app (also after a failure).
            await session.store.load()
        }
    }
}
