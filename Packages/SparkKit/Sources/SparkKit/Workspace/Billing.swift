import Foundation

/// `GET /workspaces/:id/credits`: the allocated balance, what has been spent, and the last
/// seven days of spending.
public struct WorkspaceCredits: Decodable, Sendable, Hashable {
    public struct Day: Decodable, Sendable, Hashable, Identifiable {
        public var date: String          // yyyy-MM-dd
        public var cost: Double
        public var count: Int
        /// `atMost`: the day's cost holds one that is Flimmer's upper bound.
        public var costBound: PriceBound? = nil
        public var id: String { date }
        public init(date: String, cost: Double, count: Int, costBound: PriceBound? = nil) {
            self.date = date; self.cost = cost; self.count = count; self.costBound = costBound
        }
    }
    public var balance: Double
    public var used: Double
    /// `atMost`: `used` holds costs that are Flimmer's upper bound (`LoggedCost`).
    public var costBound: PriceBound? = nil
    public var dailyUsage: [Day]

    public var remaining: Double { balance - used }

    /// Exactly seven days ending today, oldest first, with zero-cost days filled in (the
    /// server only returns days that had generations).
    public func week(endingAt today: Date = .now, calendar: Calendar = .current) -> [Day] {
        let byDate = Dictionary(dailyUsage.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        return (0..<7).reversed().compactMap { back in
            guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let key = AssetSearchQuery.day(date, calendar: calendar)
            return byDate[key] ?? Day(date: key, cost: 0, count: 0)
        }
    }
}

/// `GET /workspaces/:id/costs/per-user`: all-time cost per person, broken down by model.
public struct UserCostBreakdown: Decodable, Sendable, Hashable {
    public struct Model: Decodable, Sendable, Hashable, Identifiable {
        public var model: String
        public var provider: String?
        public var cost: Double
        public var count: Int
        /// `atMost`: `cost` holds one that is Flimmer's upper bound.
        public var costBound: PriceBound? = nil
        public var id: String { "\(provider ?? "")/\(model)" }
    }
    public struct Person: Decodable, Sendable, Hashable, Identifiable {
        public var userId: String
        public var userName: String?
        public var userEmail: String?
        public var totalCost: Double
        public var totalGenerations: Int
        /// `atMost`: `totalCost` holds one that is Flimmer's upper bound.
        public var costBound: PriceBound? = nil
        public var models: [Model]
        public var id: String { userId }
        public var displayName: String {
            if let n = userName, !n.isEmpty { return n }
            return userEmail ?? L("billing.unknownUser")
        }
    }
    public var users: [Person]

    public var total: Double { users.reduce(0) { $0 + $1.totalCost } }
    /// `atMost` when anyone's total is (the sum is then at most `total`).
    public var totalBound: PriceBound? { LoggedCost.bound(users.map(\.costBound)) }
}

public extension APIClient {
    func credits(workspaceId: String) async throws -> WorkspaceCredits {
        try await get("/api/workspaces/\(workspaceId)/credits")
    }

    func costsPerUser(workspaceId: String) async throws -> UserCostBreakdown {
        try await get("/api/workspaces/\(workspaceId)/costs/per-user")
    }
}
