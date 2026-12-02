import Foundation
import Observation

/// Finds the project a web path or a presence page points at: `/project/<id>` (web) or
/// `project:<id>` (Flimmer).
public enum ProjectLink {
    public static func projectId(in page: String) -> String? {
        for prefix in ["/project/", "project:"] {
            guard let range = page.range(of: prefix) else { continue }
            let id = page[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            if !id.isEmpty { return String(id) }
        }
        return nil
    }
}

/// The notifications of one arbetsyta, kept live from `notification:new` events.
@MainActor
@Observable
public final class NotificationInbox {
    public private(set) var notifications: [AppNotification] = []
    public private(set) var unread = 0
    public var lastError: String?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let workspaceId: String

    public init(api: APIClient, workspaceId: String) {
        self.api = api
        self.workspaceId = workspaceId
    }

    public func load() async {
        do {
            let page = try await api.notifications(workspaceId: workspaceId)
            notifications = page.data
            unread = page.unreadCount
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func receive(_ note: AppNotification) {
        guard note.workspaceId == nil || note.workspaceId == workspaceId,
              !notifications.contains(where: { $0.id == note.id }) else { return }
        notifications.insert(note, at: 0)
        if !note.read { unread += 1 }
    }

    public func markRead(_ id: String) async {
        guard let i = notifications.firstIndex(where: { $0.id == id }), !notifications[i].read else { return }
        notifications[i].read = true
        unread = max(0, unread - 1)
        try? await api.markNotificationRead(id)
    }

    public func markAllRead() async {
        for i in notifications.indices { notifications[i].read = true }
        unread = 0
        try? await api.markAllNotificationsRead(workspaceId: workspaceId)
    }

    /// Removes a notification for good; puts it back if the server refuses.
    public func delete(_ id: String) async {
        guard let i = notifications.firstIndex(where: { $0.id == id }) else { return }
        let removed = notifications.remove(at: i)
        if !removed.read { unread = max(0, unread - 1) }
        do {
            try await api.deleteNotification(id)
            lastError = nil
        } catch {
            notifications.insert(removed, at: min(i, notifications.count))
            if !removed.read { unread += 1 }
            lastError = error.localizedDescription
        }
    }
}

/// Unread team-chat messages per project, counted from `chat:message` events while that
/// project's chat is not on screen.
public struct UnreadChat: Sendable, Equatable {
    public private(set) var counts: [String: Int] = [:]
    /// The project whose chat panel is showing; its messages are read as they arrive.
    public var visibleProjectId: String? {
        didSet { if let visibleProjectId { counts[visibleProjectId] = nil } }
    }
    public init() {}

    public var total: Int { counts.values.reduce(0, +) }
    public func count(for projectId: String) -> Int { counts[projectId] ?? 0 }

    public mutating func receive(_ message: TeamChatMessage, myUserId: String?) {
        guard message.userId != myUserId, message.projectId != visibleProjectId else { return }
        counts[message.projectId, default: 0] += 1
    }

    public mutating func markRead(_ projectId: String) { counts[projectId] = nil }
}

/// `@name` completion in the team chat, like the web client: typing `@` plus letters offers
/// project members; choosing one replaces the fragment with `@Name `.
public enum ChatMentions {
    /// The fragment after the last `@` when the text ends inside a mention ("hej @an" → "an").
    public static func query(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at != text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        let fragment = text[text.index(after: at)...]
        guard fragment.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return String(fragment)
    }

    public static func suggestions(for query: String, names: [String], limit: Int = 6) -> [String] {
        let q = query.lowercased()
        let unique = names.reduce(into: [String]()) { if !$0.contains($1) && !$1.isEmpty { $0.append($1) } }
        let matches = q.isEmpty ? unique : unique.filter { $0.lowercased().contains(q) }
        // Names that start with the fragment first.
        return Array((matches.filter { $0.lowercased().hasPrefix(q) } + matches.filter { !$0.lowercased().hasPrefix(q) }).prefix(limit))
    }

    /// `text` with the trailing mention fragment replaced by `@name `.
    public static func complete(_ text: String, with name: String) -> String {
        guard query(in: text) != nil, let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at]) + "@\(name) "
    }

    /// Ranges of `@Name` for the given names (longest names first, so "Anna Berg" wins over "Anna").
    public static func mentionRanges(in text: String, names: [String]) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for name in names.filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
            var start = text.startIndex
            while let r = text.range(of: "@\(name)", options: .caseInsensitive, range: start..<text.endIndex) {
                if !ranges.contains(where: { $0.overlaps(r) }) { ranges.append(r) }
                start = r.upperBound
            }
        }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    public static func mentions(_ name: String?, in text: String) -> Bool {
        guard let name, !name.isEmpty else { return false }
        return text.range(of: "@\(name)", options: .caseInsensitive) != nil
    }
}

/// Older chat messages are fetched a page at a time and put in front of what is loaded.
public enum ChatHistory {
    public static let pageSize = 100

    /// Merges an older page in front; `reachedStart` when the server had nothing more.
    public static func prepend(_ older: [TeamChatMessage], to current: [TeamChatMessage])
        -> (messages: [TeamChatMessage], reachedStart: Bool) {
        let known = Set(current.map(\.id))
        let fresh = older.filter { !known.contains($0.id) }
        return (fresh + current, older.count < pageSize || fresh.isEmpty)
    }
}
