import Foundation

// Writing aids that work on the block list alone: scene-heading parsing, automatic element
// detection, page estimation, word count and name completion. All rules follow the web
// editor (`client/src/lib/screenplay/extensions.ts`, `AutocompleteDropdown.tsx`) so both
// clients count pages and classify lines the same way.

/// The parts of a scene heading such as `INT. KÖKET - NATT`.
public struct ScreenplayHeadingParts: Sendable, Hashable {
    /// `INT`, `EXT`, `INT./EXT` or `I/E` (no trailing dot, as the web stores it); `nil` without a prefix.
    public var intExt: String?
    public var location: String?
    public var timeOfDay: String?

    private static var pattern: Regex<(Substring, Substring, Substring)> { /^(INT\.\/EXT\.|I\/E\.|INT\.|EXT\.)\s*(.*)$/.ignoresCase() }
    private static let times = ["MOMENTS LATER", "CONTINUOUS", "MORNING", "EVENING", "NIGHT", "LATER", "DAWN", "DUSK", "DAY",
                                "NATT", "DAG", "KVÄLL", "MORGON", "GRYNING", "SKYMNING", "SENARE"]   // i18n:ok heading words recognized in both languages, never shown

    public init(_ heading: String) {
        let text = heading.trimmingCharacters(in: .whitespaces)
        guard let match = text.firstMatch(of: Self.pattern) else {
            location = text.isEmpty ? nil : text
            return
        }
        var prefix = String(match.1).uppercased()
        if prefix.hasSuffix(".") { prefix.removeLast() }
        intExt = prefix
        var rest = String(match.2).trimmingCharacters(in: .whitespaces)
        // The time of day is what follows the last dash, when it is a known time.
        if let dash = rest.range(of: "-", options: .backwards) ?? rest.range(of: "–", options: .backwards) {
            let tail = rest[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            if Self.times.contains(tail.uppercased()) {
                timeOfDay = tail
                rest = rest[..<dash.lowerBound].trimmingCharacters(in: .whitespaces)
            }
        }
        location = rest.isEmpty ? nil : rest
    }

    /// True when the text starts like a scene heading (`INT.`, `EXT.`, `INT./EXT.`, `I/E.`).
    public static func startsHeading(_ text: String) -> Bool {
        text.firstMatch(of: pattern) != nil
    }
}

public enum ScreenplayAutoFormat {
    /// The element a line should switch to because of what was typed, or `nil` to leave it.
    /// Only action and transition lines are reclassified (never a cue or dialogue):
    /// `INT.`/`EXT.` at the start makes a scene heading; an all-caps action ending in `:`
    /// (at least four characters, e.g. `CUT TO:`) makes a transition.
    public static func detectedElement(for text: String, current: ScreenplayElement) -> ScreenplayElement? {
        guard current == .action || current == .transition, !text.isEmpty else { return nil }
        if ScreenplayHeadingParts.startsHeading(text) { return .sceneHeading }
        if current == .action, text.count >= 4, text.hasSuffix(":"),
           text.dropLast().allSatisfy({ ($0.isLetter && $0.isUppercase) || $0.isWhitespace }),
           text.contains(where: \.isLetter) {
            return .transition
        }
        return nil
    }
}

/// Page estimation by line counting: 55 lines per page in Courier 12 pt, with each element's
/// own line width and spacing.
public enum ScreenplayPagination {
    public static let linesPerPage = 55

    private static func spacing(_ e: ScreenplayElement) -> (before: Int, after: Int) {
        switch e {
        case .sceneHeading: (2, 1)
        case .action, .character: (1, 0)
        case .dialogue, .parenthetical: (0, 0)
        case .transition: (1, 1)
        }
    }

    private static func charsPerLine(_ e: ScreenplayElement) -> Int {
        switch e {
        case .sceneHeading, .action: 60
        case .character, .dialogue: 35
        case .parenthetical: 25
        case .transition: 55
        }
    }

    /// Lines a block takes on the page, including the blank lines around it.
    public static func lines(of block: ScreenplayBlock) -> Int {
        let element = block.element
        let width = charsPerLine(element)
        // Line breaks inside a block each start a new line.
        let text = block.text.components(separatedBy: "\n")
            .reduce(0) { $0 + max(1, Int((Double($1.count) / Double(width)).rounded(.up))) }
        let s = spacing(element)
        return s.before + max(1, text) + s.after
    }

