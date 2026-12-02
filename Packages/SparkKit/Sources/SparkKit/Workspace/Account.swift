import Foundation

/// Client-side checks that mirror the server's account rules, so the forms can say what is
/// wrong before a request is made.
public enum AccountRules {
    public static let minimumPasswordLength = 8

    /// Nil when the password can be sent; otherwise what to fix (Swedish, user-facing).
    public static func passwordProblem(_ password: String, confirmation: String? = nil) -> String? {
        if password.count < minimumPasswordLength { return L("account.password.tooShort", count: minimumPasswordLength) }
        if let confirmation, confirmation != password { return L("account.password.mismatch") }
        return nil
    }

    /// A loose shape check; the server does the real validation.
    public static func looksLikeEmail(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@"), at != t.startIndex, !t.contains(" ") else { return false }
        let domain = t[t.index(after: at)...]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".") && !domain.contains("@")
    }

    /// The reset token from what the user pasted: the token itself, or the whole link from
    /// the e-mail (`…/reset-password?token=<token>`).
    public static func resetToken(from pasted: String) -> String? {
        let t = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let comps = URLComponents(string: t), let token = comps.queryItems?.first(where: { $0.name == "token" })?.value,
           !token.isEmpty {
            return token
        }
        return t.contains("/") || t.contains(" ") || t.contains("?") ? nil : t
    }

    /// Image types the avatar endpoint accepts (5 MB at most).
    public static let avatarTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif",
    ]
    public static let avatarMaxBytes = 5 * 1024 * 1024
}

public enum AccountError: Error, LocalizedError, Equatable {
    case emailTaken
    case wrongCurrentPassword
    case invalidResetToken
    case avatarTooLarge
    case avatarType

    public var errorDescription: String? {
        switch self {
        case .emailTaken: L("error.account.emailTaken")
        case .wrongCurrentPassword: L("error.account.wrongCurrentPassword")
        case .invalidResetToken: L("error.account.invalidResetToken")
        case .avatarTooLarge: L("error.account.avatarTooLarge")
        case .avatarType: L("error.account.avatarType")
        }
    }
}

public extension APIClient {
    /// Creates an account (the server also creates its first arbetsyta) and signs in. `lang=sv`
    /// names that arbetsyta in Swedish ("Nora Nybergs arbetsyta"); older servers ignore it and
    /// use "Nora Nyberg's Workspace".
    func register(email: String, password: String, name: String) async throws -> User {
        struct Body: Encodable { let email, password, name: String }
        do {
            let r: AuthResponse = try await sendEnvelope("POST", "/api/auth/register", query: ["lang": Localization.language],
                                                         Body(email: email, password: password, name: name),
                                                         authorized: false)
            adopt(r.tokens)
            return r.user
        } catch APIError.server(status: 409, _, _) {
            throw AccountError.emailTaken
        }
    }

    /// Asks the server to e-mail a reset link. Always succeeds for a well-formed address, so
    /// it never reveals whether an account exists.
    func forgotPassword(email: String) async throws {
        struct Body: Encodable { let email: String }
        let _: JSONValue = try await sendEnvelope("POST", "/api/auth/forgot-password", Body(email: email), authorized: false)
    }

    func resetPassword(token: String, newPassword: String) async throws {
        struct Body: Encodable { let token, newPassword: String }
        do {
            let _: JSONValue = try await sendEnvelope("POST", "/api/auth/reset-password",
                                                      Body(token: token, newPassword: newPassword), authorized: false)
        } catch APIError.server(status: 400, let message, let answer)
            // The code; the words only for a server older than the codes.
            where answer?.code == "invalid_reset_token" || (answer == nil && message.lowercased().contains("token")) {
            throw AccountError.invalidResetToken
        }
    }

    func updateProfile(name: String) async throws -> User {
        struct Body: Encodable { let name: String }
        return try await put("/api/auth/profile", Body(name: name))
    }

    func changePassword(current: String, new: String) async throws {
        struct Body: Encodable { let currentPassword, newPassword: String }
        do {
            let _: JSONValue = try await sendEnvelope("PUT", "/api/auth/password",
                                                      Body(currentPassword: current, newPassword: new), authorized: true)
        } catch APIError.server(status: 400, let message, let answer)
            where answer?.code == "wrong_current_password" || (answer == nil && message.lowercased().contains("incorrect")) {
            throw AccountError.wrongCurrentPassword
        }
    }

    /// Stores a profile picture. The server only saves the file under `/uploads/avatars`; it
    /// is not registered as an asset and no image analysis runs, so this costs nothing.
    func uploadAvatar(_ file: URL) async throws -> User {
        guard AccountRules.avatarTypes[file.pathExtension.lowercased()] != nil else { throw AccountError.avatarType }
        let access = file.startAccessingSecurityScopedResource()
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if access { file.stopAccessingSecurityScopedResource() }
        guard size <= AccountRules.avatarMaxBytes else { throw AccountError.avatarTooLarge }
        return try await uploadMultipart(path: "/api/auth/avatar", fileField: "avatar", files: [file], fields: [:],
                                         allowedTypes: AccountRules.avatarTypes)
    }
}
