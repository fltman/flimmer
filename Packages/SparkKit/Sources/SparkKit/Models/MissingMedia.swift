import Foundation

// MEDIA THE SERVER NO LONGER HAS.
//
// The owner's server lost 984 originals while their thumbnails remained. The app showed a grey
// box for each and played black, with no message. Standalone mode has had a check for missing
// files since its backups (`LocalMissingMedia`); this is what the app knows against a server:
//
//  - the asset answers carry `fileMissing: true` where the server knows (`Asset.availability`),
//  - `GET /api/projects/:id/media/missing` lists a project's missing originals with where each
//    is used (`ProjectMissingMedia`, read once when a project opens: `MissingMediaIndex`),
//  - the project list carries `missingMediaCount`.
//
// What is shown: where the original is missing and a thumbnail exists, the thumbnail with the
// mark "Originalet finns inte kvar"; where nothing exists, a placeholder that says "Filen finns
// inte kvar på servern". A player says so instead of playing black, and a render or an export
// says which shots are affected before it starts. A server that says nothing (an older one)
// leaves everything as it was: unknown is never "missing".

/// Whether a picture's or a film's file can be shown and played.
public enum MediaAvailability: Sendable, Hashable {
    /// The original is gone, the thumbnail is there (its address): show it, marked.
    case originalMissing(thumbnail: String)
    /// Neither the original nor a thumbnail: a labelled placeholder.
    case missing

    /// The mark on a thumbnail whose original is gone.
    public static var originalGone: String { L("media.originalGone") }
    /// The placeholder's text when nothing is left.
    public static var fileGone: String { L("media.fileGone") }
    /// What the user can do about it. Nothing can be fetched back.
    public static var whatToDo: String { L("media.whatToDo") }

    /// The short text shown on the thing itself.
    public var mark: String {
        switch self {
        case .originalMissing: Self.originalGone
        case .missing: Self.fileGone
        }
    }

    /// The thumbnail to show in the original's place, if there is one.
    public var thumbnail: String? {
        if case .originalMissing(let thumbnail) = self { return thumbnail }
        return nil
    }

    /// For VoiceOver, after the thing's own name: the same words as the mark.
    public var spoken: String {
        switch self {
        case .originalMissing: L("media.spoken.originalMissing")
        case .missing: L("media.spoken.missing")
        }
    }

    /// What the missing file is, for the message: a film and a sound cannot be played.
    public enum Shown: Sendable, Equatable {
        case picture, film, sound
    }

    /// In place of a player or a full-size picture (the lightbox, the timeline preview).
    public func message(isVideo: Bool) -> String { message(for: isVideo ? .film : .picture) }

    /// The same message for a picture, a film and a sound: what is gone, that it cannot be
    /// played (a film, a sound), and what the user can do. A sound has no thumbnail to show,
    /// so nothing is said about one.
    public func message(for shown: Shown) -> String {
        switch (self, shown) {
        case (.originalMissing, .picture): L("media.message.originalMissing.picture")
        case (.originalMissing, .film): L("media.message.originalMissing.film")
        case (.originalMissing, .sound): L("media.message.originalMissing.sound")
        case (.missing, .picture): L("media.message.missing.picture")
        case (.missing, .film): L("media.message.missing.film")
        case (.missing, .sound): L("media.message.missing.sound")
        }
    }

    /// From the fields an asset answer carries.
    public init?(fileMissing: Bool?, thumbnailMissing: Bool?, thumbnailUrl: String?) {
        guard fileMissing == true else { return nil }
        if thumbnailMissing != true, let thumbnailUrl, !thumbnailUrl.isEmpty { self = .originalMissing(thumbnail: thumbnailUrl) } else { self = .missing }
    }
}

