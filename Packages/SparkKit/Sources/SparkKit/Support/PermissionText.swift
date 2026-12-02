import Foundation

/// The text for a refusal from the server (HTTP 403), by what the server said.
///
/// The server answers a viewer's write with `{"error":"Read-only access"}` (`services/access.ts`);
/// older servers say "Insufficient permissions". Admin-only settings and missing memberships
/// have their own wording.
public enum PermissionText {
    /// A write by someone who may only read the project.
    public static var readOnly: String { L("permission.readOnly") }
    public static var adminOnly: String { L("permission.adminOnly") }
    public static var ownerOnly: String { L("permission.ownerOnly") }
    public static var notMember: String { L("permission.notMember") }

    /// Whether the text or status is a refusal.
    public static func isDenial(_ text: String, status: Int?) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return status == 403 || lower == "forbidden" || lower.contains("access denied") || lower.contains("not a member")
            || lower.contains("not a project member") || lower.contains("not a workspace member")
            || lower.contains("permission denied") || lower.contains("insufficient permissions") || lower.contains("read-only")
    }

    /// The message for a refusal (call when `isDenial` is true).
    public static func message(for text: String) -> String {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("not a member") || lower.contains("not a project member") || lower.contains("not a workspace member") {
            return notMember
        }
        if lower.contains("only the project owner") { return ownerOnly }
        if lower.contains("admin") { return adminOnly }
        return readOnly
    }
}
