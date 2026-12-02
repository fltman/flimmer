import SwiftUI
import SparkKit

/// AI shot suggestions. Analysis is paid (one LLM call) and runs only from the button;
/// results are kept for the project session so reopening the sheet doesn't pay again.
struct ShotSuggestionsSheet: View {
    let session: ProjectSession
    @State private var scope: Scope = .currentScene
    @State private var paid = PaidActionPresenter()
    @State private var analyzing = false
    @State private var applying: Set<String> = []
    @State private var message: String?
    @State private var revision = 0

    init(session: ProjectSession) { self.session = session }

    enum Scope: Hashable { case currentScene, all }

    private var tools: ProductionToolsState { ProductionToolsState.of(session) }
    private var currentSceneId: String? { session.store.selectedSceneId ?? session.store.scenes.first?.id }
    private var visible: [ShotSuggestion] {
        _ = revision
        return tools.suggestions.filter { !tools.dismissedSuggestions.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                // action: sheets.shotforslagAnalysera
                Picker(L("suggestions.analyze"), selection: $scope) {
                    Text(currentSceneId.map { L("suggestions.scene", session.store.sceneName($0)) } ?? L("suggestions.currentScene")).tag(Scope.currentScene)
                    Text(L("suggestions.allScenes", Localization.number(Double(session.store.scenes.count)))).tag(Scope.all)
                }
                .fixedSize()
                // action: sheets.shotforslagAnalysera
                Button(L("promptInfo.analyze"), systemImage: "sparkles") {
                    paid.ask(PaidAction(.analysis, title: L("suggestions.analyze.title"),
                                        detail: scope == .all ? L("suggestions.analyze.detail.all") : L("suggestions.analyze.detail.scene"),
                                        price: .fixed(.unknown))) { Task { await analyze() } }
                }
                    .sparkProminentButton()
                    .disabled(analyzing || !session.canEdit || session.store.scenes.isEmpty || (scope == .currentScene && currentSceneId == nil))
                    .help(session.canEdit ? "" : L("suggestions.needEdit"))
                if analyzing { ProgressView().controlSize(.small) }
                Spacer()
                ProductionPaidNote(text: L("suggestions.paidNote"))
                TextPriceLine(.fixed(.unknown), workspaceId: nil)
            }
            .padding(12)
            Divider()
            List {
                ForEach(ShotSuggestion.Severity.allCases, id: \.self) { severity in
                    let items = visible.filter { $0.severity == severity }
                    if !items.isEmpty {
                        Section(L("suggestions.priority", severity.title, Localization.number(Double(items.count)))) {
                            ForEach(items) { row($0) }
                        }
                    }
                }
            }
            .overlay {
                if visible.isEmpty, !analyzing {
                    ContentUnavailableView(tools.suggestionsAnalyzedAt == nil ? L("suggestions.empty") : L("suggestions.emptyLeft"),
                                           systemImage: "lightbulb",
                                           description: Text(tools.suggestionsAnalyzedAt == nil
                                                             ? L("suggestions.empty.text")
                                                             : L("suggestions.emptyLeft.text")))
                }
            }
            HStack {
                if let at = tools.suggestionsAnalyzedAt {
                    Text(L("suggestions.lastAnalysis", at.formatted(date: .omitted, time: .shortened))).font(.caption).foregroundStyle(.secondary)
                }
                ToolMessage(text: message)
                Spacer()
                if !visible.isEmpty {
                    // action: sheets.shotforslagAvfardaAlla
                    Button(L("suggestions.dismissAll")) {
                        tools.dismissedSuggestions.formUnion(visible.map(\.id))
                        revision += 1
                    }
                    .controlSize(.small)
                    .help(L("suggestions.dismissAll.help"))
                    .accessibilityIdentifier("suggestions.dismissAll")
                }
            }
            .padding(.horizontal, 12)
        }
        .toolSheet(L("suggestions.title"), subtitle: L("suggestions.subtitle"), size: .medium)
        .paidConfirmation(paid)
    }

    private func row(_ s: ShotSuggestion) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: s.icon).foregroundStyle(Color.sparkAccent).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(s.title).font(.headline)
                    Text(s.typeTitle).font(.caption).foregroundStyle(.secondary)
                }
                Text(s.description).font(.callout)
                if let d = s.suggestedDescription, d != s.description {
                    Text(L("chainOfTitle.suggestion", d)).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if let id = s.sceneId { Text(session.store.sceneName(id)).font(.caption) }
                    if let t = s.suggestedShotType { Text(ShotType(rawValue: t)?.title ?? t).font(.caption) }
                    if let m = s.suggestedCameraMovement { Text(m).font(.caption) }
                    if let after = s.afterShotId, let shot = session.store.shot(after) { Text(L("suggestions.after", shot.name)).font(.caption) }
                }
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                // action: sheets.shotforslagLaggTillForeslagenShot
                Button(L("suggestions.addShot")) { Task { await apply(s) } }
                    .disabled(!s.canApply || !session.canEdit || applying.contains(s.id))
                    .help(s.canApply ? L("suggestions.addShot.help") : L("suggestions.noScene"))
                // action: sheets.shotforslagAvfarda
                Button(L("changes.dismiss")) { tools.dismissedSuggestions.insert(s.id); revision += 1 }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func analyze() async {
        analyzing = true; defer { analyzing = false }
        do {
            let ids = scope == .all ? nil : currentSceneId.map { [$0] }
            let api = session.api, projectId = session.project.id
            // The same scenes and shots again after a lost answer: the same run id, and the server's
            // saved answer. Anything changed in them since: a new run, and a new paid call.
            let input = PaidRunInput.shotSuggestions(session.store, sceneIds: ids)
            let result = try await tools.paidRuns.run("suggestions:\(ids?.joined(separator: ",") ?? "all")", input: input) { runId in
                try await api.analyzeShotSuggestions(projectId: projectId, sceneIds: ids, clientRunId: runId)
            }
            tools.suggestions = result.sorted { $0.severity < $1.severity }
            tools.dismissedSuggestions = []
            tools.suggestionsAnalyzedAt = Date()
            revision += 1
            message = result.isEmpty ? L("suggestions.none") : nil
        } catch { message = L("changes.failed", UserFacingError.message(for: error)) }
    }

    private func apply(_ s: ShotSuggestion) async {
        applying.insert(s.id); defer { applying.remove(s.id) }
        do {
            let shot = try await session.api.applyShotSuggestion(projectId: session.project.id, s)
            tools.dismissedSuggestions.insert(s.id)
            revision += 1
            await session.store.load()
            message = L("suggestions.added", shot.name)
        } catch { message = UserFacingError.message(for: error) }
    }
}
