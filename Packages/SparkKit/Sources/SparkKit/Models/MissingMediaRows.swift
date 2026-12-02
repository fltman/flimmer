import Foundation

// THE LIST OF MISSING FILES, ROW BY ROW, AND THE MARK ON A CANVAS NODE AT ANY ZOOM.
//
// The list once read "Image: filen saknas helt. Används: 1 tagning (Shot 4B)." two hundred
// times: the asset's name is the generic word the generator gave it, so no row could be told
// from the next. A row now carries what identifies the file to a person: its thumbnail when
// one is left, its name ONLY when the name is not a generic one, otherwise the start of its
// prompt, otherwise the node's label, otherwise its kind and the day it was made; and where it
// is used. The rows are grouped by the scene they are used in, then the canvas, then unused.

/// One row of the list.
public struct MissingMediaRow: Identifiable, Hashable, Sendable {
    /// `asset:<id>` or `node:<id>`.
    public var id: String
    /// What tells the file apart: its name, the start of its prompt, or its kind and date.
    public var title: String
    /// "Bild, 3 nov. 2026" (the kind alone when the server did not say when).
    public var kindAndDate: String
    /// "Originalet saknas, miniatyren finns kvar" or "Filen saknas helt".
    public var state: String
    /// "Används: Shot 4B, på tidslinjen, på canvasen" or "Används inte i projektet".
    public var usedText: String
    /// The thumbnail's address when the server still has it.
    public var thumbnail: String?
    public var isVideo: Bool

    /// The row as one line of text (copied, and read by VoiceOver).
    public var line: String { "\(title). \(kindAndDate). \(state). \(usedText)." }
}

/// The rows used in one place: a scene, the canvas, or nowhere.
public struct MissingMediaGroup: Identifiable, Hashable, Sendable {
    public var title: String
    public var rows: [MissingMediaRow]
    public var id: String { title }
}

public enum MissingMediaRows {
    public static var onCanvas: String { L("missingRows.group.canvas") }
    public static var unused: String { L("missingRows.unused") }
    static var stateThumbnailOnly: String { L("missingRows.state.thumbnailOnly") }
    static var stateGone: String { L("missingRows.state.gone") }

