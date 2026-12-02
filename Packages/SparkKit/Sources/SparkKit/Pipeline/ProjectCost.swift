import Foundation

/// One `generation_log` row, without the prompt (only what a cost overview needs).
public struct GenerationLogEntry: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var provider: String
    public var model: String
    /// US dollars; nil when the server logged no price (failed, pending or unpriced models).
    public var cost: Double?
    public var status: String
    public var projectId: String?
    public var userId: String?
    /// nil when the row has no date (or one that cannot be read): it counts in the totals and
    /// per model, but has no day (`ProjectCostSummary.undated`).
    public var createdAt: Date?
    /// `atMost`: `cost` is Flimmer's upper bound (the row's `metadata.costBound`: an image priced
    /// per megapixel whose cost fal did not state).
    public var costBound: PriceBound? = nil

    public init(id: String, provider: String = "", model: String, cost: Double? = nil, status: String = "completed",
                projectId: String? = nil, userId: String? = nil, createdAt: Date?, costBound: PriceBound? = nil) {
        self.costBound = costBound
        self.id = id
        self.provider = provider
        self.model = model
        self.cost = cost
        self.status = status
        self.projectId = projectId
        self.userId = userId
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        cost = (try? c.decodeIfPresent(Double.self, forKey: .cost)) ?? nil
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId)
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
        // Not `.distantPast`: a row without a date put the chart's day axis 2 000 years wide, with a
        // label every ~74 000 days.
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        let metadata = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .metadata)) ?? nil
        costBound = cost == nil ? nil : (metadata?["costBound"]?.stringValue).flatMap(PriceBound.init(rawValue:))
    }

    private enum CodingKeys: String, CodingKey { case id, provider, model, cost, status, projectId, userId, createdAt, metadata }

    public var isFailed: Bool { status == "failed" }
}

/// What one project has spent on generations, per model and per day (US dollars, as logged
/// by the server). Only image, video, lip-sync and workflow generations are logged; LLM calls
/// and ElevenLabs voices are not.
public struct ProjectCostSummary: Sendable, Hashable {
    public struct ModelRow: Sendable, Hashable, Identifiable {
        public var model: String
        public var provider: String
        public var count: Int
        public var cost: Double
        /// Generations without a logged price.
        public var unpriced: Int
        /// `atMost`: `cost` holds one that is Flimmer's upper bound.
        public var costBound: PriceBound? = nil
        public var id: String { model }
    }

    public struct DayRow: Sendable, Hashable, Identifiable {
        /// Start of the day in the summary's calendar.
        public var day: Date
        public var count: Int
        public var cost: Double
        public var id: Date { day }
    }

    /// One bar segment of the per-day chart.
    public struct DayModelRow: Sendable, Hashable, Identifiable {
        public var day: Date
        public var model: String
        public var count: Int
        public var cost: Double
        public var id: String { "\(day.timeIntervalSince1970)|\(model)" }
    }

    /// Generations that didn't fail.
    public var count = 0
    /// Of `count`: rows without a date. In the totals and per model, never on the day axis.
    public var undated = 0
    public var failed = 0
    public var unpriced = 0
    public var totalCost = 0.0
    /// `atMost`: `totalCost` holds costs that are Flimmer's upper bound.
    public var costBound: PriceBound? = nil
    /// Most expensive first, then most used.
    public var models: [ModelRow] = []
    /// Oldest first; days without generations are left out.
    public var days: [DayRow] = []
    public var dayModels: [DayModelRow] = []

    public var isEmpty: Bool { count == 0 && failed == 0 }

    public init(entries: [GenerationLogEntry], projectId: String, calendar: Calendar = .current) {
        var models: [String: ModelRow] = [:]
        var days: [Date: DayRow] = [:]
        var cells: [String: DayModelRow] = [:]
        for entry in entries where entry.projectId == projectId {
            guard !entry.isFailed else { failed += 1; continue }
            let cost = max(0, entry.cost ?? 0)
            let model = entry.model.isEmpty ? L("projectCost.unknownModel") : entry.model
            count += 1
            totalCost += cost
            if entry.cost == nil { unpriced += 1 }
            if entry.costBound == .atMost { costBound = .atMost }

            var row = models[model] ?? ModelRow(model: model, provider: entry.provider, count: 0, cost: 0, unpriced: 0)
            row.count += 1
            row.cost += cost
            if entry.cost == nil { row.unpriced += 1 }
            if entry.costBound == .atMost { row.costBound = .atMost }
            models[model] = row

            guard let date = entry.createdAt else { undated += 1; continue }
            let day = calendar.startOfDay(for: date)
            var d = days[day] ?? DayRow(day: day, count: 0, cost: 0)
            d.count += 1
            d.cost += cost
            days[day] = d

            var cell = DayModelRow(day: day, model: model, count: 0, cost: 0)
            cell = cells[cell.id] ?? cell
            cell.count += 1
            cell.cost += cost
            cells[cell.id] = cell
        }
        self.models = models.values.sorted {
            if $0.cost != $1.cost { return $0.cost > $1.cost }
            return $0.count != $1.count ? $0.count > $1.count : $0.model < $1.model
        }
        self.days = days.values.sorted { $0.day < $1.day }
        self.dayModels = cells.values.sorted { ($0.day, $0.model) < ($1.day, $1.model) }
    }

    /// How many days apart the day axis's labels are: about ten labels over the dated rows' span.
    public func dayStride(calendar: Calendar = .current) -> Int {
        guard let first = days.first?.day, let last = days.last?.day else { return 1 }
        let span = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        return max(1, span / 10 + 1)
    }
}

public extension APIClient {
    /// Free (reads the log). The whole workspace's generation log, newest first; filter by
    /// `projectId` for one project. Uses the audit-trail export, which has no row limit.
    func generationLog(workspaceId: String) async throws -> [GenerationLogEntry] {
        try await get("/api/workspaces/\(workspaceId)/generations/export/json")
    }

    /// Free. The 50 latest generations of the workspace (fallback when the export fails).
    func recentGenerations(workspaceId: String) async throws -> [GenerationLogEntry] {
        try await get("/api/workspaces/\(workspaceId)/generations")
    }
}
