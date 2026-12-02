import Foundation

/// `@Name` / `@Name (State)` mentions of library entities in prompts.
///
/// Matches the web client (`resolveAtMentions` in `AtMentionDropdown.tsx`): names are
/// matched case-insensitively, longest first, and a state's references fall back to the
/// entity's when the state has none. The mention text stays in the prompt.
public enum Mentions {
    public struct Candidate: Sendable, Hashable, Identifiable {
        public var name: String
        public var kind: LibraryEntity.Kind
        public var referenceAssetIds: [String]
        public var id: String { name.lowercased() }
    }

    /// Every mentionable name: each entity plus each of its states.
    public static func candidates(from entities: [LibraryEntity]) -> [Candidate] {
        entities.flatMap { entity -> [Candidate] in
            var list = [Candidate(name: entity.name, kind: entity.kind, referenceAssetIds: entity.referenceAssetIds)]
            for state in entity.states ?? [] {
                list.append(Candidate(name: "\(entity.name) (\(state.label))", kind: entity.kind,
                                      referenceAssetIds: state.referenceAssetIds.isEmpty ? entity.referenceAssetIds : state.referenceAssetIds))
            }
            return list
        }
    }

    /// Asset ids referenced by mentions in `prompt`, in order of appearance, deduplicated.
    public static func referencedAssetIds(in prompt: String, candidates: [Candidate]) -> [String] {
        let sorted = candidates.sorted { $0.name.count > $1.name.count }
        var result: [String] = []
        var index = prompt.startIndex
        while let at = prompt[index...].firstIndex(of: "@") {
            let rest = prompt[prompt.index(after: at)...]
            // Compare same-length prefixes so case folding can never shift indices.
            if let match = sorted.first(where: { rest.count >= $0.name.count
                && rest.prefix($0.name.count).lowercased() == $0.name.lowercased() }) {
                for id in match.referenceAssetIds where !result.contains(id) { result.append(id) }
                index = rest.index(rest.startIndex, offsetBy: match.name.count)
            } else {
                index = prompt.index(after: at)
            }
        }
        return result
    }

    /// The partial mention being typed at the end of `text` (e.g. "a shot of @an" → "an"),
    /// or nil. A space directly after `@` (or an email-like `a@b`) is not a mention.
    public static func activeQuery(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        let query = text[text.index(after: at)...]
        if query.first?.isWhitespace == true || query.contains("\n") || query.count > 40 { return nil }
        return String(query)
    }

    /// `activeQuery(in:)`, except that a whole candidate name followed by a space is no query:
    /// a choice from the list gives `@Anna `, and "anna (regnjacka)" and "anna karin" start with
    /// "anna ", so the list would open again and the next ⏎ would turn `@Anna` into another name
    /// instead of sending. Whoever types on gets the list again: "Anna (" and
    /// "Anna K" are queries.
    public static func activeQuery(in text: String, candidates: [Candidate]) -> String? {
        guard let query = activeQuery(in: text) else { return nil }
        if let last = query.last, last.isWhitespace {
            let name = query.trimmingCharacters(in: .whitespaces).lowercased()
            if candidates.contains(where: { $0.name.lowercased() == name }) { return nil }
        }
        return query
    }

    /// Candidates whose name starts with (or, failing that, contains) the query.
    public static func suggestions(for query: String, in candidates: [Candidate], limit: Int = 8) -> [Candidate] {
        let q = query.lowercased()
        let prefix = candidates.filter { $0.name.lowercased().hasPrefix(q) }
        let contains = candidates.filter { !$0.name.lowercased().hasPrefix(q) && $0.name.lowercased().contains(q) }
        return Array((prefix + contains).prefix(limit))
    }

    /// Replaces the active partial mention at the end of `text` with the full name.
    public static func complete(_ text: String, with candidate: Candidate) -> String {
        guard let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at]) + "@" + candidate.name + " "
    }

    // MARK: Keyboard navigation

    /// The highlighted row after an arrow key: clamped at both ends, like the web client's
    /// `AtMentionDropdown` (no wrap-around).
    public static func move(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + delta, 0), count - 1)
    }

    /// The rows to show when only `maxRows` of `count` fit, scrolled so `selected` is visible.
    public static func visibleRange(selected: Int, count: Int, maxRows: Int) -> Range<Int> {
        guard count > maxRows, maxRows > 0 else { return 0..<max(count, 0) }
        let start = min(max(selected - maxRows + 1, 0), count - maxRows)
        return start..<(start + maxRows)
    }
}