    /// Whether a name says nothing about the file: the generator's word ("Image", "video.mp4"),
    /// nothing at all, or a file name made of an identifier ("video-4be1fada-….mp4").
    public static func isGeneric(_ name: String?) -> Bool {
        guard let name else { return true }
        var stem = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let dot = stem.lastIndex(of: "."), stem.distance(from: dot, to: stem.endIndex) <= 6 { stem = String(stem[..<dot]) }
        if stem.isEmpty { return true }
        if stem.range(of: #"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#, options: .regularExpression) != nil { return true }
        if stem.range(of: #"[0-9a-f]{16,}"#, options: .regularExpression) != nil { return true }
        if stem.range(of: #"^\d+$"#, options: .regularExpression) != nil { return true }
        let words = "image|img|video|audio|sound|file|untitled|generated|generation|output|download|upload|blob|reference|picture|photo|clip|bild|film|ljud|fil|namnlös" // i18n:ok words a generator names a file with, in both languages; never shown
        return stem.range(of: "^(\(words))([-_ ]?\\d+)?$", options: .regularExpression) != nil
    }

    /// "Bild", "Film", "Ljud", "3D-modell"…
    public static func kindWord(_ kind: String, url: String) -> String {
        if GLTFFile.isModel(url) { return L("missingRows.kind.model") }
        if isFilm(kind, url: url) { return L("missingRows.kind.film") }
        switch kind.lowercased() {
        case "audio": return L("missingRows.kind.sound")
        case "model": return L("missingRows.kind.model")
        case "reference": return L("missingRows.kind.reference")
        case "image": return L("missingRows.kind.image")
        default: return L("missingRows.kind.file")
        }
    }

    /// Whether the row is a film: by what the file is, never by the word it is shown with.
    static func isFilm(_ kind: String, url: String) -> Bool {
        if GLTFFile.isModel(url) { return false }
        switch kind.lowercased() {
        case "video": return true
        case "audio", "model": return false
        default: return APIClient.isFilmFile(url)
        }
    }

    /// "3 nov. 2026" from the server's ISO 8601 time; nil when it is not one.
    public static func day(_ iso: String?, timeZone: TimeZone = .current) -> String? {
        guard let iso else { return nil }
        let parsed = (try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(iso, strategy: .iso8601))
        guard let parsed else { return nil }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.locale = Localization.locale
        style.timeZone = timeZone
        return parsed.formatted(style)
    }

    /// The first words of a prompt, in quotation marks: "”A lighthouse at dusk, seen from…”".
    public static func promptStart(_ prompt: String?, words limit: Int = 9) -> String? {
        guard let prompt else { return nil }
        let words = prompt.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        var text = words.prefix(limit).joined(separator: " ")
        if text.count > 70 { text = String(text.prefix(70)) }
        let cut = words.count > limit || text.count < words.prefix(limit).joined(separator: " ").count
        return "”\(text)\(cut ? "…" : "")”"
    }

    static func title(name: String?, prompt: String?, nodes: [MissingMediaFile.NodeUse], kind: String, day: String?) -> String {
        if let name, !isGeneric(name) { return name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let start = promptStart(prompt) { return start }
        if let label = nodes.compactMap(\.label).first(where: { !isGeneric($0) }) { return label }
        if let start = nodes.lazy.compactMap({ promptStart($0.prompt) }).first { return start }
        return day.map { L("missingRows.title.dated", kind, $0) } ?? L("missingRows.title.unnamed", kind)
    }

    static func row(_ file: MissingMediaFile, inGroup group: String, timeZone: TimeZone) -> MissingMediaRow {
        let kind = kindWord(file.kind, url: file.url)
        let day = day(file.createdAt, timeZone: timeZone)
        var parts: [String] = []
        var seen = Set<String>()
        for take in file.usedIn.takes where seen.insert(take.shotId).inserted {
            let elsewhere = take.sceneName.flatMap { $0 == group ? nil : $0 }
            parts.append(elsewhere.map { L("missingRows.used.shotInScene", take.shotName, $0) } ?? take.shotName)
        }
        if !file.usedIn.timelineClips.isEmpty { parts.append(L("missingRows.used.timeline")) }
        let nodes = file.usedIn.canvasNodes.count
        if nodes > 0 { parts.append(L("missingRows.used.canvas", count: nodes)) }
        return MissingMediaRow(
            id: "asset:\(file.assetId)",
            title: title(name: file.name, prompt: file.prompt, nodes: file.usedIn.nodes ?? [], kind: kind, day: day),
            kindAndDate: day.map { "\(kind), \($0)" } ?? kind,
            state: file.hasThumbnail && file.thumbnailUrl?.isEmpty == false ? stateThumbnailOnly : stateGone,
            usedText: parts.isEmpty ? unused : L("missingRows.used", parts.joined(separator: ", ")),
            thumbnail: file.availability.thumbnail, isVideo: isFilm(file.kind, url: file.url))
    }

    static func row(_ file: MissingCanvasFile, timeZone: TimeZone) -> MissingMediaRow {
        let kind = kindWord(file.kind, url: file.url)
        let day = day(file.createdAt, timeZone: timeZone)
        let node = MissingMediaFile.NodeUse(nodeId: file.nodeId, label: nil, prompt: file.prompt)
        return MissingMediaRow(
            id: "node:\(file.nodeId)",
            title: title(name: file.name, prompt: nil, nodes: [node], kind: kind, day: day),
            kindAndDate: day.map { "\(kind), \($0)" } ?? kind,
            state: file.availability.thumbnail != nil ? stateThumbnailOnly : stateGone,
            usedText: L("missingRows.used", L("missingRows.used.canvas", count: 1)),
            thumbnail: file.availability.thumbnail, isVideo: isFilm(file.kind, url: file.url))
    }

    /// The scene a file belongs under: of its shown take, else of any take, else of a node.
    static func scene(of file: MissingMediaFile) -> String? {
        file.usedIn.takes.first(where: \.selected)?.sceneName ?? file.usedIn.takes.lazy.compactMap(\.sceneName).first
            ?? file.usedIn.timelineClips.lazy.compactMap(\.sceneName).first ?? file.usedIn.nodes?.lazy.compactMap(\.sceneName).first
    }

    /// The whole list: the scenes in name order ("Scen 2" before "Scen 10"), then files of
    /// shots whose scene the server did not name, then the canvas, then what is not used.
    public static func groups(_ report: ProjectMissingMedia, timeZone: TimeZone = .current) -> [MissingMediaGroup] {
        let inShots = L("missingRows.group.shots")
        var byGroup: [String: [MissingMediaRow]] = [:]
        for file in report.files {
            let group = scene(of: file) ?? (!file.usedIn.takes.isEmpty || !file.usedIn.timelineClips.isEmpty ? inShots
                                            : (file.usedIn.canvasNodes.isEmpty ? unused : onCanvas))
            byGroup[group, default: []].append(row(file, inGroup: group, timeZone: timeZone))
        }
        for file in report.canvasFiles ?? [] {
            byGroup[file.sceneName ?? onCanvas, default: []].append(row(file, timeZone: timeZone))
        }
        let last = [inShots, onCanvas, unused]
        let scenes = byGroup.keys.filter { !last.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return (scenes + last).compactMap { title in
            byGroup[title].map { MissingMediaGroup(title: title, rows: $0.sorted { ($0.usedText, $0.title, $0.id) < ($1.usedText, $1.title, $1.id) }) }
        }
    }

    /// The list as text: a heading per group and a line per file.
    public static func text(_ groups: [MissingMediaGroup]) -> String {
        groups.map { "\($0.title)\n" + $0.rows.map { "  \($0.line)" }.joined(separator: "\n") }.joined(separator: "\n\n")
    }
}

/// How the mark on a canvas node is drawn at the current zoom: the words when they fit the
/// node as it is on screen, otherwise the warning sign alone (the words stay in the node's
/// help and its accessibility label). Never a sentence cut at the node's edge.
public struct MissingMarkLayout: Equatable, Sendable {
    public enum Form: Equatable, Sendable { case text, symbol }
    public var form: Form
    /// The font size in the node's own (world) coordinates.
    public var fontSize: Double
    /// Lines the words take (1 for the sign).
    public var lines: Int

    public static let symbol = "⚠︎"
    /// The smallest size the words are drawn at on screen, in points.
    public static let minimumOnScreen: Double = 10
    /// The sign's size on screen.
    public static let symbolOnScreen: Double = 14

    /// `nodeSize` in world coordinates, `zoom` screen points per world unit. `wraps`: the
    /// words may take up to three lines (the placeholder); a strip over a thumbnail has one.
    public static func choose(mark: String, nodeSize: CGSize, zoom: Double, wraps: Bool) -> MissingMarkLayout {
        let zoom = max(zoom, 0.0001)
        let width = Double(nodeSize.width), height = Double(nodeSize.height)
        // As large as before where that fits; else the smallest size that is readable on screen;
        // else the sign. So the words are shown from one width ON SCREEN, whatever the zoom.
        let smallest = minimumOnScreen / zoom
        let room = width - 8
        for size in [max(max(11, min(22, min(width, height) * 0.075)), smallest), smallest] {
            let needed = Double(mark.count + 2) * size * 0.6
            let lines = room > 0 ? Int(min((needed / room).rounded(.up), 1000)) : Int.max
            let longestWord = Double(mark.split(separator: " ").map(\.count).max() ?? 0) * size * 0.6
            if lines <= (wraps ? 3 : 1), Double(lines) * size * 1.7 <= height, longestWord <= room {
                return MissingMarkLayout(form: .text, fontSize: size, lines: max(lines, 1))
            }
        }
        // The sign alone, a constant size on screen, never larger than the node.
        let sign = (min(symbolOnScreen / zoom, min(width, height) * 0.8) * 2).rounded(.up) / 2
        return MissingMarkLayout(form: .symbol, fontSize: max(sign, 1), lines: 1)
    }

    /// The node's width on screen from which the one-line mark is shown as words.
    public static func widthOnScreenForText(mark: String) -> Double {
        Double(mark.count + 2) * minimumOnScreen * 0.6 + 8
    }
}