/// Why a sound that was started did not play. A sound node on the canvas names its track, not a
/// file, so the project's report of missing files does not know it: the player finds out when
/// the file does not come. Then the server's answer decides the words: a file that is not
/// there (404, or no file on this Mac) gets the same message as a missing film.
public enum SoundPlaybackFailure {
    public static func message(httpStatus: Int?, fileExists: Bool? = nil, reason: String?) -> String {
        if httpStatus == 404 || fileExists == false { return MediaAvailability.missing.message(for: .sound) }
        let why = (reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return why.isEmpty ? L("sound.notPlayed") : L("sound.notPlayed.reason", why)
    }
}

public extension Asset {
    /// Nil when the file is there, or when the server did not say.
    var availability: MediaAvailability? {
        MediaAvailability(fileMissing: fileMissing, thumbnailMissing: thumbnailMissing, thumbnailUrl: thumbnailUrl == url ? nil : thumbnailUrl)
    }
}

/// One missing original of a project, as the server reports it.
public struct MissingMediaFile: Decodable, Sendable, Hashable, Identifiable {
    public struct TakeUse: Decodable, Sendable, Hashable {
        public var takeId: String
        public var shotId: String
        public var shotName: String
        public var selected: Bool
        public var sceneName: String?
        public init(takeId: String, shotId: String, shotName: String, selected: Bool, sceneName: String? = nil) {
            self.takeId = takeId; self.shotId = shotId; self.shotName = shotName; self.selected = selected; self.sceneName = sceneName
        }
    }
    public struct ClipUse: Decodable, Sendable, Hashable {
        public var clipId: String
        public var shotId: String
        public var shotName: String
        public var sceneName: String?
        public init(clipId: String, shotId: String, shotName: String, sceneName: String? = nil) {
            self.clipId = clipId; self.shotId = shotId; self.shotName = shotName; self.sceneName = sceneName
        }
    }
    /// A canvas node that shows the file, with what tells it apart (a newer server sends it).
    public struct NodeUse: Decodable, Sendable, Hashable {
        public var nodeId: String
        public var label: String?
        public var prompt: String?
        public var sceneName: String?
        public init(nodeId: String, label: String? = nil, prompt: String? = nil, sceneName: String? = nil) {
            self.nodeId = nodeId; self.label = label; self.prompt = prompt; self.sceneName = sceneName
        }
    }
    public struct Use: Decodable, Sendable, Hashable {
        public var canvasNodes: [String]
        public var takes: [TakeUse]
        public var timelineClips: [ClipUse]
        public var nodes: [NodeUse]?
        public init(canvasNodes: [String] = [], takes: [TakeUse] = [], timelineClips: [ClipUse] = [], nodes: [NodeUse]? = nil) {
            self.canvasNodes = canvasNodes
            self.takes = takes
            self.timelineClips = timelineClips
            self.nodes = nodes
        }
    }
    public var assetId: String
    public var name: String
    /// image, video, reference…
    public var kind: String
    /// The original's stored address, the path only (`/uploads/…`).
    public var url: String
    public var thumbnailUrl: String?
    public var hasThumbnail: Bool
    public var usedIn: Use
    /// When the asset was made (ISO 8601) and the start of its prompt; nil from an older server.
    public var createdAt: String?
    public var prompt: String?
    public var id: String { assetId }

    public init(assetId: String, name: String, kind: String, url: String, thumbnailUrl: String? = nil, hasThumbnail: Bool = false, usedIn: Use = Use(),
                createdAt: String? = nil, prompt: String? = nil) {
        self.createdAt = createdAt
        self.prompt = prompt
        self.assetId = assetId
        self.name = name
        self.kind = kind
        self.url = url
        self.thumbnailUrl = thumbnailUrl
        self.hasThumbnail = hasThumbnail
        self.usedIn = usedIn
    }

    public var availability: MediaAvailability {
        if hasThumbnail, let thumbnailUrl, !thumbnailUrl.isEmpty { return .originalMissing(thumbnail: thumbnailUrl) }
        return .missing
    }

    /// "Används: 1 nod på canvasen, 2 takes (1A, 2B), 1 klipp på tidslinjen" or "Används inte i projektet".
    public var usedText: String {
        var parts: [String] = []
        if !usedIn.canvasNodes.isEmpty { parts.append(L("media.used.nodes", count: usedIn.canvasNodes.count)) }
        if !usedIn.takes.isEmpty {
            var seen = Set<String>()
            let shots = usedIn.takes.map(\.shotName).filter { seen.insert($0).inserted }
            parts.append(L("media.used.takes", count: usedIn.takes.count, shots.joined(separator: ", ")))
        }
        if !usedIn.timelineClips.isEmpty { parts.append(L("media.used.clips", count: usedIn.timelineClips.count)) }
        // A list of counted things, in the order of the project: a comma between them in both languages.
        return parts.isEmpty ? L("media.used.none") : L("media.used.list", parts.joined(separator: ", "))
    }

    /// One line of the list: the name, what is left, and where it is used.
    public var line: String {
        hasThumbnail ? L("media.line.thumbnailLeft", name, usedText) : L("media.line.nothingLeft", name, usedText)
    }
}

/// A canvas node whose own file is missing and is no missing asset of the project: a film or a
/// picture generated straight onto the canvas, a sound, a 3D model, a library asset's file.
public struct MissingCanvasFile: Decodable, Sendable, Hashable, Identifiable {
    public var nodeId: String
    /// image, video, audio or model.
    public var kind: String
    public var name: String?
    public var prompt: String?
    public var url: String
    public var thumbnailUrl: String?
    public var hasThumbnail: Bool
    public var sceneName: String?
    public var createdAt: String?
    public var id: String { nodeId }

