import Foundation

/// The server takes a picture, video or sound reference only when it is one of its own uploads
/// (videoproducer `server/src/lib/own-media.ts`, 2026-11-16). Anything else (an address on
/// another host, a path outside its uploads) gets `400` with `code: "media_reference_refused"`
/// before anything is sent to a provider or paid for. Flimmer only ever sends its server's own
/// media addresses, so a user meets this for a picture that was never stored on the server:
/// a canvas node from an old import that still points at another site, for example.
public enum MediaReferenceText {
    public static let serverCode = "media_reference_refused"
    public static var refused: String { L("mediaReference.refused") }
}
