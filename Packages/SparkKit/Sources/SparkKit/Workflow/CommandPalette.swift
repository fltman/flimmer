import Foundation

/// One row in the command palette (⌘K): an app command, or something to jump to.
public struct PaletteItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case action, project, scene, shot, script, assetSearch

        /// Short label shown at the trailing edge of a row.
        public var label: String {
            switch self {
            case .action: L("palette.kind.action")
            case .project: L("palette.kind.project")
            case .scene: L("palette.kind.scene")
            case .shot: L("palette.kind.shot")
            case .script: L("palette.kind.script")
            case .assetSearch: L("palette.kind.assets")
            }
        }

        /// Tie-break order when two items match equally well.
        var rank: Int { Kind.allCases.firstIndex(of: self) ?? 0 }
    }

    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    /// Extra words the item answers to (synonyms, English names); never shown.
    public var keywords: [String]
    /// Display form of the keyboard shortcut, e.g. "⌥⌘P".
    public var shortcut: String?
    /// SF Symbol name.
    public var icon: String
    /// Why the command cannot run now (the registry's reason, in the window's language): the
    /// row stays, dimmed, with this line under it, instead of looking as if there were no such
    /// command (post 33). Nil for a row that can run.
    public var unavailable: String?

    public init(id: String, kind: Kind = .action, title: String, subtitle: String? = nil, keywords: [String] = [],
                shortcut: String? = nil, icon: String = "command", unavailable: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.subtitle = subtitle
        self.keywords = keywords; self.shortcut = shortcut; self.icon = icon; self.unavailable = unavailable
    }
}

/// Ranked palette rows. The first `recentCount` items are recently used ones (only when
/// the query is empty), so the view can put a "Senaste" header above them.
public struct PaletteResult: Sendable, Equatable {
    public var items: [PaletteItem]
    public var recentCount: Int
}

/// Pure matching and ranking for the command palette.
public enum CommandPalette {
    /// Id of the "Sök i tillgångar: …" row appended to every non-empty query.
    public static let assetSearchID = "assetSearch.query"


    /// Case- and diacritic-insensitive form used for matching ("Hörspel" → "horspel").
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// How well `query` matches `candidate`, or nil when it doesn't. Higher is better:
    /// exact > prefix > word prefix > substring > fuzzy subsequence.
    public static func score(_ query: String, in candidate: String) -> Int? {
        let q = Array(fold(query).filter { !$0.isWhitespace })
        let c = Array(fold(candidate))
        guard !q.isEmpty, !c.isEmpty, q.count <= c.count else { return q.isEmpty ? 0 : nil }
        let spaceless = c.filter { !$0.isWhitespace }
        if spaceless == q { return 1000 }
        if spaceless.starts(with: q) { return 900 - min(c.count - q.count, 50) / 5 }

        func isWordStart(_ i: Int) -> Bool { i == 0 || !(c[i - 1].isLetter || c[i - 1].isNumber) }

        // Contiguous substring, best at the start of a word.
        var substring: Int?
        if c.count >= q.count {
            for start in 0...(c.count - q.count) where c[start] == q[0] && Array(c[start..<(start + q.count)]) == q {
                let s = (isWordStart(start) ? 800 : 700) - min(start, 50)
                substring = max(substring ?? 0, s)
                if isWordStart(start) { break }
            }
        }
        if let substring { return substring }

        // Fuzzy: all characters in order. Word starts and runs score, gaps cost.
        var total = 300, ci = 0, last = -2
        for ch in q {
            // Prefer a word start for this character if one exists before the next plain hit runs out.
            var found: Int?
            var i = ci
            while i < c.count {
                if c[i] == ch {
                    if found == nil { found = i }
                    if isWordStart(i) { found = i; break }
                    if i == last + 1 { found = i; break }
                }
                i += 1
            }
            guard let hit = found else { return nil }
            if isWordStart(hit) { total += 12 } else if hit == last + 1 { total += 6 } else { total -= min(hit - max(last, 0), 8) }
            last = hit
            ci = hit + 1
        }
        return max(1, min(total, 690))
    }

