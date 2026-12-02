import Foundation

/// WHAT THE KEY BOX SAYS ABOUT HOW THE SERVER KEEPS THE WORKSPACE'S KEYS.
///
/// A server encrypts the keys workspaces store when it has `SETTINGS_ENCRYPTION_KEY`
/// (videoproducer `docs/SECRETS.md`). Without it they are in plain text in its database, and
/// the workspace's owner and administrators are told, where the keys are entered, as a
/// WARNING, with how it is put right. A stored key the server can no longer read (its
/// encryption key was changed) is an ERROR on that provider's row: the calls that need it are
/// refused (`secret_unreadable`), never run on another key.
///
/// The server sends `keyStorage` only to an owner or administrator, so nobody else is shown
/// any of this; a server from before the encryption sends none, and nothing is said.
public enum KeyStorageNotice {
    /// The warning for the whole box, or nil: the keys are not encrypted at all, or some
    /// stored keys are still in plain text (the server got its key later and the keys have
    /// not been sealed yet).
    public static func warning(_ storage: WorkspaceSettings.KeyStorage?) -> String? {
        guard let storage else { return nil }
        if !storage.encrypted { return L("keyStorage.unencrypted") }
        return storage.plaintext.isEmpty ? nil : L("keyStorage.someUnencrypted", count: storage.plaintext.count)
    }

    /// The error on a provider's row, or nil: the server cannot read that provider's stored key.
    public static func problem(for provider: APIProvider, _ storage: WorkspaceSettings.KeyStorage?) -> String? {
        storage?.unreadable.first { $0.row == "api_key:\(provider.rawValue)" }.flatMap { problem(reason: $0.reason) }
    }

    /// The error for a reason the server gives (`wrong_key`, `no_key`); nil for anything else.
    public static func problem(reason: String?) -> String? {
        switch reason {
        case "wrong_key": L("keyStorage.unreadable.wrongKey")
        case "no_key": L("keyStorage.unreadable.noKey")
        default: nil
        }
    }
}
