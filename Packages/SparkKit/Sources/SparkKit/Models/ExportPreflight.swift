import Foundation
import Observation

// EVERY EXPORT SAYS HOW MANY FILES ARE MISSING BEFORE IT IS MADE.
//
// A project whose server has lost originals could be exported, rendered or shared without a
// word: the package lacked files, the film had black shots, the share page showed broken
// pictures. Now every export asks the server's one pre-flight first
// (`GET /api/projects/:id/export/preflight`, videoproducer services/export-preflight.ts) and,
// when something is missing, asks the user ONE question, the same for all of them
// (`ExportPreflightModel`): how many files, which shots in which scenes, what it means for
// this kind of export, and the choice to go on or not. What is produced then says the same in
// its own manifest or on its first page (the server's side).
//
// A server that has no pre-flight (an older one), or a pre-flight that fails, is "nothing
// known": the export goes on as before. Unknown is never "missing".

/// The server's answer.
public struct ExportPreflight: Decodable, Sendable, Hashable {
    public struct Shot: Decodable, Sendable, Hashable, Identifiable {
        public var shotId: String
        public var shotName: String
        public var sceneId: String?
        public var sceneName: String
        /// `thumbnailOnly`: the original is gone, its thumbnail is left; `gone`: nothing is.
        public var state: String
        public var id: String { shotId }
        public var isGone: Bool { state != "thumbnailOnly" }

        public init(shotId: String, shotName: String, sceneId: String? = nil, sceneName: String, state: String) {
            self.shotId = shotId; self.shotName = shotName; self.sceneId = sceneId; self.sceneName = sceneName; self.state = state
        }
    }
    public struct Scene: Decodable, Sendable, Hashable {
        public var sceneId: String
        public var sceneName: String
        public var shots: Int
    }
    public var projectId: String?
    /// Distinct files the export would use that are not on the server.
    public var missing: Int
    public var withThumbnail: Int?
    public var shotsTotal: Int?
    public var shots: [Shot]
    public var scenes: [Scene]?

    public init(projectId: String? = nil, missing: Int, withThumbnail: Int? = nil, shotsTotal: Int? = nil, shots: [Shot], scenes: [Scene]? = nil) {
        self.projectId = projectId; self.missing = missing; self.withThumbnail = withThumbnail
        self.shotsTotal = shotsTotal; self.shots = shots; self.scenes = scenes
    }
}

/// What is being made: decides the words (what the missing files mean for it).
public enum ExportKind: String, Sendable, CaseIterable {
    case finalCutPackage, timelineFile, storyboardPDF, shareLink, batchExport, animatic

    /// "Final Cut-paketet", "exporten"…
    public var noun: String {
        switch self {
        case .finalCutPackage: L("exportPreflight.noun.finalCutPackage")
        case .timelineFile, .batchExport: L("exportPreflight.noun.export")
        case .storyboardPDF: L("exportPreflight.noun.storyboardPDF")
        case .shareLink: L("exportPreflight.noun.shareLink")
        case .animatic: L("exportPreflight.noun.animatic")
        }
    }

    /// What the missing files mean in the result.
    public var consequence: String {
        switch self {
        case .finalCutPackage: L("exportPreflight.consequence.finalCutPackage")
        case .timelineFile: L("exportPreflight.consequence.timelineFile")
        case .storyboardPDF: L("exportPreflight.consequence.storyboardPDF")
        // (A share link says it with its numbers: `ExportPreflightQuestion.shareConsequence`.)
        case .shareLink: L("exportPreflight.consequence.shareLink")
        case .batchExport: L("exportPreflight.consequence.batchExport")
        case .animatic: L("exportPreflight.consequence.animatic")
        }
    }

    /// The button that goes on.
    public var continueTitle: String {
        switch self {
        case .shareLink: L("exportPreflight.continue.shareLink")
        case .animatic: L("exportPreflight.continue.animatic")
        default: L("exportPreflight.continue.export")
        }
    }
}

