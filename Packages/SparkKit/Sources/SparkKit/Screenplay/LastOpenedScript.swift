import Foundation

/// The script last opened in Manus per project, kept on this Mac, so Manus reopens it instead
/// of always the first in the list.
public struct LastOpenedScript {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static func key(_ projectId: String) -> String { "screenplay.lastOpenedScript.\(projectId)" }

    public func scriptId(projectId: String) -> String? {
        defaults.string(forKey: Self.key(projectId))
    }

    /// Remembers `scriptId` for the project (nil forgets it).
    public func remember(_ scriptId: String?, projectId: String) {
        if let scriptId { defaults.set(scriptId, forKey: Self.key(projectId)) } else { defaults.removeObject(forKey: Self.key(projectId)) }
    }

    /// The script to open: the remembered one if it still exists, else the first.
    public func scriptToOpen(projectId: String, among scriptIds: [String]) -> String? {
        if let last = scriptId(projectId: projectId), scriptIds.contains(last) { return last }
        return scriptIds.first
    }
}
