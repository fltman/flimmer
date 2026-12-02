import SwiftUI
import Charts
import SparkKit

/// What this project has spent on generations: totals, per day and per model. Reads the
/// workspace's generation log (free) and keeps the rows of this project.
struct ProjectCostSheet: View {
    let session: ProjectSession
    @Environment(\.dismiss) private var dismiss
    @State private var summary: ProjectCostSummary?
    @State private var partial = false
    @State private var error: String?
    @State private var metric: Metric = .cost
    @State private var showRates = false

    init(session: ProjectSession) { self.session = session }

    enum Metric: String, CaseIterable, Identifiable {
        case cost, count
        var id: String { rawValue }
        var title: String { self == .cost ? L("projectCostSheet.metric.cost") : L("projectCostSheet.metric.count") }
    }

    /// The server's logged price, in US dollars as every price in the app (no exchange rate).
    private func amount(_ usd: Double) -> Double { usd }
    private func money(_ usd: Double) -> String { CostEstimate.format(usd) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let error { StatusLabel(.error, error).textSelection(.enabled) }
                if let summary {
                    content(summary)
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
                Text(L("projectCostSheet.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .toolSheet(L("projectCostSheet.title"), subtitle: session.project.name, size: .medium) {
            // action: chrome.visaEllerDolj
            Button(L("projectCostSheet.rates"), systemImage: "slider.horizontal.3") { showRates = true }
                .popover(isPresented: $showRates) {
                    Form { CostRatesEditor() }.formStyle(.grouped).frame(width: 420, height: 260)
                }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func content(_ s: ProjectCostSummary) -> some View {
        HStack(spacing: 12) {
            tile(L("projectCostSheet.totalCost"), LoggedCost.text(money(s.totalCost), bound: s.costBound), "creditcard")
            tile(L("projectCostSheet.generations"), s.count.formatted(.number.locale(Localization.locale)), "sparkles")
            // Over the generations that have a known cost: one without is in neither the sum nor the count.
        tile(L("projectCostSheet.average"), s.count - s.unpriced > 0 ? LoggedCost.text(money(s.totalCost / Double(s.count - s.unpriced)), bound: s.costBound) : "–", "divide")  // i18n:ok: a dash for "no value", the same in every language
            tile(L("projectCostSheet.failed"), s.failed.formatted(.number.locale(Localization.locale)), StatusKind.errorSymbol)
        }
        if partial {
            StatusLabel(.warning, L("projectCostSheet.partial"))
                .font(.callout)
        }
        // A cost that is Flimmer's upper bound: what "högst" means.
        if s.costBound == .atMost {
            StatusLabel(.info, LoggedCost.atMostNote, prominent: false)
                .font(.callout)
                .accessibilityIdentifier("projectCost.atMostNote")
        }
        if s.unpriced > 0 {
            StatusLabel(.info, L("projectCostSheet.unpriced", count: s.unpriced), prominent: false)
                .font(.callout)
        }
        if s.isEmpty {
            ContentUnavailableView(L("projectCostSheet.empty"), systemImage: "chart.bar",
                                   description: Text(L("projectCostSheet.empty.text")))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("projectCostSheet.byDay")).font(.headline)
                    Spacer()
                    // action: sheets.projektkostnaderLas
                    Picker(L("projectCostSheet.metric"), selection: $metric) { ForEach(Metric.allCases) { Text($0.title).tag($0) } }
                        .sparkSegmented().labelsHidden().fixedSize()
                }
                let legend = Self.legend(s)
                Chart(Self.cells(s, legend: legend)) { cell in
                    BarMark(x: .value(L("projectCostSheet.day"), cell.day, unit: .day),
                            y: .value(metric.title, metric == .cost ? amount(cell.cost) : Double(cell.count)))
                        .foregroundStyle(by: .value(L("projectCostSheet.model"), cell.model))
                }
                .chartForegroundStyleScale(domain: legend)
                .chartYAxisLabel(metric == .cost ? L("projectCostSheet.axis.dollars") : L("projectCostSheet.generations"))
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: s.dayStride())) { AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 220)
                // Rows without a date are in the totals and per model, never on the day axis.
                if s.undated > 0 {
                    StatusLabel(.info, L("projectCostSheet.undated", count: s.undated), prominent: false)
                        .font(.caption)
                        .accessibilityIdentifier("projectCost.undated")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("projectCostSheet.byModel")).font(.headline)
                Chart(s.models.prefix(10)) { m in
                    BarMark(x: .value(metric.title, metric == .cost ? amount(m.cost) : Double(m.count)),
                            y: .value(L("projectCostSheet.model"), m.model))
                        .annotation(position: .trailing) {
                            Text(metric == .cost ? LoggedCost.text(money(m.cost), bound: m.costBound) : m.count.formatted(.number.locale(Localization.locale))).font(.caption).foregroundStyle(.secondary)
                        }
                }
                .chartXAxisLabel(metric == .cost ? L("projectCostSheet.axis.dollars") : L("projectCostSheet.generations"))
                .frame(height: CGFloat(min(s.models.count, 10)) * 32 + 40)
                // action: sheets.projektkostnaderLas
                ForEach(s.models) { m in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m.model)
                            if !m.provider.isEmpty { Text(m.provider).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if m.unpriced > 0 { Text(L("projectCostSheet.model.unpriced", count: m.unpriced)).font(.caption).foregroundStyle(.secondary) }
                        Text(L("projectCostSheet.model.count", count: m.count)).monospacedDigit()
                        Text(LoggedCost.text(money(m.cost), bound: m.costBound)).monospacedDigit().frame(minWidth: 110, alignment: .trailing)
                    }
                    Divider()
                }
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
    }

    // MARK: Chart data

    static var otherModels: String { L("projectCostSheet.otherModels") }

    /// The five most expensive models get a colour of their own; the rest share one.
    static func legend(_ s: ProjectCostSummary) -> [String] {
        let top = s.models.prefix(5).map(\.model)
        return s.models.count > top.count ? top + [otherModels] : top
    }

    static func cells(_ s: ProjectCostSummary, legend: [String]) -> [ProjectCostSummary.DayModelRow] {
        var merged: [String: ProjectCostSummary.DayModelRow] = [:]
        for cell in s.dayModels {
            var c = cell
            if !legend.contains(c.model) { c.model = otherModels }
            if var existing = merged[c.id] {
                existing.count += c.count
                existing.cost += c.cost
                merged[c.id] = existing
            } else {
                merged[c.id] = c
            }
        }
        return merged.values.sorted { ($0.day, legend.firstIndex(of: $0.model) ?? 0) < ($1.day, legend.firstIndex(of: $1.model) ?? 0) }
    }

    private func load() async {
        let api = session.api, workspaceId = session.project.workspaceId
        do {
            let entries: [GenerationLogEntry]
            do {
                entries = try await api.generationLog(workspaceId: workspaceId)
                partial = false
            } catch {
                entries = try await api.recentGenerations(workspaceId: workspaceId)
                partial = true
            }
            summary = ProjectCostSummary(entries: entries, projectId: session.project.id)
            error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }
}
