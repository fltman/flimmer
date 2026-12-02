import SwiftUI
import SparkKit

/// Rights chain for AI material: style references, every generation and which style it
/// used. JSON export is free; the IP scan is paid (one LLM call per generation).
struct ChainOfTitleSheet: View {
    let session: ProjectSession
    @State private var chain: ChainOfTitle?
    @State private var message: String?
    @State private var paid = PaidActionPresenter()
    @State private var scanning = false
    @State private var flaggedOnly = false
    @State private var revision = 0

    init(session: ProjectSession) { self.session = session }

    private var tools: ProductionToolsState { ProductionToolsState.of(session) }
    private var scan: IPScanResult? { _ = revision; return tools.ipScan }

    var body: some View {
        VStack(spacing: 0) {
            if let chain {
                content(chain)
            } else if message == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(L("chainOfTitle.loadFailed"), systemImage: StatusKind.errorSymbol)
                } description: {
                    Text(message ?? "")
                } actions: {
                    // action: sheets.rattighetskedjaLas
                    Button(L("common.retry")) { Task { await load() } }
                }
            }
            Divider()
            HStack {
                // action: sheets.rattighetskedjaExporteraJson
                Button(L("chainOfTitle.exportJSON"), systemImage: "square.and.arrow.down") { Task { await export() } }
                    .disabled(chain == nil)
                // action: sheets.rattighetsskanning
                Button(L("chainOfTitle.scan"), systemImage: "exclamationmark.shield") {
                    let count = chain?.totalGenerations ?? 0
                    paid.ask(PaidAction(.analysis, title: L("chainOfTitle.scan.title", count: count),
                                        detail: L("chainOfTitle.scan.detail", Localization.number(Double(count))),
                                        price: .fixed(.unknown), verb: L("chainOfTitle.scan.verb"))) { Task { await runScan() } }
                }
                    .disabled(chain == nil || scanning || (chain?.totalGenerations ?? 0) == 0 || !session.canEdit)
                if scanning { ProgressView().controlSize(.small) }
                VStack(alignment: .leading, spacing: 2) {
                    ProductionPaidNote(text: L("chainOfTitle.scan.note"))
                    TextPriceLine(.fixed(.unknown), workspaceId: nil)
                }
                Spacer()
                if chain != nil { ToolMessage(text: message) }
            }
            .padding(10)
        }
        .toolSheet(L("chainOfTitle.title"), subtitle: L("chainOfTitle.subtitle"), size: .large)
        .task { await load() }
        .paidConfirmation(paid)
    }

    private func content(_ chain: ChainOfTitle) -> some View {
        HSplitView {
            Form {
                Section(L("chainOfTitle.summary")) {
                    LabeledContent(L("chainOfTitle.generations"), value: "\(chain.totalGenerations)")
                    LabeledContent(L("chainOfTitle.withStyle"), value: "\(chain.withStyleReference)")
                    LabeledContent(L("chainOfTitle.withoutStyle"), value: "\(chain.withoutStyleReference)")
                }
                Section(L("chainOfTitle.activeStyle")) {
                    if let s = chain.activeStyleReference {
                        Text(s.name).font(.headline)
                        if let f = s.promptFragment { Text(f).font(.callout).foregroundStyle(.secondary) }
                    } else {
                        Text(L("chainOfTitle.none")).foregroundStyle(.secondary)
                    }
                }
                if !chain.styleReferences.isEmpty {
                    Section(L("chainOfTitle.allStyles")) {
                        ForEach(chain.styleReferences) { s in
                            LabeledContent(s.name, value: s.createdAt?.formatted(date: .abbreviated, time: .omitted) ?? "")
                        }
                    }
                }
                if let scan {
                    Section(L("chainOfTitle.ipScan")) {
                        LabeledContent(L("chainOfTitle.reviewed"), value: "\(scan.summary.total)")
                        LabeledContent(L("chainOfTitle.clean"), value: "\(scan.summary.clean)")
                        LabeledContent(L("chainOfTitle.flagged"), value: "\(scan.summary.flagged)")
                        if let at = tools.ipScanAt {
                            Text(L("chainOfTitle.scannedAt", at.formatted(date: .omitted, time: .shortened))).font(.caption).foregroundStyle(.secondary)
                        }
                        // action: sheets.rattighetskedjaLas
                        Toggle(L("chainOfTitle.flaggedOnly"), isOn: $flaggedOnly)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)

            List {
                ForEach(rows(chain)) { g in generationRow(g, chain) }
            }
            .frame(minWidth: 420)
            .overlay {
                if chain.generations.isEmpty {
                    ContentUnavailableView(L("chainOfTitle.empty.title"), systemImage: "wand.and.stars",
                                           description: Text(L("chainOfTitle.empty.text")))
                }
            }
        }
    }

    private func rows(_ chain: ChainOfTitle) -> [ChainOfTitle.Generation] {
        guard flaggedOnly, let scan else { return chain.generations }
        let flagged = Set(scan.results.filter { !$0.clean }.map(\.generationId))
        return chain.generations.filter { flagged.contains($0.id) }
    }

    /// The generation's outcome as recorded by the server.
    @ViewBuilder
    private func generationStatus(_ raw: String) -> some View {
        let (title, kind): (String, StatusKind?) = switch raw.lowercased() {
        case "completed", "complete", "succeeded", "success": (L("common.done"), .success)
        case "failed", "error": (L("generation.failed"), .error)
        case "pending", "queued": (L("chainOfTitle.status.pending"), .progress)
        case "running", "processing", "in_progress": (L("chainOfTitle.status.running"), .progress)
        case "cancelled", "canceled": (L("chainOfTitle.status.canceled"), nil)
        default: (raw, nil)
        }
        StatusChip(kind, title, spoken: L("chainOfTitle.status.spoken", title))
    }

    private func generationRow(_ g: ChainOfTitle.Generation, _ chain: ChainOfTitle) -> some View {
        let result = scan?.results.first { $0.generationId == g.id }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let result {
                    Image(systemName: result.clean ? "checkmark.shield" : "exclamationmark.shield.fill")
                        .foregroundStyle(result.clean ? StatusKind.success.color : StatusKind.warning.color)
                        .help(result.clean ? L("chainOfTitle.noRisk") : L("chainOfTitle.flaggedOne"))
                        .accessibilityLabel(result.clean ? L("chainOfTitle.noRisk") : L("chainOfTitle.flaggedOne.spoken"))
                }
                Text(g.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "").font(.caption.bold())
                Text([g.model, g.provider].compactMap { $0 }.joined(separator: " · ")).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                if let status = g.status { generationStatus(status) }
                if let style = chain.styleName(for: g) {
                    Label(style, systemImage: "paintpalette").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(L("chainOfTitle.noStyle")).font(.caption).foregroundStyle(.tertiary)
                }
            }
            if let p = g.prompt { Text(p).font(.callout).lineLimit(3).textSelection(.enabled) }
            if let result, !result.clean {
                ForEach(Array(result.flags.enumerated()), id: \.offset) { _, flag in
                    VStack(alignment: .leading, spacing: 1) {
                        StatusLabel(.warning, L("chainOfTitle.flag", flag.text, flag.reason)).font(.caption)
                        if let s = flag.suggestion { Text(L("chainOfTitle.suggestion", s)).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(.leading, 8)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func load() async {
        do { chain = try await session.api.chainOfTitle(projectId: session.project.id); message = nil }
        catch { message = UserFacingError.message(for: error) }
    }

    private func export() async {
        do {
            let data = try await session.api.chainOfTitleExport(projectId: session.project.id)
            let date = Date().formatted(.iso8601.year().month().day())
            let safeName = session.project.name.replacingOccurrences(of: "/", with: "-")
            if let url = try FilePanels.save(data, suggestedName: L("chainOfTitle.fileName", safeName, date), type: .json) {
                message = L("chainOfTitle.saved", url.lastPathComponent)
            }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func runScan() async {
        scanning = true; defer { scanning = false }
        do {
            tools.ipScan = try await session.api.scanChainOfTitle(projectId: session.project.id)
            tools.ipScanAt = Date()
            revision += 1
            flaggedOnly = (tools.ipScan?.summary.flagged ?? 0) > 0
            message = nil
        } catch { message = L("chainOfTitle.scanFailed", UserFacingError.message(for: error)) }
    }
}
