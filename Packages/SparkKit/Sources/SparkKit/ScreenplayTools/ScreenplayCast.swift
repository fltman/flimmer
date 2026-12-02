import CoreGraphics
import Foundation

// Who and what is in which scene of a script, read from the text alone: the appearances
// matrix and the relationship graph of the screenplay mode. Nothing here calls the server;
// the graph can take the Dramaturg's (paid) relationship analysis on top.

/// The cast of a script: its scenes, and every character, place and prop with the scenes
/// it is in.
///
/// - Characters are the cues (`ANNA (V.O.)` is ANNA) plus library characters named in the
///   action. A name counts as a mention only when it is written like a name: capitalised
///   (`Anna`, `ANNA`) for a library character, in capitals (`ANNA`) for one that is only in
///   the script, so a Swedish "man" never makes the cue MAN appear. A genitive `s` is allowed.
/// - Places are the scene headings' locations (`INT. KÖKET - NATT` is KÖKET).
/// - Props are library props named anywhere in the action, in any case, also in a definite
///   form (`Kniv` matches "kniven").
///
/// Script names are matched to the library ignoring case: first to an entry's name in the
/// screenplay (`LibraryEntity.scriptName`, the cue COBRA for Otávio "O Cobra" Valente), then to
/// its name; a cue that is a library character's first name (ANNA for "Anna Berg") is that
/// character when no other has it. Two entries with the same name in the screenplay are never
/// guessed between: the script's name stays an entity of its own, with both named (`sharedBy`).
/// Nicknames are never guessed either: "O Cobra" in a name does not make COBRA that character.
public struct ScreenplayCast: Sendable, Hashable {
    public struct Scene: Sendable, Hashable, Identifiable {
        /// Position in `scenes`.
        public var id: Int
        /// 1-based number among the headed scenes; `nil` for text before the first heading.
        public var number: Int?
        public var heading: String
        /// Index of the scene's first block (its heading) in the script.
        public var blockIndex: Int
    }

    /// How an entity is in one scene.
    public struct Appearance: Sendable, Hashable {
        /// Speeches (cues) in the scene.
        public var speeches = 0
        /// Times named in the action (for a place: its scene heading).
        public var mentions = 0
        public init(speeches: Int = 0, mentions: Int = 0) { self.speeches = speeches; self.mentions = mentions }
    }

    public struct Entity: Sendable, Hashable, Identifiable {
        /// `kind:KEY`, stable while the name is.
        public var id: String { "\(kind.rawValue):\(key)" }
        public var kind: LibraryEntity.Kind
        /// Upper-cased, single-spaced name (the matching key).
        public var key: String
        /// The library's spelling when matched, otherwise the script's.
        public var name: String
        public var libraryId: String?
        /// The matched entry's name in the screenplay when it is not just its name in capitals
        /// (COBRA under Otávio "O Cobra" Valente), for showing the two together.
        public var scriptName: String?
        /// Library entries that all have this name in the screenplay, so none of them was picked
        /// (sorted names; empty when the name is not shared).
        public var sharedBy: [String] = []
        /// Scene id → appearance.
        public var appearances: [Int: Appearance]

        public var sceneCount: Int { appearances.count }
        public var speeches: Int { appearances.values.reduce(0) { $0 + $1.speeches } }
        public var mentions: Int { appearances.values.reduce(0) { $0 + $1.mentions } }
        public func appearance(in scene: Int) -> Appearance? { appearances[scene] }
    }

    public var scenes: [Scene]
    /// Ordered by number of scenes, then speeches, then name.
    public var characters: [Entity]
    /// In order of first appearance.
    public var locations: [Entity]
    /// In order of first appearance.
    public var props: [Entity]

    public var entities: [Entity] { characters + locations + props }
    public func entity(_ id: String) -> Entity? { entities.first { $0.id == id } }