    /// Indices of the blocks that start a new page (page 2 starts at the first index, and so on).
    public static func pageStarts(in blocks: [ScreenplayBlock]) -> [Int] {
        var starts: [Int] = []
        var line = 0
        for (i, block) in blocks.enumerated() {
            let n = lines(of: block)
            if line + n > linesPerPage, line > 0 {
                starts.append(i)
                line = 0
            }
            line += n
        }
        return starts
    }

    public static func pageCount(of blocks: [ScreenplayBlock]) -> Int { pageStarts(in: blocks).count + 1 }

    /// The page (1-based) a block is on.
    public static func page(ofBlock index: Int, starts: [Int]) -> Int {
        1 + starts.count(where: { $0 <= index })
    }

    public static func wordCount(of blocks: [ScreenplayBlock]) -> Int {
        blocks.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }
}

/// Names offered while typing a character cue or a scene heading.
public struct ScreenplayAutocompleteData: Decodable, Sendable, Hashable {
    public var characters: [String]
    public var locations: [String]
    /// `character:` or `location:` and a library entry's name in the screenplay, upper-cased → the
    /// names of the entries of that kind that have it (`merging(library:)`), so a suggestion can
    /// say where it comes from (`ScreenplayAutocomplete.libraryNames`). Not from the server.
    public var libraryNames: [String: [String]] = [:]

    enum CodingKeys: String, CodingKey { case characters, locations }

    public init(characters: [String] = [], locations: [String] = [], libraryNames: [String: [String]] = [:]) {
        self.characters = characters
        self.locations = locations
        self.libraryNames = libraryNames
    }

    /// Adds the library's names in the screenplay (`LibraryEntity.scriptName`) before the
    /// server's names: a character's cue (COBRA) to the characters, a location's heading name to
    /// the locations. The server's list (`…/screenplay/autocomplete`) has only the entries' names,
    /// so these come from the library the app has loaded. A name two entries share is offered
    /// once, and its hint names both.
    public func merging(library: [LibraryEntity]) -> ScreenplayAutocompleteData {
        var names: [String: [String]] = [:]
        var chars: [String] = [], locs: [String] = []
        for entity in library {
            guard let scriptName = entity.screenplayName, entity.kind != .prop else { continue }
            let key = Self.libraryKey(entity.kind, scriptName)
            if names[key] == nil {
                if entity.kind == .character { chars.append(scriptName) } else { locs.append(scriptName) }
            }
            names[key, default: []].append(entity.name)
        }
        for key in names.keys { names[key]?.sort { $0.localizedStandardCompare($1) == .orderedAscending } }
        // The server's list may have the same name (an entry called what another's cue is): once, first.
        let seenC = Set(chars.map { $0.uppercased() }), seenL = Set(locs.map { $0.uppercased() })
        return ScreenplayAutocompleteData(characters: chars + characters.filter { !seenC.contains($0.uppercased()) },
                                          locations: locs + locations.filter { !seenL.contains($0.uppercased()) },
                                          libraryNames: names)
    }

    static func libraryKey(_ kind: LibraryEntity.Kind, _ name: String) -> String { "\(kind.rawValue):\(name.uppercased())" }

    /// Adds the names already used in the script (cues without their extension, heading
    /// locations), so a name typed once is offered the next time even before it is in the library.
    /// The line being typed (`excluding`) is left out, or it would be offered back to itself.
    public func merging(scriptNames blocks: [ScreenplayBlock], excluding: Int? = nil) -> ScreenplayAutocompleteData {
        var chars = characters, locs = locations
        var seenC = Set(chars.map { $0.uppercased() }), seenL = Set(locs.map { $0.uppercased() })
        for (i, block) in blocks.enumerated() where i != excluding {
            switch block.element {
            case .character:
                let name = ScreenplayAutocomplete.cueName(block.text)
                if !name.isEmpty, seenC.insert(name.uppercased()).inserted { chars.append(name.uppercased()) }
            case .sceneHeading:
                if let loc = ScreenplayHeadingParts(block.text).location, ScreenplayHeadingParts(block.text).intExt != nil,
                   seenL.insert(loc.uppercased()).inserted { locs.append(loc.uppercased()) }
            default: break
            }
        }
        return ScreenplayAutocompleteData(characters: chars, locations: locs, libraryNames: libraryNames)
    }
}

public enum ScreenplayAutocomplete {
    public static let extensions = ["(V.O.)", "(O.S.)", "(O.C.)", "(CONT'D)"]

