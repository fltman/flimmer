import Foundation

/// What a member is called where a list has no name for them: the name, else the address the
/// server gave (only an administrator is given other people's), else "Okänd".
public enum MemberName {
    public static func display(name: String?, email: String?) -> String {
        if let name, !name.isEmpty { return name }
        if let email, !email.isEmpty { return email }
        return L("billing.unknownUser")
    }
}

/// Member search and online state for the arbetsyta's member list.
public enum People {
    /// Members whose name or e-mail contains `query` (case and diacritics ignored); all when empty.
    public static func filter(_ members: [WorkspaceSettings.Member], query: String) -> [WorkspaceSettings.Member] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return members }
        return members.filter {
            ($0.userName ?? "").range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || ($0.userEmail ?? "").range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// "online", "idle" or nil (offline / unknown) for a user id.
    public static func status(of userId: String, in presence: [PresenceUser]) -> String? {
        guard let s = presence.first(where: { $0.userId == userId })?.status, s != "offline" else { return nil }
        return s
    }

    /// Distinct providers of the models, sorted, for the model browser's provider filter.
    public static func providers(of models: [DiscoveredModel]) -> [String] {
        Array(Set(models.map(\.provider))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
