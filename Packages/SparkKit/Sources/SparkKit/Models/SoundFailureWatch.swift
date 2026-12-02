import AVFoundation
import Foundation

public extension SoundPlaybackFailure {
    /// Why a sound that was started did not come: asks the server whether the file is there
    /// at all (HEAD, built by `api.mediaRequest`, so that it carries the session to a Flimmer
    /// server and the secret to the local helper, as the player's own request did: block F; on
    /// the media session, which shares the cookies and never follows a redirect off the server
    /// with a secret; a file address is looked up on disk), and gives the words. A missing file
    /// (404) gets the same words as a missing film; anything else the player's own `reason`.
    ///
    /// A 404 may also be the user's access to the project (block 403→404: `/uploads` answers a
    /// file of a project the user was taken out of as one that is not there). With `access` (the
    /// window's `ProjectAccess`) it is asked first: when the project is gone too, nil, nothing is
    /// said about the sound (the project closes with its notice), never "Ljudfilen saknas".
    @MainActor
    static func explain(url: URL, reason: String?, api: APIClient?, access: ProjectAccess? = nil,
                        session: URLSession = SecretSession.media) async -> String? {
        if url.isFileURL {
            return message(httpStatus: nil, fileExists: FileManager.default.fileExists(atPath: url.path), reason: reason)
        }
        var request = api?.mediaRequest(for: url) ?? URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let status = ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode
        if status == 404, let access, await access.report(.mediaNotFound) { return nil }
        return message(httpStatus: status, reason: reason)
    }
}

/// Watches a player item that was just started and says, once, why it did not play: when the
/// item fails, `SoundPlaybackFailure.explain` asks the server and `onFailure` gets the words.
/// A canvas sound node names its TRACK, not a file, so the project's list of missing files
/// does not know it; this is how a sound whose file is gone still says so.
@MainActor
public final class SoundFailureWatch {
    private var observation: NSKeyValueObservation?
    private var cancelled = false

    /// `api`: the client whose server the sound is on (its `mediaRequest` carries the session).
    /// `access`: the window's `ProjectAccess` (a 404 may be the project's, block 403→404).
    public init(item: AVPlayerItem, url: URL, api: APIClient?, access: ProjectAccess? = nil, session: URLSession = SecretSession.media,
                onFailure: @escaping @MainActor (String) -> Void) {
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let reason = item.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, !self.cancelled else { return }
                // Once: the item stays failed, and nothing more is to be said about it.
                self.observation?.invalidate()
                self.observation = nil
                let message = await SoundPlaybackFailure.explain(url: url, reason: reason, api: api, access: access, session: session)
                guard !self.cancelled, let message else { return }
                onFailure(message)
            }
        }
    }

    /// The sound was stopped: nothing is said about it after this.
    public func cancel() {
        cancelled = true
        observation?.invalidate()
        observation = nil
    }
}