    /// The name of a cue without its extension: `ANNA (V.O.)` → `ANNA`.
    public static func cueName(_ cue: String) -> String {
        (cue.split(separator: "(", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? cue)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The library entries a suggestion is the name in the screenplay of (`merging(library:)`):
    /// `COBRA (V.O.)` → ["Otávio "O Cobra" Valente"], `INT. SUPPER CLUB – ROOFTOP` → the location.
    /// Empty for a name that is no entry's name in the screenplay.
    public static func libraryNames(for suggestion: String, element: ScreenplayElement,
                                    data: ScreenplayAutocompleteData) -> [String] {
        let key: String? = switch element {
        case .character: ScreenplayAutocompleteData.libraryKey(.character, cueName(suggestion))
        case .sceneHeading: ScreenplayHeadingParts(suggestion).location.map { ScreenplayAutocompleteData.libraryKey(.location, $0) }
        default: nil
        }
        return key.flatMap { data.libraryNames[$0] } ?? []
    }

    /// Whole-line replacements for the line being typed (at most six).
    /// - Character cue: names starting with the text; when the text is exactly a known name,
    ///   that name with each extension.
    /// - Scene heading: after `INT.`/`EXT.`, locations starting with what follows.
    public static func suggestions(for text: String, element: ScreenplayElement,
                                   data: ScreenplayAutocompleteData) -> [String] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return [] }
        let upper = typed.uppercased()
        switch element {
        case .character:
            if let exact = data.characters.first(where: { $0.uppercased() == upper }) {
                // Longer names that start the same way come first, then the extensions.
                let longer = data.characters.filter { $0.uppercased().hasPrefix(upper) && $0.uppercased() != upper }
                return Array((longer.map { $0.uppercased() } + extensions.map { "\(exact.uppercased()) \($0)" }).prefix(6))
            }
            return Array(data.characters.filter { $0.uppercased().hasPrefix(upper) }.map { $0.uppercased() }.prefix(6))
        case .sceneHeading:
            let parts = ScreenplayHeadingParts(typed)
            guard let prefix = parts.intExt, parts.timeOfDay == nil, let typedLocation = parts.location?.uppercased() else { return [] }
            return Array(data.locations
                .filter { $0.uppercased().hasPrefix(typedLocation) && $0.uppercased() != typedLocation }
                .map { "\(prefix). \($0.uppercased())" }
                .prefix(6))
        default:
            return []
        }
    }
}

/// One scene heading as `POST /projects/:id/screenplay/sync-scenes` wants it.
public struct SceneHeadingSync: Encodable, Sendable, Hashable {
    public var index: Int
    public var text: String
    public var intExt: String?
    public var location: String?
    public var timeOfDay: String?

    private enum CodingKeys: String, CodingKey { case index, text, intExt, location, timeOfDay }

    // The server's schema wants the three keys present (nullable), so nils are encoded as null.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(index, forKey: .index)
        try c.encode(text, forKey: .text)
        try c.encode(intExt, forKey: .intExt)
        try c.encode(location, forKey: .location)
        try c.encode(timeOfDay, forKey: .timeOfDay)
    }

    /// The script's non-empty scene headings in order. The parts are read from the heading
    /// text (always current); block attributes written by a web import are the fallback for
    /// headings without an `INT.`/`EXT.` prefix.
    public static func headings(in blocks: [ScreenplayBlock]) -> [SceneHeadingSync] {
        var result: [SceneHeadingSync] = []
        for block in blocks where block.element == .sceneHeading {
            let text = block.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let parsed = ScreenplayHeadingParts(text)
            result.append(SceneHeadingSync(index: result.count, text: text,
                                           intExt: parsed.intExt ?? block.attrs["intExt"]?.stringValue,
                                           location: parsed.intExt != nil ? parsed.location : (block.attrs["location"]?.stringValue ?? parsed.location),
                                           timeOfDay: parsed.intExt != nil ? parsed.timeOfDay : block.attrs["timeOfDay"]?.stringValue))
        }
        return result
    }
}
