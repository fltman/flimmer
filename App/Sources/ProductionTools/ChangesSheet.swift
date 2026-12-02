import SwiftUI
import SparkKit

/// Change propagation: which parts of the production a change affects. The impact
/// analysis is paid (one LLM call); listing and marking events is free.
struct ChangesSheet: View {
    let session: ProjectSession
    @State private var events: [ChangeEvent] = []
    @State private var filter: ChangeEvent.Status? = .pending
    @State private var sourceType: ChangeEvent.SourceType = .character
    @State private var sourceId: String?
    @State private var description = ""
    @State private var scripts: [Script] = []
    @State private var shootDays: [ShootDay] = []
    @State private var paid = PaidActionPresenter()
    @State private var analyzing = false
    @State private var message: String?

    init(session: ProjectSession) { self.session = session }

    private struct Source: Identifiable, Hashable { let id: String; let name: String }

    private var sources: [Source] {
        switch sourceType {
        case .script: scripts.map { Source(id: $0.id, name: $0.name) }
        case .scene: session.store.scenes.map { Source(id: $0.id, name: "\($0.story.name) › \($0.scene.name)") }
        case .character: session.library.entities(of: .character).map { Source(id: $0.id, name: $0.name) }
        case .location: session.library.entities(of: .location).map { Source(id: $0.id, name: $0.name) }
        case .prop: session.library.entities(of: .prop).map { Source(id: $0.id, name: $0.name) }
        case .schedule: shootDays.map { Source(id: $0.id, name: Self.dayName($0)) }
        }
    }