/// The one question, for every kind of export.
public struct ExportPreflightQuestion: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var kind: ExportKind
    /// Which view asked (the question is shown over that view: a sheet asks over itself).
    public var host: String
    public var preflight: ExportPreflight

    public init(id: UUID = UUID(), kind: ExportKind, host: String, preflight: ExportPreflight) {
        self.id = id; self.kind = kind; self.host = host; self.preflight = preflight
    }

    public static var cancelTitle: String { L("common.cancel") }

    /// "3 filer saknas i exporten"
    public var headline: String {
        let n = preflight.missing
        switch kind {
        case .finalCutPackage: return L("exportPreflight.headline.finalCutPackage", count: n)
        case .timelineFile, .batchExport: return L("exportPreflight.headline.export", count: n)
        case .storyboardPDF: return L("exportPreflight.headline.storyboardPDF", count: n)
        case .shareLink: return L("exportPreflight.headline.shareLink", count: n)
        case .animatic: return L("exportPreflight.headline.animatic", count: n)
        }
    }

    /// How many shots, what it means, and what can be done.
    public var message: String {
        let shots = preflight.shots.count
        let scenes = Set(preflight.shots.map(\.sceneName)).count
        // Whole sentences, one after the other.
        return [L("exportPreflight.affected", count: shots, ProjectTrash.scenes(scenes)),
                kind == .shareLink ? shareConsequence : kind.consequence, MediaAvailability.whatToDo].joined(separator: " ")
    }

    /// What the one who opens a share link sees, with the numbers. The page shows one picture
    /// per shot: where the thumbnail is left it is shown as it is (in low resolution, with no
    /// mark on the page), and where nothing is left the page says that the file is gone.
    public var shareConsequence: String {
        let unshowable = preflight.shots.filter(\.isGone).count
        let thumbnails = preflight.shots.count - unshowable
        var parts: [String] = []
        if thumbnails > 0 { parts.append(L("exportPreflight.share.thumbnails", count: thumbnails)) }
        if unshowable > 0 { parts.append(L("exportPreflight.share.unshowable", count: unshowable)) }
        return parts.joined(separator: " ")
    }

    /// The affected shots, scene by scene in timeline order: "Scen 1: 1B (filen saknas helt), 1C (miniatyren finns kvar)".
    public var sceneLines: [String] {
        var order: [String] = []
        var byScene: [String: [String]] = [:]
        for shot in preflight.shots {
            if byScene[shot.sceneName] == nil { order.append(shot.sceneName) }
            byScene[shot.sceneName, default: []].append(shot.isGone ? L("exportPreflight.shot.gone", shot.shotName) : L("exportPreflight.shot.thumbnailLeft", shot.shotName))
        }
        return order.map { "\($0.isEmpty ? L("exportPreflight.noScene") : $0): \(byScene[$0]!.joined(separator: ", "))" }
    }

    /// Everything, for VoiceOver and for copying.
    public var spoken: String { ([headline, message] + sceneLines).joined(separator: "\n") }
}

/// The one view model: asks the pre-flight, and if something is missing puts the question
/// and waits for the answer. `confirm` returns true when the export should go on.
@MainActor
@Observable
public final class ExportPreflightModel {
    public private(set) var question: ExportPreflightQuestion?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?

    public init() {}

    /// True: go on (nothing is missing, nothing is known, or the user chose to). False: the
    /// user cancelled. `load` is the server's pre-flight; nil or a failure is "nothing known".
    public func confirm(_ kind: ExportKind, host: String, load: () async throws -> ExportPreflight?) async -> Bool {
        guard let preflight = try? await load(), preflight.missing > 0, !preflight.shots.isEmpty else { return true }
        // A question that is still up is answered "no": one question at a time.
        answer(false)
        return await withCheckedContinuation { continuation in
            waiting = continuation
            question = ExportPreflightQuestion(kind: kind, host: host, preflight: preflight)
        }
    }

    /// The user's choice (or the question going away: that is "no").
    public func answer(_ goOn: Bool) {
        question = nil
        let continuation = waiting
        waiting = nil
        continuation?.resume(returning: goOn)
    }
}

public extension APIClient {
    /// What an export of these scenes would be missing; nil from a server without the
    /// pre-flight (404), so that an older server leaves everything as it was.
    func exportPreflight(projectId: String, sceneIds: [String]? = nil, storyId: String? = nil) async throws -> ExportPreflight? {
        var query: [String: String] = [:]
        if let sceneIds, !sceneIds.isEmpty { query["sceneIds"] = sceneIds.joined(separator: ",") }
        if let storyId { query["storyId"] = storyId }
        do {
            return try await get("/api/projects/\(projectId)/export/preflight", query: query)
        } catch APIError.server(status: 404, _, _) {
            return nil
        }
    }
}
