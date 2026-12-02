import Foundation

/// Missing media for agents: `media.missing` (`GET /api/v1/projects/current/media/missing`) and
/// the `fileMissing` fields on listed canvas nodes and shots.
///
/// An agent must be able to tell "the original is gone but a thumbnail is left" from "nothing
/// is left": a picture of the second kind cannot be shown or rendered at all, and one of the
/// first kind only as its thumbnail. So every answer carries `state`:
/// `thumbnailOnly` or `gone`. A file that is there carries neither field.
public enum AgentMissingMedia {
    public static let thumbnailOnly = "thumbnailOnly"
    public static let gone = "gone"

    public static func state(_ availability: MediaAvailability) -> String {
        availability.thumbnail == nil ? gone : thumbnailOnly
    }

    /// The fields added to a listed node or shot: nothing for a file that is there (or about
    /// which nothing is known), else `fileMissing: true` and `state`.
    public static func fields(_ availability: MediaAvailability?) -> [String: JSONValue] {
        guard let availability else { return [:] }
        return ["fileMissing": true, "state": .string(state(availability))]
    }

    /// What `media.missing` answers, from the server's report of the open project.
    public static func report(_ report: ProjectMissingMedia) -> JSONValue {
        func optional(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        var files: [JSONValue] = report.files.map { file in
            .object([
                "assetId": .string(file.assetId), "nodeId": .null,
                "name": .string(file.name), "kind": .string(file.kind),
                "state": .string(state(file.availability)),
                "url": .string(file.url), "thumbnailUrl": optional(file.availability.thumbnail),
                "createdAt": optional(file.createdAt), "prompt": optional(file.prompt),
                "usedIn": .object([
                    "canvasNodes": .array(file.usedIn.canvasNodes.map(JSONValue.string)),
                    "takes": .array(file.usedIn.takes.map { take in
                        .object(["takeId": .string(take.takeId), "shotId": .string(take.shotId), "shotName": .string(take.shotName),
                                 "sceneName": optional(take.sceneName), "selected": .bool(take.selected)])
                    }),
                    "timelineClips": .array(file.usedIn.timelineClips.map { clip in
                        .object(["clipId": .string(clip.clipId), "shotId": .string(clip.shotId), "shotName": .string(clip.shotName)])
                    }),
                ]),
            ])
        }
        // Canvas nodes whose own file is missing without being an asset of the project.
        files += (report.canvasFiles ?? []).map { file in
            .object([
                "assetId": .null, "nodeId": .string(file.nodeId),
                "name": optional(file.name), "kind": .string(file.kind),
                "state": .string(state(file.availability)),
                "url": .string(file.url), "thumbnailUrl": optional(file.availability.thumbnail),
                "createdAt": optional(file.createdAt), "prompt": optional(file.prompt),
                "usedIn": .object(["canvasNodes": .array([.string(file.nodeId)]), "takes": .array([]), "timelineClips": .array([])]),
            ])
        }
        let states = report.files.map { state($0.availability) } + (report.canvasFiles ?? []).map { state($0.availability) }
        return .object([
            "missing": .number(Double(states.count)),
            "thumbnailOnly": .number(Double(states.filter { $0 == thumbnailOnly }.count)),
            "gone": .number(Double(states.filter { $0 == gone }.count)),
            "checkedAt": optional(report.checkedAt),
            "files": .array(files),
        ])
    }

    /// `media.missing` against a server that has no such check (older than this app).
    public static let unsupported = AgentAPIError(.notAvailable,
        "The server cannot say which files are missing (it is older than this version of Flimmer).")
}

public extension MissingMediaIndex {
    /// What a shot shows that is missing: of its shown takes (the shot's own and each clip's),
    /// `.missing` if any has nothing left, else the first that has only its thumbnail. Nil
    /// when everything it shows is there.
    func availability(ofShot shot: Shot) -> MediaAvailability? {
        let shown = [shot.selectedTake].compactMap { $0 } + (shot.clips ?? []).compactMap { Take.shown(among: $0.takes ?? []) }
        let states = shown.compactMap { take in availability(of: take.asset) ?? file(assetId: take.assetId)?.availability }
        return states.first { $0 == .missing } ?? states.first
    }
}