    /// Score of a whole query (possibly several words) against an item: every word must
    /// match the title (fuzzily), or the subtitle or a keyword (as a substring). Title
    /// matches count most.
    public static func score(_ query: String, item: PaletteItem) -> Int? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return 0 }
        func best(_ word: String) -> Int? {
            var result = score(word, in: item.title)
            // Keywords and subtitles (which may be long texts such as a shot description) only
            // count as real substrings; scattered letters there would match nearly anything.
            for keyword in item.keywords {
                if let s = score(word, in: keyword), s >= 700 { result = max(result ?? 0, s - 120) }
            }
            if let sub = item.subtitle, let s = score(word, in: sub), s >= 700 { result = max(result ?? 0, s - 250) }
            return result.map { max($0, 1) }
        }
        var sum = 0
        for word in words {
            guard let s = best(word) else { return nil }
            sum += s
        }
        let perWord = sum / words.count
        // The query as one phrase ("shot list") beats the same words scattered.
        let phrase = words.count > 1 ? score(query, in: item.title) : nil
        return max(perWord - (words.count > 1 ? 20 : 0), phrase ?? 0)
    }

    /// Ranks `items` for `query`.
    ///
    /// - Empty query: recently used items first (most recent first), then the rest in the
    ///   given order.
    /// - Otherwise: best match first; recently used items get a boost; ties keep kind order
    ///   (commands, which also get a small head start, before projects, scenes, shots,
    ///   scripts) and then the given order. A
    ///   "Sök i tillgångar: …" row is appended last when `assetSearchFallback` is set.
    public static func rank(_ items: [PaletteItem], query: String, recents: [String] = [], limit: Int = 60,
                            assetSearchFallback: Bool = true) -> PaletteResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let recent = recents.compactMap { byId[$0] }
            let recentIds = Set(recent.map(\.id))
            // What can run now before what cannot, each in its own order.
            let rest = items.filter { !recentIds.contains($0.id) && $0.unavailable == nil }
                + items.filter { !recentIds.contains($0.id) && $0.unavailable != nil }
            return PaletteResult(items: Array((recent + rest).prefix(limit)), recentCount: min(recent.count, limit))
        }
        var scored: [(item: PaletteItem, score: Int, order: Int)] = []
        for (order, item) in items.enumerated() {
            guard var s = score(trimmed, item: item) else { continue }
            if let r = recents.firstIndex(of: item.id) { s += max(60 - r * 8, 10) }
            // Commands edge out content that matches about as well ("shot" → Shot list before Shot 1…40).
            if item.kind == .action { s += 15 }
            scored.append((item, s, order))
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            // A command that cannot run now comes after one that can with the same score.
            if ($0.item.unavailable == nil) != ($1.item.unavailable == nil) { return $0.item.unavailable == nil }
            if $0.item.kind != $1.item.kind { return $0.item.kind.rank < $1.item.kind.rank }
            return $0.order < $1.order
        }
        var result = scored.prefix(limit).map(\.item)
        if assetSearchFallback { result.append(assetSearchItem(for: trimmed)) }
        return PaletteResult(items: result, recentCount: 0)
    }

    /// The row that hands the query over to the workspace asset search.
    public static func assetSearchItem(for query: String) -> PaletteItem {
        PaletteItem(id: assetSearchID, kind: .assetSearch, title: L("palette.assetSearch.title", query),
                    subtitle: L("palette.assetSearch.subtitle"), icon: "magnifyingglass")
    }
}

/// A short most-recent-first list of ids (palette commands, opened projects) that
/// round-trips through one `UserDefaults` string.
public struct RecentList: Sendable, Equatable {
    public private(set) var ids: [String]
    public let capacity: Int

    public init(ids: [String] = [], capacity: Int = 8) {
        self.capacity = max(1, capacity)
        var seen = Set<String>()
        self.ids = Array(ids.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(self.capacity))
    }

    /// Decodes the newline-separated form produced by `encoded`.
    public init(encoded: String, capacity: Int = 8) {
        self.init(ids: encoded.split(separator: "\n").map(String.init), capacity: capacity)
    }

    public var encoded: String { ids.joined(separator: "\n") }

    /// Moves `id` to the front, dropping the oldest entries beyond `capacity`.
    public mutating func record(_ id: String) {
        guard !id.isEmpty, !id.contains("\n") else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > capacity { ids.removeLast(ids.count - capacity) }
    }

    /// The most recent id that still exists (e.g. the project to reopen at launch).
    public func first(in existing: some Sequence<String>) -> String? {
        let set = Set(existing)
        return ids.first(where: set.contains)
    }

    /// Splits `items` into the recently used ones (most recent first, at most `limit`) and
    /// the rest in their original order.
    public func partition<T: Identifiable>(_ items: [T], limit: Int = 3) -> (recent: [T], rest: [T]) where T.ID == String {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let recent = Array(ids.compactMap { byId[$0] }.prefix(max(0, limit)))
        let recentIds = Set(recent.map(\.id))
        return (recent, items.filter { !recentIds.contains($0.id) })
    }
}