    public init(blocks: [ScreenplayBlock], library: [LibraryEntity] = []) {
        let ranges = ScreenplaySceneRange.scenes(in: blocks)
        let characterIndex = NameIndex(library.filter { $0.kind == .character })
        let locationIndex = NameIndex(library.filter { $0.kind == .location })
        let propIndex = NameIndex(library.filter { $0.kind == .prop })
        let libraryProps = propIndex.entities

        // Script-only cue names are looked for in the action too (in capitals).
        var scriptCueKeys: [String] = []
        var seenCue = Set<String>()
        for block in blocks where block.element == .character {
            let key = Self.cueKey(block.text)
            if !key.isEmpty, characterIndex.match(key) == nil, seenCue.insert(key).inserted { scriptCueKeys.append(key) }
        }

        var characters: [String: Entity] = [:]
        var characterOrder: [String] = []
        var locations: [String: Entity] = [:]
        var locationOrder: [String] = []
        var props: [String: Entity] = [:]
        var propOrder: [String] = []
        var scenes: [Scene] = []

        func add(_ kind: LibraryEntity.Kind, key: String, name: String, libraryId: String?, scriptName: String? = nil,
                 sharedBy: [String] = [], scene: Int,
                 into table: inout [String: Entity], order: inout [String], _ change: (inout Appearance) -> Void) {
            var entity = table[key] ?? Entity(kind: kind, key: key, name: name, libraryId: libraryId, scriptName: scriptName,
                                              sharedBy: sharedBy, appearances: [:])
            if table[key] == nil { order.append(key) }
            var appearance = entity.appearances[scene] ?? Appearance()
            change(&appearance)
            entity.appearances[scene] = appearance
            table[key] = entity
        }

        var headedCount = 0
        for range in ranges {
            let first = blocks[range.range.lowerBound]
            let isHeaded = first.element == .sceneHeading
            let sceneId = scenes.count
            var touched = false

            if isHeaded, let location = ScreenplayHeadingParts(first.text).location.map(Self.key), !location.isEmpty {
                let found = Found(locationIndex.resolve(location), scriptKey: location)
                add(.location, key: found.key, name: found.name, libraryId: found.libraryId, scriptName: found.scriptName,
                    sharedBy: found.sharedBy, scene: sceneId, into: &locations, order: &locationOrder) { $0.mentions += 1 }
                touched = true
            }
            for index in range.range {
                let block = blocks[index]
                switch block.element {
                case .character:
                    let key = Self.cueKey(block.text)
                    guard !key.isEmpty else { continue }
                    let found = Found(characterIndex.resolve(key), scriptKey: key)
                    add(.character, key: found.key, name: found.name, libraryId: found.libraryId, scriptName: found.scriptName,
                        sharedBy: found.sharedBy, scene: sceneId, into: &characters, order: &characterOrder) { $0.speeches += 1 }
                    touched = true
                case .action:
                    let text = block.text
                    for entity in characterIndex.entities {
                        // A unique first name also counts ("Anna" for Anna Berg); the full name contains it.
                        // So does a name in the screenplay no other entry has (COBRA); the largest count wins,
                        // as one name may contain another.
                        let full = Self.mentionCount(of: entity.name, in: text, rule: .capitalised)
                        let alias = characterIndex.firstNameAlias(for: entity).map { Self.mentionCount(of: $0, in: text, rule: .capitalised) } ?? 0
                        let cue = characterIndex.scriptNameAlias(for: entity).map { Self.mentionCount(of: $0, in: text, rule: .capitalised) } ?? 0
                        let n = max(full, alias, cue)
                        if n > 0 {
                            add(.character, key: Self.key(entity.name), name: entity.name, libraryId: entity.id,
                                scriptName: Self.shownScriptName(entity),
                                scene: sceneId, into: &characters, order: &characterOrder) { $0.mentions += n }
                            touched = true
                        }
                    }
                    for key in scriptCueKeys {
                        let n = Self.mentionCount(of: key, in: text, rule: .capitals)
                        if n > 0 {
                            add(.character, key: key, name: key, libraryId: nil, sharedBy: characterIndex.sharedBy(key),
                                scene: sceneId, into: &characters, order: &characterOrder) { $0.mentions += n }
                            touched = true
                        }
                    }
                    for prop in libraryProps {
                        let full = Self.mentionCount(of: prop.name, in: text, rule: .anyCaseDefinite)
                        let cue = propIndex.scriptNameAlias(for: prop).map { Self.mentionCount(of: $0, in: text, rule: .anyCaseDefinite) } ?? 0
                        let n = max(full, cue)
                        if n > 0 {
                            add(.prop, key: Self.key(prop.name), name: prop.name, libraryId: prop.id, scriptName: Self.shownScriptName(prop),
                                scene: sceneId, into: &props, order: &propOrder) { $0.mentions += n }
                            touched = true
                        }
                    }
                    // A name in the screenplay that two props share is a prop of its own, with both named.
                    for (key, spelling) in propIndex.sharedScriptNames {
                        let n = Self.mentionCount(of: spelling, in: text, rule: .anyCaseDefinite)
                        if n > 0 {
                            add(.prop, key: key, name: spelling, libraryId: nil, sharedBy: propIndex.sharedBy(key),
                                scene: sceneId, into: &props, order: &propOrder) { $0.mentions += n }
                            touched = true
                        }
                    }
                default:
                    break
                }
            }
            // Text before the first heading is a scene here only when someone is in it.
            guard isHeaded || touched else { continue }
            if isHeaded { headedCount += 1 }
            scenes.append(Scene(id: sceneId, number: isHeaded ? headedCount : nil, heading: isHeaded ? first.text : L("screenplay.scene.opening"),
                                blockIndex: range.range.lowerBound))
        }

        self.scenes = scenes
        self.characters = characterOrder.compactMap { characters[$0] }.sorted {
            ($0.sceneCount, $0.speeches) != ($1.sceneCount, $1.speeches)
                ? ($0.sceneCount, $0.speeches) > ($1.sceneCount, $1.speeches)
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        self.locations = locationOrder.compactMap { locations[$0] }
        self.props = propOrder.compactMap { props[$0] }
    }

    // MARK: Names

    /// Matching key: upper-cased, whitespace collapsed, trimmed.
    public static func key(_ name: String) -> String {
        name.uppercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The character a cue names: without its extension and a trailing CONT'D.
    public static func cueKey(_ cue: String) -> String {
        var name = key(ScreenplayAutocomplete.cueName(cue))
        for suffix in [" CONT'D", " CONT’D", " CONT."] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    enum MentionRule {
        /// Starts with a capital (a proper name in running text).
        case capitalised
        /// All in capitals (a script's first-appearance convention).
        case capitals
        /// Any case; up to three more letters (a Swedish definite form) for names of four or more.
        case anyCaseDefinite
    }

    /// Whole-word occurrences of `name` in `text` under `rule`.
    static func mentionCount(of name: String, in text: String, rule: MentionRule) -> Int {
        let needle = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !needle.isEmpty, needle.contains(where: \.isLetter) else { return 0 }
        var count = 0
        var searchStart = text.startIndex
        while let found = text.range(of: needle, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
            searchStart = found.upperBound
            if found.lowerBound > text.startIndex, isWordCharacter(text[text.index(before: found.lowerBound)]) { continue }
            // Letters right after the name: none, a genitive s, or a definite ending.
            var end = found.upperBound
            var extra = 0
            while end < text.endIndex, isWordCharacter(text[end]) { extra += 1; end = text.index(after: end) }
            let tail = text[found.upperBound..<end].lowercased()
            let match = String(text[found])
            switch rule {
            case .capitalised:
                guard extra == 0 || tail == "s", match.first?.isUppercase == true else { continue }
            case .capitals:
                guard extra == 0 || tail == "s", match == match.uppercased() else { continue }
            case .anyCaseDefinite:
                guard extra == 0 || (needle.count >= 4 && extra <= 3 && tail.allSatisfy(\.isLetter)) else { continue }
            }
            count += 1
            searchStart = end
        }
        return count
    }

    private static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// The name in the screenplay shown with a matched entry's name: only when it says more than
    /// the name in capitals (Erik with ERIK shows nothing extra).
    static func shownScriptName(_ entity: LibraryEntity) -> String? {
        guard let name = entity.screenplayName, key(name) != key(entity.name) else { return nil }
        return name
    }

    /// What one script name (a cue, a heading's location) is, as an entity's key, name and link.
    struct Found {
        var key: String
        var name: String
        var libraryId: String?
        var scriptName: String?
        var sharedBy: [String] = []

        init(_ match: NameIndex.Match?, scriptKey: String) {
            switch match {
            case .entity(let lib)?:
                key = ScreenplayCast.key(lib.name); name = lib.name; libraryId = lib.id
                scriptName = ScreenplayCast.shownScriptName(lib)
            case .shared(let list)?:
                key = scriptKey; name = scriptKey
                sharedBy = list.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            case nil:
                key = scriptKey; name = scriptKey
            }
        }
    }

    /// Library entities of one kind by key: their names in the screenplay first, then their
    /// names, with unique first names as aliases.
    struct NameIndex {
        /// What a script name is in the library.
        enum Match: Equatable {
            /// One entry: by its only name in the screenplay, its name, or its unique first name.
            case entity(LibraryEntity)
            /// Several entries have it as their name in the screenplay: none is picked.
            case shared([LibraryEntity])
        }

        let entities: [LibraryEntity]
        private var byScriptName: [String: [LibraryEntity]] = [:]
        private var byKey: [String: LibraryEntity] = [:]
        private var byFirstName: [String: LibraryEntity] = [:]

        init(_ entities: [LibraryEntity]) {
            self.entities = entities
            for e in entities {
                guard let scriptName = e.screenplayName else { continue }
                let key = ScreenplayCast.key(scriptName)
                if !key.isEmpty { byScriptName[key, default: []].append(e) }
            }
            var firstNames: [String: [LibraryEntity]] = [:]
            for e in entities {
                let key = ScreenplayCast.key(e.name)
                guard !key.isEmpty else { continue }
                if byKey[key] == nil { byKey[key] = e }
                let words = key.split(separator: " ")
                if words.count > 1 { firstNames[String(words[0]), default: []].append(e) }
            }
            // A first name that is someone's name in the screenplay is theirs, not an alias.
            for (first, list) in firstNames where list.count == 1 && byKey[first] == nil && byScriptName[first] == nil {
                byFirstName[first] = list[0]
            }
        }

        /// The name in the screenplay first (one entry, or several: shared), then the name, then
        /// the unique first name. Nil: nothing in the library is called that.
        func resolve(_ key: String) -> Match? {
            if let list = byScriptName[key] { return list.count == 1 ? .entity(list[0]) : .shared(list) }
            return (byKey[key] ?? byFirstName[key]).map(Match.entity)
        }

        /// The one entry a script name is; nil when none is, or when several share it.
        func match(_ key: String) -> LibraryEntity? {
            if case .entity(let e)? = resolve(key) { return e }
            return nil
        }

        /// The names of the entries that share `key` as their name in the screenplay, sorted;
        /// empty when fewer than two have it.
        func sharedBy(_ key: String) -> [String] {
            guard let list = byScriptName[key], list.count > 1 else { return [] }
            return list.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }

        /// Names in the screenplay that more than one entry has: key → the first entry's spelling.
        var sharedScriptNames: [(key: String, spelling: String)] {
            byScriptName.filter { $0.value.count > 1 }
                .compactMap { key, list in list.first?.screenplayName.map { (key: key, spelling: $0) } }
                .sorted { $0.key < $1.key }
        }

        /// The first name an entity can also be called by, when it is unique.
        func firstNameAlias(for entity: LibraryEntity) -> String? {
            let words = ScreenplayCast.key(entity.name).split(separator: " ")
            guard words.count > 1, byFirstName[String(words[0])]?.id == entity.id else { return nil }
            return String(words[0])
        }

        /// The entity's name in the screenplay, when no other entry has it.
        func scriptNameAlias(for entity: LibraryEntity) -> String? {
            guard let name = entity.screenplayName, byScriptName[ScreenplayCast.key(name)]?.count == 1 else { return nil }
            return name
        }
    }
}

// MARK: - Relationship graph

/// The relationship graph of a script: its characters, places and props as nodes, linked when
/// they share scenes (the link's weight is the number of scenes). The Dramaturg's relationship
/// analysis can be laid on top: it names the kind of relationship between two characters.
public struct ScreenplayEntityGraph: Sendable, Hashable {
    public struct Node: Sendable, Hashable, Identifiable {
        public var id: String
        public var kind: LibraryEntity.Kind
        public var name: String
        public var libraryId: String?
        public var sceneCount: Int
        public var speeches: Int
        /// The entry's name in the screenplay, shown under its name (COBRA under Otávio "O Cobra" Valente).
        public var scriptName: String?
        /// Library entries that share this name in the screenplay; none was picked.
        public var sharedBy: [String] = []
    }

    public struct Relation: Sendable, Hashable {
        /// The analysis's type (`romantic`, `ally` …); `RelationshipAnalysis.typeTitle` names it.
        public var type: String
        public var description: String
    }

    public struct Edge: Sendable, Hashable, Identifiable {
        /// `source|target`, with the ids in sorted order.
        public var id: String { "\(source)|\(target)" }
        public var source: String
        public var target: String
        /// Ids of the scenes both are in.
        public var scenes: [Int]
        public var relation: Relation?
        public var weight: Int { scenes.count }
    }

    public var nodes: [Node]
    public var edges: [Edge]

    /// - Parameters:
    ///   - kinds: the kinds of entity to include.
    ///   - minimumSharedScenes: links sharing fewer scenes are left out (a typed relation always stays).
    public init(cast: ScreenplayCast, kinds: Set<LibraryEntity.Kind> = Set(LibraryEntity.Kind.allCases),
                minimumSharedScenes: Int = 1) {
        let included = cast.entities.filter { kinds.contains($0.kind) }
        nodes = included.map {
            Node(id: $0.id, kind: $0.kind, name: $0.name, libraryId: $0.libraryId, sceneCount: $0.sceneCount, speeches: $0.speeches,
                 scriptName: $0.scriptName, sharedBy: $0.sharedBy)
        }
        var shared: [String: (String, String, [Int])] = [:]
        for scene in cast.scenes {
            let present = included.filter { $0.appearances[scene.id] != nil }.map(\.id).sorted()
            for i in present.indices {
                for j in present.indices where j > i {
                    let key = "\(present[i])|\(present[j])"
                    shared[key, default: (present[i], present[j], [])].2.append(scene.id)
                }
            }
        }
        edges = shared.values
            .filter { $0.2.count >= max(1, minimumSharedScenes) }
            .map { Edge(source: $0.0, target: $0.1, scenes: $0.2) }
            .sorted { $0.id < $1.id }
    }

    public func node(_ id: String) -> Node? { nodes.first { $0.id == id } }

    /// Edges touching a node.
    public func edges(of id: String) -> [Edge] { edges.filter { $0.source == id || $0.target == id } }

    /// Lays the Dramaturg's relationships on top: each names the kind of link between two
    /// characters. Names are matched like cues; a character the script does not have becomes
    /// a node of its own, and a pair that shares no scene gets a link with no scenes.
    public mutating func apply(_ analysis: RelationshipAnalysis, library: [LibraryEntity] = []) {
        let index = ScreenplayCast.NameIndex(library.filter { $0.kind == .character })
        func nodeId(_ name: String) -> String? {
            let key = ScreenplayCast.cueKey(name)
            guard !key.isEmpty else { return nil }
            let resolved = index.match(key).map { ScreenplayCast.key($0.name) } ?? key
            let id = "\(LibraryEntity.Kind.character.rawValue):\(resolved)"
            if !nodes.contains(where: { $0.id == id }) {
                // A first name for a script character with a longer name ("ANNA" for "ANNA BERG").
                if let full = nodes.first(where: { $0.kind == .character && ScreenplayCast.key($0.name).split(separator: " ").first.map(String.init) == key }) {
                    return full.id
                }
                let lib = index.match(key)
                nodes.append(Node(id: id, kind: .character, name: lib?.name ?? name.trimmingCharacters(in: .whitespaces),
                                  libraryId: lib?.id, sceneCount: 0, speeches: 0, scriptName: lib.flatMap(ScreenplayCast.shownScriptName),
                                  sharedBy: index.sharedBy(key)))
            }
            return id
        }
        for r in analysis.relationships {
            guard let a = nodeId(r.from), let b = nodeId(r.to), a != b else { continue }
            let (source, target) = a < b ? (a, b) : (b, a)
            let relation = Relation(type: r.type.lowercased(), description: r.description)
            if let i = edges.firstIndex(where: { $0.source == source && $0.target == target }) {
                edges[i].relation = relation
            } else {
                edges.append(Edge(source: source, target: target, scenes: [], relation: relation))
            }
        }
        edges.sort { $0.id < $1.id }
    }
}

// MARK: - Layout

/// Force-directed layout (Fruchterman–Reingold) in the unit square, deterministic: the same
/// graph always gets the same picture. Nodes start on a circle in the given order; linked
/// nodes pull together by the strength of the link, all nodes push apart, and a weak pull to
/// the centre keeps separate groups in view.
public enum GraphLayout {
    public struct Link: Sendable, Hashable {
        public var source: String
        public var target: String
        public var weight: Double
        public init(source: String, target: String, weight: Double) { self.source = source; self.target = target; self.weight = weight }
    }

    /// Positions in 0…1 (inside `margin`), by node id.
    /// - Parameters:
    ///   - fixed: nodes that stay where they are (dragged by the user); they still push and pull the others.
    ///   - aspect: width / height of the view, so the spread fills a wide view.
    public static func positions(nodes: [String], links: [Link], fixed: [String: CGPoint] = [:],
                                 aspect: Double = 1.4, iterations: Int = 300, margin: Double = 0.06) -> [String: CGPoint] {
        let n = nodes.count
        guard n > 0 else { return [:] }
        let lo = margin, hi = 1 - margin
        if n == 1 { return [nodes[0]: fixed[nodes[0]] ?? CGPoint(x: 0.5, y: 0.5)] }
        let index = Dictionary(nodes.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // Work in a box of `aspect` × 1, so distances look even on screen.
        let w = max(0.2, aspect), h = 1.0
        var x = [Double](repeating: 0, count: n), y = [Double](repeating: 0, count: n)
        var pinned = [Bool](repeating: false, count: n)
        for (i, id) in nodes.enumerated() {
            if let p = fixed[id] {
                x[i] = Double(p.x) * w; y[i] = Double(p.y) * h; pinned[i] = true
            } else {
                let angle = Double(i) / Double(n) * 2 * .pi - .pi / 2
                x[i] = w / 2 + cos(angle) * w * 0.35
                y[i] = h / 2 + sin(angle) * h * 0.35
            }
        }
        let pairs: [(Int, Int, Double)] = links.compactMap { link in
            guard let a = index[link.source], let b = index[link.target], a != b else { return nil }
            return (a, b, 1 + log(max(1, link.weight)))
        }
        let k = 0.75 * sqrt(w * h / Double(n))
        var temperature = w / 8
        let cooling = temperature / Double(max(1, iterations))
        for _ in 0..<max(0, iterations) {
            var dx = [Double](repeating: 0, count: n), dy = [Double](repeating: 0, count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    var ex = x[i] - x[j], ey = y[i] - y[j]
                    var d = sqrt(ex * ex + ey * ey)
                    if d < 1e-6 {
                        // Same spot: separate them in a fixed direction.
                        ex = 1e-3 * Double(i - j); ey = 1e-3; d = sqrt(ex * ex + ey * ey)
                    }
                    let f = k * k / d
                    dx[i] += ex / d * f; dy[i] += ey / d * f
                    dx[j] -= ex / d * f; dy[j] -= ey / d * f
                }
            }
            for (a, b, strength) in pairs {
                let ex = x[a] - x[b], ey = y[a] - y[b]
                let d = max(1e-6, sqrt(ex * ex + ey * ey))
                let f = d * d / k * strength
                dx[a] -= ex / d * f; dy[a] -= ey / d * f
                dx[b] += ex / d * f; dy[b] += ey / d * f
            }
            for i in 0..<n where !pinned[i] {
                dx[i] += (w / 2 - x[i]) * k * 0.6
                dy[i] += (h / 2 - y[i]) * k * 0.6
                let d = sqrt(dx[i] * dx[i] + dy[i] * dy[i])
                if d > 0 {
                    let step = min(d, temperature)
                    x[i] += dx[i] / d * step; y[i] += dy[i] / d * step
                }
                x[i] = min(max(x[i], lo * w), hi * w)
                y[i] = min(max(y[i], lo * h), hi * h)
            }
            temperature = max(temperature - cooling, w / 400)
        }
        var result: [String: CGPoint] = [:]
        for (i, id) in nodes.enumerated() {
            result[id] = fixed[id] ?? CGPoint(x: x[i] / w, y: y[i] / h)
        }
        return result
    }
}