    private var filtered: [ChangeEvent] { filter.map { f in events.filter { $0.propagationStatus == f } } ?? events }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    // The grouped form shows the titles beside the menus; VoiceOver gets them from here.
                    // action: sheets.andringarAnalyseraSpridning
                    Picker(L("changes.what"), selection: $sourceType) {
                        ForEach(ChangeEvent.SourceType.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityLabel(L("changes.what"))
                    .accessibilityIdentifier("changes.what")
                    // action: sheets.andringarAnalyseraSpridning
                    Picker(L("changes.which"), selection: $sourceId) {
                        Text(L("changes.choose")).tag(String?.none)
                        ForEach(sources) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .accessibilityLabel(L("changes.which"))
                    .accessibilityIdentifier("changes.which")
                    FormTextArea(L("changes.describe"), text: $description,
                                 prompt: L("changes.describe.prompt"), lines: 2...4)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            ProductionPaidNote(text: L("changes.paidNote"))
                            TextPriceLine(.fixed(.unknown), workspaceId: nil)
                        }
                        Spacer()
                        if analyzing { ProgressView().controlSize(.small) }
                        // action: sheets.andringarAnalyseraSpridning
                        Button(L("changes.analyze"), systemImage: "point.3.filled.connected.trianglepath.dotted") {
                            paid.ask(PaidAction(.analysis, title: L("changes.analyze.title"),
                                                detail: L("changes.analyze.detail"),
                                                price: .fixed(.unknown))) { Task { await propagate() } }
                        }
                            .disabled(sourceId == nil || description.trimmingCharacters(in: .whitespaces).isEmpty || analyzing || !session.canEdit)
                    }
                } header: {
                    Text(L("changes.new"))
                }
            }
            .formStyle(.grouped)
            // Tall enough for the whole form: the button row must never scroll out of sight.
            .frame(height: 296)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: sourceType) { sourceId = nil }

            HStack {
                // action: sheets.andringarLas
                Picker(L("board.status"), selection: $filter) {
                    Text(L("changes.all")).tag(ChangeEvent.Status?.none)
                    ForEach(ChangeEvent.Status.allCases) { s in
                        Text("\(s.title) (\(events.filter { $0.propagationStatus == s }.count))").tag(Optional(s))
                    }
                }
                .sparkSegmented().fixedSize()
                .accessibilityLabel(L("board.status"))
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 6)

            List(filtered) { row($0) }
                .overlay {
                    if filtered.isEmpty {
                        ContentUnavailableView(filter.map { L("changes.empty.status", $0.title) } ?? L("changes.empty"),
                                               systemImage: "arrow.triangle.branch",
                                               description: Text(events.isEmpty ? L("changes.empty.text")
                                                                                : L("changes.empty.otherStatus")))
                    }
                }
            ToolMessage(text: message)
        }
        .toolSheet(L("changes.title"), subtitle: L("changes.subtitle"), size: .medium) {
            // action: sheets.andringarLas
            Button(L("changes.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                .labelStyle(.iconOnly)
                .help(L("changes.refresh"))
        }
        .task {
            await load()
            async let s = try? session.api.scripts(projectId: session.project.id)
            async let d = try? session.api.shootDays(projectId: session.project.id)
            scripts = await s ?? []
            shootDays = (await d ?? []).sorted { $0.dayNumber < $1.dayNumber }
            if session.library.entities.isEmpty { await session.library.load() }
        }
        .paidConfirmation(paid)
    }

    /// A shooting day as the picker names it: "Dag 3", with its date when it has one.
    static func dayName(_ day: ShootDay) -> String {
        let number = Localization.number(Double(day.dayNumber))
        guard let date = day.date else { return L("changes.day", number) }
        return L("changes.day.dated", number, date.formatted(date: .abbreviated, time: .omitted))
    }

    /// The server's change types in the app's language (unknown ones as sent).
    static func changeTypeTitle(_ raw: String) -> String {
        switch raw.lowercased() {
        case "created": L("changes.type.created")
        case "updated", "modified": L("changes.type.updated")
        case "deleted", "removed": L("changes.type.deleted")
        case "renamed": L("changes.type.renamed")
        default: raw
        }
    }

    private func row(_ e: ChangeEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(e.sourceType.title).font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(.quaternary))
                if !e.changeType.isEmpty {
                    Text(Self.changeTypeTitle(e.changeType)).font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().strokeBorder(.quaternary))
                        .accessibilityLabel(L("changes.type.spoken", Self.changeTypeTitle(e.changeType)))
                }
                Text(e.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(e.propagationStatus.title).font(.caption).foregroundStyle(.secondary)
            }
            Text(e.changeSummary)
            if !e.affected.isEmpty {
                FlowChips(items: e.affected.map { "\(typeTitle($0.type)): \($0.name)" })
            }
            if e.propagationStatus == .pending || e.propagationStatus == .reviewed {
                HStack {
                    Spacer()
                    // action: sheets.andringarAvfarda
                    Button(L("changes.dismiss")) { Task { await mark(e, applied: false) } }
                    // action: sheets.andringarMarkeraSomAtgardad
                    Button(L("changes.markApplied")) { Task { await mark(e, applied: true) } }
                        .help(L("changes.markApplied.help"))
                }
                .disabled(!session.canEdit)
            }
        }
        .padding(.vertical, 4)
    }

    private func typeTitle(_ type: String) -> String {
        ChangeEvent.SourceType(rawValue: type)?.title ?? (type == "shoot_day" ? L("changes.shootDay") : type.capitalized)
    }

    private func load() async {
        do { events = try await session.api.changeEvents(projectId: session.project.id); message = nil }
        catch { message = UserFacingError.message(for: error) }
    }

    private func propagate() async {
        guard let sourceId else { return }
        analyzing = true; defer { analyzing = false }
        do {
            let new = try await session.api.propagateChange(projectId: session.project.id, sourceType: sourceType, sourceId: sourceId,
                                                            description: description.trimmingCharacters(in: .whitespacesAndNewlines))
            events.insert(contentsOf: new, at: 0)
            filter = .pending
            description = ""
            message = new.isEmpty ? L("changes.nothingAffected") : L("changes.newEntries", count: new.count)
        } catch { message = L("changes.failed", UserFacingError.message(for: error)) }
    }

    private func mark(_ e: ChangeEvent, applied: Bool) async {
        do {
            let updated = applied ? try await session.api.markChangeApplied(e.id) : try await session.api.dismissChange(e.id)
            if let i = events.firstIndex(where: { $0.id == e.id }) { events[i] = updated }
        } catch { message = UserFacingError.message(for: error) }
    }
}

/// Wrapping row of small capsules.
private struct FlowChips: View {
    let items: [String]
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                Text(text).font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.sparkAccent.opacity(0.12)))
            }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