    public init(nodeId: String, kind: String, name: String? = nil, prompt: String? = nil, url: String, thumbnailUrl: String? = nil,
                hasThumbnail: Bool = false, sceneName: String? = nil, createdAt: String? = nil) {
        self.nodeId = nodeId; self.kind = kind; self.name = name; self.prompt = prompt; self.url = url
        self.thumbnailUrl = thumbnailUrl; self.hasThumbnail = hasThumbnail; self.sceneName = sceneName; self.createdAt = createdAt
    }

    public var availability: MediaAvailability {
        if hasThumbnail, let thumbnailUrl, !thumbnailUrl.isEmpty { return .originalMissing(thumbnail: thumbnailUrl) }
        return .missing
    }
}

/// `GET /api/projects/:id/media/missing`.
public struct ProjectMissingMedia: Decodable, Sendable, Hashable {
    public var projectId: String?
    public var missing: Int
    public var withThumbnail: Int?
    public var files: [MissingMediaFile]
    /// Files of canvas nodes that are no asset of the project; nil from an older server.
    public var canvasFiles: [MissingCanvasFile]?
    public var checkedAt: String?

    /// Every missing file: the assets and the canvas nodes' own files.
    public var total: Int { files.count + (canvasFiles?.count ?? 0) }

    public init(projectId: String? = nil, files: [MissingMediaFile] = [], canvasFiles: [MissingCanvasFile]? = nil) {
        self.canvasFiles = canvasFiles
        self.projectId = projectId
        self.missing = files.count
        self.withThumbnail = files.filter(\.hasThumbnail).count
        self.files = files
    }
}

/// The words around the list (the project browser's mark and sheet, the export question).
public enum MissingMediaText {
    /// The mark on a project in the browser; nil when nothing is missing or nothing is known.
    public static func mark(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return L("media.missing.mark", count: count)
    }

    /// The mark, for VoiceOver.
    public static func spoken(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return L("media.missing.headline", count: count)
    }

    public static func headline(_ count: Int) -> String {
        L("media.missing.headline", count: count)
    }

    /// Under the headline in the sheet.
    /// A word joiner (U+2060) inside each quotation mark: ” is closing punctuation to the line
    /// breaker, which otherwise ends a line between the opening mark and the first word.
    public static var explanation: String { L("media.missing.explanation") }

    /// The whole list as text (selectable in the sheet, and what VoiceOver reads).
    public static func list(_ files: [MissingMediaFile]) -> String { files.map(\.line).joined(separator: "\n") }

    /// Before a render or an export starts: which shots it cannot show. Nil when none.
    public static func exportWarning(_ shots: [String]) -> String? {
        guard !shots.isEmpty else { return nil }
        let listed = shots.prefix(12).joined(separator: ", ")
        let names = shots.count > 12 ? L("media.export.more", listed, (shots.count - 12).formatted(.number.locale(Localization.locale))) : listed
        return shots.count == 1 ? L("media.export.warning.one", names) : L("media.export.warning.many", count: shots.count, names)
    }
}

/// A project's missing originals, for looking one up: by asset, by address, by canvas node.
public struct MissingMediaIndex: Sendable, Equatable {
    public private(set) var files: [MissingMediaFile] = []
    private var byAsset: [String: MissingMediaFile] = [:]
    private var byPath: [String: MissingMediaFile] = [:]
    private var byNode: [String: MissingMediaFile] = [:]
    /// Canvas nodes whose own file is missing without being a missing asset of the project.
    private var canvasFiles: [String: MissingCanvasFile] = [:]
    private var canvasByPath: [String: MissingCanvasFile] = [:]
    /// By the THUMBNAIL's address: a small panel often has only that (a shot's picture, a row).
    private var byThumbnailPath: [String: MediaAvailability] = [:]
    private var server: URL?
    /// True when the server has answered with a report (also an empty one): the count is known.
    public private(set) var wasRead = false
    /// Assets an earlier report of this project listed and a later one does not: their files
    /// are back (replaced, restored). An asset answer fetched before that still says
    /// `fileMissing`; the newer report is believed.
    public private(set) var returned: Set<String> = []

    public init() {}

    /// `server`: the address the app is connected to (for an old absolute address of a node).
    public init(_ report: ProjectMissingMedia?, server: URL?) {
        self.server = server
        wasRead = report != nil
        files = report?.files ?? []
        for file in files {
            byAsset[file.assetId] = file
            if let path = Self.ownPath(file.url, server: server) { byPath[path] = file }
            for node in file.usedIn.canvasNodes { byNode[node] = file }
            if let path = file.thumbnailUrl.flatMap({ Self.ownPath($0, server: server) }) { byThumbnailPath[path] = file.availability }
        }
        for file in report?.canvasFiles ?? [] {
            canvasFiles[file.nodeId] = file
            if let path = Self.ownPath(file.url, server: server) { canvasByPath[path] = file }
            if let path = file.thumbnailUrl.flatMap({ Self.ownPath($0, server: server) }), byThumbnailPath[path] == nil { byThumbnailPath[path] = file.availability }
        }
    }

