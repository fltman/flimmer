import Foundation
import AppKit
import CoreGraphics
import Observation

// MARK: - Time tracking (§9)

/// One row of `GET /projects/:p/time`. "Today" is the UTC date on the server.
public struct TimeSummaryRow: Decodable, Sendable, Identifiable, Hashable {
    public var userId: String
    public var userName: String?
    public var userAvatar: String?
    public var totalSeconds: Int
    public var todaySeconds: Int
    public var id: String { userId }

    public init(userId: String, userName: String?, userAvatar: String? = nil, totalSeconds: Int, todaySeconds: Int) {
        self.userId = userId; self.userName = userName; self.userAvatar = userAvatar
        self.totalSeconds = totalSeconds; self.todaySeconds = todaySeconds
    }

    /// "2 h 05 min", "12 min", "< 1 min".
    public static func format(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes == 0 { return seconds > 0 ? "< 1 min" : "0 min" }
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h) h \(String(format: "%02d", m)) min" : "\(m) min"
    }
}

public extension APIClient {
    /// Active seconds since the last beat (the server clamps to 0–300).
    func timeHeartbeat(projectId: String, seconds: Int) async throws {
        struct Body: Encodable { let seconds: Int }
        let _: JSONValue = try await post("/api/projects/\(projectId)/time/heartbeat", Body(seconds: min(max(seconds, 0), 300)))
    }

    /// Per-user totals, sorted by total descending.
    func timeSummary(projectId: String) async throws -> [TimeSummaryRow] {
        try await get("/api/projects/\(projectId)/time")
    }
}

/// Counts active time while a project is open and reports it with heartbeats.
///
/// Mirrors the web hook `useTimeTracking`: a 5 s tick counts only while the app is frontmost
/// and there was user input within the last 60 s; pending seconds are flushed every 20 s
/// (at most 300 per beat). Start it when the project opens and `await stop()` when it closes.
@MainActor
@Observable
public final class TimeTracker {
    /// Seconds counted but not yet reported.
    public private(set) var pendingSeconds: Double = 0
    /// Seconds reported during this session.
    public private(set) var reportedSeconds = 0
    public private(set) var lastError: String?

    @ObservationIgnored private let send: @Sendable (Int) async throws -> Void
    @ObservationIgnored private let isActive: @MainActor () -> Bool
    @ObservationIgnored private let tickInterval: Duration
    @ObservationIgnored private let flushEvery: Int
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var flushing = false
    /// Unsent time is kept across failed beats, but never more than an hour.
    static let maxPending: Double = 3600

    public convenience init(api: APIClient, projectId: String,
                            isActive: @escaping @MainActor () -> Bool = TimeTracker.appIsActive) {
        self.init(send: { try await api.timeHeartbeat(projectId: projectId, seconds: $0) }, isActive: isActive)
    }

    /// - Parameters:
    ///   - send: Reports whole seconds (≤ 300).
    ///   - tickInterval: How often activity is sampled (5 s).
    ///   - flushEvery: Flush after this many ticks (4 → 20 s).
    public init(send: @escaping @Sendable (Int) async throws -> Void,
                isActive: @escaping @MainActor () -> Bool,
                tickInterval: Duration = .seconds(5), flushEvery: Int = 4) {
        self.send = send
        self.isActive = isActive
        self.tickInterval = tickInterval
        self.flushEvery = max(1, flushEvery)
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil else { return }
        let seconds = Double(tickInterval.components.seconds) + Double(tickInterval.components.attoseconds) / 1e18
        loop = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.tickInterval ?? .seconds(5))
                guard let self, !Task.isCancelled else { return }
                self.tick(seconds: seconds)
                ticks += 1
                if ticks % self.flushEvery == 0 { await self.flush() }
            }
        }
    }

    /// Stops counting and reports what is pending.
    public func stop() async {
        loop?.cancel()
        loop = nil
        await flush()
    }

    /// Adds `seconds` if the user is active right now.
    public func tick(seconds: Double) {
        guard isActive() else { return }
        pendingSeconds = min(pendingSeconds + seconds, Self.maxPending)
    }

    /// Sends whole pending seconds (≤ 300); the fractional rest stays pending.
    public func flush() async {
        guard !flushing else { return }
        let whole = Int(min(pendingSeconds, 300).rounded(.down))
        guard whole > 0 else { return }
        flushing = true
        defer { flushing = false }
        pendingSeconds -= Double(whole)
        do {
            try await send(whole)
            reportedSeconds += whole
            lastError = nil
        } catch {
            pendingSeconds = min(pendingSeconds + Double(whole), Self.maxPending)
            lastError = error.localizedDescription
        }
    }

    /// Frontmost and any keyboard/mouse input within the last 60 s.
    public static func appIsActive() -> Bool {
        guard NSApplication.shared.isActive else { return false }
        let types: [CGEventType] = [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged]
        let idle = types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        return idle < 60
    }
}
