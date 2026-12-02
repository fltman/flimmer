import Foundation
import SparkKit

/// What the user is told about a server or transport error, with an action hint where there
/// is one.
///
/// A server error is looked up ON THE SERVER'S CODE (`ServerErrorText`, SparkKit: one text per
/// code in the catalog, Swedish and English). The search for English words in the server's
/// text (`message(for:status:)`) is the reserve, for what has no code: an answer from a server
/// older than the codes, a code this version does not know, and failures that are not HTTP
/// answers (a job's stored error, a websocket event). Unknown messages pass through unchanged.
///
///     errorText = UserFacingError.message(for: error)
enum UserFacingError {
    static func message(for error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .unauthorized: return L("userError.sessionExpired")
            case .server(let status, let text, let answer):
                if let answer, let own = ServerErrorText.text(for: answer, error: text) { return own }
                return message(for: text, status: status)
            case .decoding: return L("userError.decoding")
            case .transport: return unreachable
            case .redirectRefused: return api.localizedDescription
            default: return api.localizedDescription
            }
        }
        if let url = error as? URLError { return message(for: url) }
        if error is CancellationError { return L("userError.cancelled") }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return message(for: URLError(URLError.Code(rawValue: ns.code))) }
        return message(for: error.localizedDescription)
    }

    /// The same error for an agent (the local agent API): English whatever language the app
    /// runs in, and the server's own words where it gave any. Never a text from the catalog.
    static func agentMessage(for error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .unauthorized: return "The session has expired. The user has to sign in again in Flimmer."
            case .invalidCredentials: return "Wrong e-mail or password."
            case .server(let status, let text, _):
                let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return raw.isEmpty ? "HTTP \(status)" : "\(raw) (HTTP \(status))"
            case .decoding(let detail): return "Unexpected answer from the server (\(detail))."
            case .transport(let detail): return "The server could not be reached: \(detail)"
            case .redirectRefused(let to): return "The server redirected to another address (\(to)); the request was not sent there."
            }
        }
        if error is CancellationError { return "The request was canceled." }
        if let model = error as? GLTFError { return model.agentDescription }
        // Any other error by its own name in the code ("unsupportedType(\"a.bmp\")"): never its
        // `localizedDescription`, which is in the app's language.
        let ns = error as NSError
        return error is any LocalizedError ? "\(type(of: error)).\(error)" : "\(ns.domain) \(ns.code)"
    }

    /// The reserve: maps raw server text that came without a code (optionally with its HTTP status).
    static func message(for text: String, status: Int? = nil) -> String {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()

        if let missing = missingKey(lower) { return missing }
        if lower.contains("validation failed") || lower.contains("invalid input") || lower.contains("invalid request") {
            return L("userError.validation")
        }
        if lower.contains("rate limit") || lower.contains("too many requests") || status == 429 {
            return L("userError.rateLimit")
        }
        if lower.contains("insufficient"), lower.contains("credit") || lower.contains("quota") || lower.contains("balance") {
            return L("userError.credits")
        }
        if lower.contains("quota exceeded") || lower.contains("budget exceeded") || lower.contains("budget limit") {
            return L("userError.quota")
        }
        if isNetwork(lower) { return unreachable }
        if lower.contains("timed out") || lower.contains("timeout") {
            return L("userError.timeout")
        }
        if lower.contains("file too large") || lower.contains("payload too large") || status == 413 {
            return L("userError.tooLarge")
        }
        // A viewer's write ("Read-only access") reads "Du har bara läsrätt i det här projektet."
        if PermissionText.isDenial(raw, status: status) { return PermissionText.message(for: raw) }
        if status == 404 || lower == "not found" || lower.hasSuffix(" not found") {
            return L("userError.notFound")
        }
        if status == 401 || lower == "unauthorized" { return L("userError.sessionExpired") }
        if lower.contains("already exists") { return L("userError.exists") } // i18n:ok the server's own English words (a server older than the codes)
        if lower == "internal server error" || lower == "bad gateway" || lower == "service unavailable"
            || (raw.isEmpty && (status ?? 0) >= 500) {
            return L("userError.server")
        }
        if raw.isEmpty { return L("userError.unknown") }
        return raw
    }

    // MARK: Pieces

    /// Every user runs their own server, so the hint is to check that it is up.
    private static let unreachable = ServerCheck.unreachableMessage

    private static let providers: [(needle: String, name: String)] = [
        ("elevenlabs", "ElevenLabs"), ("openai", "OpenAI"), ("anthropic", "Anthropic"), ("claude", "Anthropic"),
        ("gemini", "Google Gemini"), ("google", "Google"), ("replicate", "Replicate"), ("fal", "fal.ai"),
        ("runway", "Runway"), ("luma", "Luma"), ("kling", "Kling"), ("stability", "Stability AI"),
        ("openrouter", "OpenRouter"), ("suno", "Suno"), ("heygen", "HeyGen"), ("world labs", "World Labs"),
        ("worldlabs", "World Labs"), ("marble", "World Labs"), ("comfyui", "ComfyUI"), ("minimax", "MiniMax"),
        ("black forest", "Black Forest Labs"), ("bfl", "Black Forest Labs"), ("ideogram", "Ideogram"),
    ]

    private static func missingKey(_ lower: String) -> String? {
        let mentionsKey = lower.contains("api key") || lower.contains("api_key") || lower.contains("apikey")
            || lower.contains("api token") || lower.contains("credentials")
        let missing = lower.contains("not configured") || lower.contains("missing") || lower.contains("not set")
            || lower.contains("no api key") || lower.contains("required") || lower.contains("not found")
            || lower.contains("is not defined")
        let invalid = lower.contains("invalid api key") || lower.contains("incorrect api key") || lower.contains("invalid_api_key")
        let name = provider(in: lower)
        guard (mentionsKey && missing) || invalid || (lower.contains("not configured") && name != nil) else { return nil }
        // Where the keys are: the app's settings on this Mac, the workspace's against a server.
        if invalid {
            return name.map { L("userError.key.invalid.named", $0, KeyPlace.text) } ?? L("userError.key.invalid", KeyPlace.text)
        }
        return name.map { L("userError.key.missing.named", $0, KeyPlace.text) } ?? L("userError.key.missing", KeyPlace.text)
    }

    private static func provider(in lower: String) -> String? {
        let words = lower.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return providers.first { entry in
            // Short needles must stand alone ("fal" in "default" is not a provider).
            entry.needle.count > 3 ? lower.contains(entry.needle) : words.contains(entry.needle)
        }?.name
    }

    private static func isNetwork(_ lower: String) -> Bool {
        ["could not connect", "network connection was lost", "internet connection appears to be offline", "econnrefused",
         "network is unreachable", "cannot find host", "a server with the specified hostname", "fetch failed", "enotfound",
         "socket hang up", "kunde inte ansluta", "nätverksanslutningen"].contains { lower.contains($0) } // i18n:ok words looked for in an error, never shown
    }

    private static func message(for error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            L("userError.offline")
        case .timedOut:
            L("userError.serverTimeout")
        case .cancelled:
            L("userError.cancelled")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .badURL, .unsupportedURL:
            unreachable
        default:
            L("userError.network")
        }
    }
}