    /// THE REPORT IS READ AGAIN WHILE THE PROJECT IS OPEN (`MissingMediaRefresh`): the new index,
    /// which remembers what came back since `old`. No answer (`report` nil: the request failed,
    /// or an older server) leaves `old` as it is: unknown is never "nothing is missing".
    public init(_ report: ProjectMissingMedia?, server: URL?, replacing old: MissingMediaIndex) {
        guard report != nil else { self = old; return }
        self.init(report, server: server)
        returned = old.returned.union(old.byAsset.keys).subtracting(byAsset.keys)
    }

    /// The number the project list shows for the project; nil when no report has been read
    /// (the list then keeps the number the server gave it).
    public var listCount: Int? { wasRead ? count : nil }

    public var isEmpty: Bool { files.isEmpty && canvasFiles.isEmpty }
    public var count: Int { files.count + canvasFiles.count }

    /// An own file's path without query or fragment, whatever form the address has; nil for
    /// an address that is not one of the server's own files.
    static func ownPath(_ address: String, server: URL?) -> String? {
        let kind = OwnMediaAddress.classify(address, server: server ?? URL(string: "http://localhost")!)
        guard case .own(let path) = kind else { return nil }
        let bare = path.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? path
        return bare.removingPercentEncoding ?? bare
    }

    public func file(assetId: String?) -> MissingMediaFile? { assetId.flatMap { byAsset[$0] } }

    /// By the file's address, in any form an own address is stored in.
    public func file(url: String?) -> MissingMediaFile? {
        guard !files.isEmpty, let url, let path = Self.ownPath(url, server: server) else { return nil }
        return byPath[path]
    }

    /// A canvas node: by its id (the server found it), its asset, or its address.
    public func availability(nodeId: String, assetId: String? = nil, url: String?) -> MediaAvailability? {
        guard !isEmpty else { return nil }
        if let found = (byNode[nodeId] ?? file(assetId: assetId) ?? file(url: url))?.availability { return found }
        // The node's own file, when it is no asset of the project (a generated film, a sound, a 3D model):
        // by the node's id, or by the address (a copy of the node shows the same file).
        if let own = canvasFiles[nodeId] { return own.availability }
        guard let url, let path = Self.ownPath(url, server: server) else { return nil }
        return canvasByPath[path]?.availability
    }

    /// What a small panel shows (a row's picture, a reference, a take in a picker): by the
    /// asset when the panel knows it, else by the address it shows, which may be the original's
    /// or the thumbnail's, in any form an own address is stored in. Nil: nothing is known to
    /// be missing (also for another host's file, and against a server that does not say).
    public func availability(assetId: String? = nil, url: String?) -> MediaAvailability? {
        guard !isEmpty else { return nil }
        if let found = (file(assetId: assetId) ?? file(url: url))?.availability { return found }
        guard let url, let path = Self.ownPath(url, server: server) else { return nil }
        return canvasByPath[path]?.availability ?? byThumbnailPath[path]
    }

    /// An asset: what the project's report says (it is the newer: read again while the project
    /// is open), else what the asset's own answer says, unless a report has since stopped
    /// listing it (the file is back).
    public func availability(of asset: Asset?) -> MediaAvailability? {
        guard let asset else { return nil }
        if let listed = (file(assetId: asset.id) ?? file(url: asset.url))?.availability { return listed }
        return returned.contains(asset.id) ? nil : asset.availability
    }

    /// The shots whose shown take is a file the server no longer has, in the order given.
    public func affectedShots(_ shots: [Shot]) -> [Shot] {
        shots.filter { shot in
            let shown = [shot.selectedTake].compactMap { $0 } + (shot.clips ?? []).compactMap { Take.shown(among: $0.takes ?? []) }
            return shown.contains { take in byAsset[take.assetId] != nil || (take.asset?.fileMissing == true && !returned.contains(take.assetId)) }
        }
    }
}

public extension APIClient {
    /// The project's missing originals; nil from a server that has no such check (404), so
    /// that an older server leaves everything as it was.
    func projectMissingMedia(_ projectId: String) async throws -> ProjectMissingMedia? {
        do {
            return try await get("/api/projects/\(projectId)/media/missing")
        } catch APIError.server(status: 404, _, _) {
            return nil
        }
    }
}
