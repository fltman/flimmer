import Foundation

// MARK: - Did an upload that was cut off arrive?

/// What the server says about a working copy whose upload was started and never recorded as
/// finished (`LinkedEditRecord.pendingUpload`): Flimmer quit or crashed while it ran, or it
/// ended in an error after the server may already have taken the file.
///
/// **How it is asked.** The server keeps no hash of what it stores, so the comparison is made
/// here: the few things on the server that the upload could have become are downloaded (free
/// media requests) and compared with the working copy by size and SHA-256.
///  - Sound: the takes of the clip (`sourceTrackId`), from the project's audio list.
///  - A picture: what the canvas node shows now, then the newest versions of the original
///    asset that the same app made (`metadata.editedIn`).
///
/// **What it can tell.** A WAV take, and a PNG or JPEG picture, are stored as they were sent,
/// so a match is exact, and no match among candidates that were all read means it did not
/// arrive. **What it cannot.** A take the server converted (AIFF and FLAC become WAV there)
/// cannot be compared by content: a take of the clip made since the upload started is then
/// reported as possibly it, by name. A picture whose file reached the server without its
/// version being recorded is not found (the upload sits in the library, used by nothing):
/// fetching the edit in uploads it once more and records the version once.
public enum LinkedEditArrival: Sendable, Equatable {
    /// The server has nothing the upload could be.
    case notArrived
    /// The content is on the server and in place: there is nothing left to bring back.
    case arrived
    /// The content is on the server, but the save was never finished.
    case arrivedUnfinished(Found)
    /// Something that may be it is there and cannot be compared by content: their names.
    case possibly([String])

    public enum Found: Sendable, Equatable {
        /// The take is uploaded but not in place (not at the clip's place, or the original still sounds).
        case take(AudioTrack)
        /// The version is recorded, but the canvas node does not show it.
        case version(AssetVersion)
    }

    /// The bytes behind a server media path (`/uploads/…`).
    public typealias Fetch = @Sendable (String) async throws -> Data

    /// How long before the upload started a take may have been made and still be it (the
    /// server's clock and this Mac's need not agree).
    static let clockSlack: TimeInterval = 600
    /// How many of the newest versions from the same app are compared.
    static let versionsCompared = 3

    private static func matches(_ data: Data, _ wanted: FileFingerprint) -> Bool {
        data.count == wanted.size && FileFingerprint.sha256(of: data) == wanted.sha256
    }

    /// Sound: `tracks` is the project's audio list as the server has it now.
    public static func audio(_ edit: UnreturnedEdit, tracks: [AudioTrack], fetch: Fetch) async -> LinkedEditArrival {
        guard let clipId = edit.record.clipId, let wanted = edit.record.pendingUpload else { return .notArrived }
        let takes = tracks.filter { $0.sourceTrackId == clipId }
        guard !takes.isEmpty else { return .notArrived }
        let original = tracks.first { $0.id == clipId }
        var unread: [AudioTrack] = []
        for take in takes {
            guard let data = try? await fetch(take.url) else { unread.append(take); continue }
            guard matches(data, wanted) else { continue }
            let inPlace = original.map { ($0.volume ?? 1) == 0 && abs($0.timelineOffset - take.timelineOffset) < 0.001 } ?? true
            return inPlace ? .arrived : .arrivedUnfinished(.take(take))
        }
        // The server keeps a WAV as it came, so one that was read and differs is not it.
        // Anything else was converted there and cannot be told apart by content.
        let comparable = edit.file.pathExtension.lowercased() == "wav"
        let since = (edit.record.pendingUploadAt ?? edit.record.startedAt).addingTimeInterval(-clockSlack)
        let maybe = (comparable ? unread : takes).filter { take in
            guard let made = take.createdAt.flatMap(Self.date) else { return true }
            return made >= since
        }
        return maybe.isEmpty ? .notArrived : .possibly(maybe.map { $0.originalName.isEmpty ? $0.filename : $0.originalName })
    }

