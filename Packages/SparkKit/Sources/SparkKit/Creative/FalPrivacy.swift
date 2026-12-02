import Foundation

// What Flimmer tells the user about fal.ai before their material goes there, and the two
// things the server lets the app choose for lip sync: the model and how the uploads are kept.
//
// Every sentence here says what the server's code does (videoproducer: `lib/fal-lifecycle.ts`,
// `services/fal-storage.ts`, `services/fal-lipsync.ts`, `docs/STANDALONE.md` "fal: what is
// sent, kept and removed") or what fal's own documentation says (read 2026-11-16). Nothing
// about fal is promised beyond that: whether fal honours the expiry and the private mode can
// only be seen in a paid run (docs/RELEASE.md).

/// The lip-sync models the server runs (the register's, `lib/lipsync-models.ts`). It refuses
/// any other with `400 unknown_lipsync_model`, so the app offers exactly these.
public enum LipsyncModels {
    public static let all = ["fal-ai/sync-lipsync", "fal-ai/sync-lipsync/v2", "fal-ai/latentsync"]

    public static func isKnown(_ id: String) -> Bool { all.contains(id) }

    /// Shown when the workspace's stored model is not one the server runs (chosen before the
    /// list was limited, or typed by hand).
    public static func unsupported(_ id: String) -> String {
        L("fal.lipsync.unsupported", id)
    }
}

/// How lip sync uploads the video and the sound to fal's storage (`falUploadAccess` in the
/// workspace settings). The server's default is `restricted`.
public enum FalUploadAccess: String, Sendable, CaseIterable, Identifiable, Codable {
    /// Only the fal account that uploaded a file can read it.
    case restricted
    /// Anyone who has a file's address can read it until it is removed.
    case publicExpiring = "public_expiring"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .restricted: L("fal.access.restricted")
        case .publicExpiring: L("fal.access.publicExpiring")
        }
    }
}

public extension WorkspaceSettings {
    /// The workspace's mode, or nil when the server does not say (a server from before
    /// 2026-11-16, which uploads lip-sync files publicly, with no expiry, and never removes them).
    var uploadAccess: FalUploadAccess? { falUploadAccess.flatMap(FalUploadAccess.init(rawValue:)) }
}

/// The words about fal.ai.
public enum FalPrivacyText {
    public static let termsURL = URL(string: "https://fal.ai/legal/terms-of-service")!
    public static let privacyURL = URL(string: "https://fal.ai/legal/privacy-policy")!
    public static let termsLinkTitle = "fal.ai:s villkor"
    public static let privacyLinkTitle = "fal.ai:s integritetspolicy"

    /// At fal's key field (the app's own keys and the workspace's key tab).
    public static var keyNote: String { L("fal.keyNote.lipsync") }

    /// VoiceOver reads the note as one piece, and is told what it is about.
    public static var keyNoteAccessibilityLabel: String { L("fal.keyNote.spoken", keyNote) }

    /// In the workspace's key tab when the server is older than the fix: none of `keyNote` holds.
    public static var oldServerNote: String { L("fal.oldServer.lipsync") }

    /// Under the picker for the upload mode.
    public static var accessFooter: String { L("fal.accessFooter") }

    /// Lip sync on a server that does not say how it uploads: it would upload publicly for good.
    public static var lipsyncNeedsNewerServer: String { L("fal.lipsync.needsNewerServer") }

    /// What the paid dialog for lip sync says about where the video and the sound go.
    public static func lipsyncNotice(_ access: FalUploadAccess) -> String {
        switch access {
        case .restricted: L("fal.lipsync.notice.restricted")
        case .publicExpiring: L("fal.lipsync.notice.publicExpiring")
        }
    }
}