    /// A picture: `nodeURL` is what the canvas node shows now (nil: the node is gone),
    /// `versions` the original asset's versions (empty without an asset).
    public static func image(_ edit: UnreturnedEdit, nodeURL: String?, versions: [AssetVersion], fetch: Fetch) async -> LinkedEditArrival {
        guard let wanted = edit.record.pendingUpload else { return .notArrived }
        if let nodeURL, !nodeURL.hasPrefix("data:"), let data = try? await fetch(nodeURL), matches(data, wanted) { return .arrived }
        let editor = edit.record.editor.rawValue
        let candidates = versions.filter { $0.metadata?["editedIn"]?.stringValue == editor }
            .sorted { $0.version > $1.version }.prefix(versionsCompared)
        var unread: [AssetVersion] = []
        for version in candidates {
            guard let data = try? await fetch(version.url) else { unread.append(version); continue }
            if matches(data, wanted) { return version.url == nodeURL ? .arrived : .arrivedUnfinished(.version(version)) }
        }
        return unread.isEmpty ? .notArrived : .possibly(unread.map { "version \($0.version)" })
    }

    /// Asks the server about one edit. Throws when the server cannot be asked.
    public static func check(_ edit: UnreturnedEdit, api: APIClient, nodeURL: String?, fetch: Fetch? = nil) async throws -> LinkedEditArrival {
        let fetch = fetch ?? { path in try await api.mediaBytes(path) }
        switch edit.record.kind {
        case .audio:
            return await audio(edit, tracks: try await api.audioTracks(projectId: edit.record.projectId), fetch: fetch)
        case .image:
            let versions = try await edit.record.assetId.asyncMap { try await api.assetVersions(assetId: $0) } ?? []
            return await image(edit, nodeURL: nodeURL, versions: versions, fetch: fetch)
        }
    }

    /// Settles the edits whose upload was cut off, before they are listed:
    ///  - the server has it, in place: the record takes the upload and the copy goes, as it
    ///    would have when the upload ended (unless the file has been saved again since);
    ///  - the server does not have it: an ordinary unreturned edit from now on;
    ///  - the server has it unfinished, may have it, or could not be asked: listed with that
    ///    said (`UnreturnedEdit.doubt`), and never uploaded blindly.
    /// Edits that are not in doubt pass through untouched, and nothing is asked for them.
    public static func settle(_ edits: [UnreturnedEdit], isolation: isolated (any Actor)? = #isolation,
                              check: (UnreturnedEdit) async throws -> LinkedEditArrival) async -> [UnreturnedEdit] {
        var listed: [UnreturnedEdit] = []
        for var edit in edits {
            guard edit.uploadInDoubt, let pending = edit.record.pendingUpload else { listed.append(edit); continue }
            guard let answer = try? await check(edit) else {
                edit.doubt = .unchecked
                listed.append(edit)
                continue
            }
            switch answer {
            case .arrived:
                LinkedEditStore.markUploaded(workingCopy: edit.file, content: pending)
                // Kept only if it was saved again while the server was asked.
                if LinkedEditStore.finish(workingCopy: edit.file) {
                    edit.uploadInDoubt = false
                    edit.doubt = nil
                    edit.record.lastUpload = pending
                    edit.record.pendingUpload = nil
                    listed.append(edit)
                }
            case .notArrived:
                LinkedEditStore.clearPendingUpload(workingCopy: edit.file)
                edit.uploadInDoubt = false
                edit.doubt = nil
                edit.record.pendingUpload = nil
                edit.record.pendingUploadAt = nil
                listed.append(edit)
            case .arrivedUnfinished(let found):
                edit.doubt = .unfinished(found)
                listed.append(edit)
            case .possibly(let names):
                edit.doubt = .possibly(names)
                listed.append(edit)
            }
        }
        return listed
    }

    static func date(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let self else { return nil }
        return try await transform(self)
    }
}

public extension APIClient {
    /// The bytes behind a media path on the server (`/uploads/…`) or a full URL: a free request.
    func mediaBytes(_ path: String, session: URLSession = SecretSession.media) async throws -> Data {
        guard let url = resolveMediaURL(path) else { throw APIError.decoding(L("linkedEdit.invalidAddress")) }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: mediaRequest(for: url)) } catch { throw APIError.transport(error.localizedDescription) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw APIError.server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }
        return data
    }
}
