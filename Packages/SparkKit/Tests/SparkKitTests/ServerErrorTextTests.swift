import Foundation
import Testing
@testable import SparkKit

/// A server error is shown with the app's own text for the server's CODE, in the app's
/// language (`ServerErrorText`); the server's English `error` text is for agents and logs.
@Suite struct ServerErrorTextTests {
    private static func body(_ fields: String) -> Data { Data("{\(fields)}".utf8) }

    // MARK: The list

    /// The codes of the server's own list, `server/src/lib/error-codes.json`, from the checkout
    /// `Tools/check.sh` uses (`VP`, `../videoproducer` or `~/Projekt/videoproducer`). Nil when
    /// there is no checkout, or one from before the list.
    private static func serverCodes() throws -> [String]? {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let checkout = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }),
              let data = try? Data(contentsOf: checkout.appendingPathComponent("server/src/lib/error-codes.json")) else { return nil }
        return try JSONDecoder().decode([String: String].self, from: data).keys.sorted()
    }

    /// Codes a server no longer answers but an older one still does: the app keeps their case and
    /// text so that it understands that server too. `not_a_member` was the 403 for no role until
    /// videoproducer's block 403→404 (c10a29d), which answers that with the 404 of a thing that
    /// does not exist; ProjectAccess and AgentProjectAccess still read it from an older server.
    static let fromOlderServers: Set<String> = ["not_a_member"]

    /// Every code the server can answer has a case here (and so a text: the switch in
    /// `ServerErrorText.text` is exhaustive), and the app has no case the server lacks, except
    /// the listed ones an older server still answers.
    @Test func everyCodeOfTheServersListHasATextHere() throws {
        guard let codes = try Self.serverCodes() else { return }
        let known = Set(ServerErrorCode.allCases.map(\.rawValue))
        #expect(codes.filter { !known.contains($0) } == [], "codes in the server's error-codes.json without a text in the app")
        #expect(known.subtracting(codes).subtracting(Self.fromOlderServers).sorted() == [], "codes the app has a text for that the server's list lacks")
        // A code listed as an older server's must really be gone from this server's list, and
        // still be a case here: the list never hides a code the server answers or the app lacks.
        #expect(Self.fromOlderServers.intersection(codes).sorted() == [], "a code listed as an older server's is still in the server's list")
        #expect(Self.fromOlderServers.subtracting(known).sorted() == [], "a code listed as an older server's has no case in the app")
    }

    @Test func everyCodeHasASwedishAndAnEnglishText() {
        // The server's words are the message for these, so the two languages say the same.
        let carriers: Set<ServerErrorCode> = [.providerError]
        for code in ServerErrorCode.allCases {
            let answer = ServerAnswer(code: code.rawValue)
            let texts = bothLanguages { ServerErrorText.text(for: answer, error: "The server's own words") ?? "" }
            #expect(!texts.sv.isEmpty && !texts.en.isEmpty, "\(code.rawValue)")
            if carriers.contains(code) {
                #expect(texts.sv == "The server's own words" && texts.en == texts.sv, "\(code.rawValue)")
            } else {
                #expect(texts.sv != texts.en, "\(code.rawValue) reads the same in Swedish and English")
                // A text of the app's own never is the key it was looked up with.
                #expect(!texts.sv.hasPrefix("serverError.") && !texts.en.hasPrefix("serverError."), "\(code.rawValue)")
            }
        }
        #expect(Set(ServerErrorCode.allCases.map(\.rawValue)).count == ServerErrorCode.allCases.count)
    }

    // MARK: What is shown

    @Test func aCodeIsShownWithTheAppsTextInTheAppsLanguage() {
        let data = Self.body(#""error":"Project not found","code":"not_found","what":"project""#)
        let error = APIClient.serverError(data, status: 404)
        #expect(error == .server(status: 404, message: "Project not found", answer: ServerAnswer(code: "not_found", what: "project")))
        let shown = bothLanguages { error.localizedDescription }
        let expected = bothLanguages { L("serverError.notFound") }
        #expect(shown.sv == expected.sv && shown.en == expected.en && shown.sv != shown.en)
        #expect(bothLanguages { APIClient.errorMessage(data, status: 404) }.en == expected.en)
    }

    @Test func aRoleThatMayNotIsToldSoOnItsCode() {
        func shown(_ code: String) -> (sv: String, en: String) {
            let error = APIClient.serverError(Self.body(#""error":"x","code":"\#(code)""#), status: 403)
            return bothLanguages { error.localizedDescription }
        }
        #expect(shown("read_only").sv == bothLanguages { PermissionText.readOnly }.sv)
        #expect(shown("not_a_member").en == bothLanguages { PermissionText.notMember }.en)
        #expect(shown("owner_required").sv == bothLanguages { PermissionText.ownerOnly }.sv)
        #expect(shown("admin_required").en == bothLanguages { PermissionText.adminOnly }.en)
    }

    /// The provider's own words reach the user word for word, in both languages.
    @Test func aProvidersErrorIsShownWordForWord() {
        let said = #"Fal.ai error (422): {\"detail\":\"The prompt was flagged\"}"#
        let error = APIClient.serverError(Self.body(#""error":"\#(said)","code":"provider_error","provider":"fal""#), status: 500)
        let shown = bothLanguages { error.localizedDescription }
        #expect(shown.sv == #"Fal.ai error (422): {"detail":"The prompt was flagged"}"# && shown.en == shown.sv)
        guard case .server(_, _, let answer?) = error else { Issue.record("no answer"); return }
        #expect(answer.provider == "fal")
    }

    /// `internal_error`: the failure's own words when the server had any, else the app's sentence.
    @Test func anInternalErrorShowsTheFailuresOwnWordsWhenThereAreAny() {
        let bare = APIClient.serverError(Self.body(#""error":"Internal server error","code":"internal_error""#), status: 500)
        let generic = bothLanguages { bare.localizedDescription }
        #expect(generic.sv == bothLanguages { L("serverError.internal") }.sv && generic.sv != generic.en)
        let detailed = APIClient.serverError(Self.body(#""error":"sharp: unsupported image format","code":"internal_error","detail":"sharp: unsupported image format""#), status: 500)
        let shown = bothLanguages { detailed.localizedDescription }
        #expect(shown.sv == "sharp: unsupported image format" && shown.en == shown.sv)
    }

    /// No code (a server older than the codes) or a code this version does not know: the
    /// server's text, as before.
    @Test func withoutACodeOrWithAnUnknownOneTheServersTextIsShown() {
        let old = APIClient.serverError(Self.body(#""error":"Project not found""#), status: 404)
        #expect(old == .server(status: 404, message: "Project not found"))
        #expect(bothLanguages { old.localizedDescription }.sv == "Project not found")
        let newer = APIClient.serverError(Self.body(#""error":"The moon is full","code":"moon_full""#), status: 409)
        #expect(bothLanguages { newer.localizedDescription }.en == "The moon is full")
        #expect(ServerErrorText.text(for: ServerAnswer(code: "moon_full"), error: "x") == nil)
        // Not JSON at all: the status in words.
        #expect(APIClient.serverError(Data("<html>".utf8), status: 502) == .server(status: 502, message: HTTPURLResponse.localizedString(forStatusCode: 502)))
        // A field of another type than text beside the error does not hide the error.
        let odd = APIClient.serverError(Self.body(#""error":"Validation failed","code":"validation_failed","reason":{"a":1},"details":[{"path":["name"]}]"#), status: 400)
        #expect(bothLanguages { odd.localizedDescription }.en == bothLanguages { L("serverError.validationFailed") }.en)
    }

    /// The texts that existed before the codes did are the same texts.
    @Test func theCodesThatHadATextKeepIt() {
        func shown(_ fields: String, status: Int, isLocal: Bool = false) -> String {
            Localization.$override.withValue(.swedish) { APIClient.errorMessage(Self.body(fields), status: status, isLocal: isLocal) }
        }
        Localization.$override.withValue(.swedish) {
            #expect(shown(#""error":"x","code":"needs_ffmpeg""#, status: 501) == LocalModeText.needsFfmpeg)
            #expect(shown(#""error":"x","code":"media_reference_refused""#, status: 400) == MediaReferenceText.refused)
            // A code that is gone (the helper is no longer restarted for a key) shows the server's own words.
            #expect(shown(#""error":"x","code":"restart_pending""#, status: 503) == "x")
            #expect(shown(#""error":"x","code":"secret_unreadable","row":"api_key:fal","reason":"wrong_key""#, status: 500) == L("serverError.secretUnreadable"))
            #expect(shown(#""error":"x","code":"local_mode""#, status: 403, isLocal: true) == LocalKeyText.needsServer)
            #expect(shown(#""error":"x","code":"film_not_readable","reason":"no_picture""#, status: 415) == FilmNotReadableText.refused(reason: "no_picture"))
            #expect(shown(#""error":"x","code":"media_format_refused","format":"au""#, status: 415, isLocal: true) == MediaFormatText.refused(format: "au", isLocal: true))
            #expect(shown(#""error":"x","code":"missing_key","provider":"fal""#, status: 400) == MissingProviderKey.serverAnswer(provider: "fal", isLocal: false))
            // `not_available` (an older server's hidden-until-tried refusal) is gone: its words are shown.
            #expect(shown(#""error":"The feature is hidden","code":"not_available","id":"lipsync""#, status: 403) == "The feature is hidden")
        }
    }

    // MARK: What the app decides on

    @Test func theAppDecidesOnTheCodeAndOnTheWordsOnlyForAnOlderServer() {
        let locked = APIError.server(status: 400, message: "The track is locked", answer: ServerAnswer(code: "track_locked"))
        #expect(locked.isTrackLocked)
        #expect(APIError.server(status: 423, message: "track_locked").isTrackLocked)
        #expect(APIError.server(status: 409, message: "x", answer: ServerAnswer(code: "track_has_clips")).isTrackWithClips)
        #expect(APIError.server(status: 409, message: "track_has_clips").isTrackWithClips)
        #expect(!APIError.server(status: 409, message: "x", answer: ServerAnswer(code: "already_exists")).isTrackWithClips)
    }

    // MARK: Agents

    /// An agent is told the server's own English words and the server's code, never the app's
    /// text for the code, whatever language the app runs in.
    @Test func anAgentGetsTheServersWordsAndItsCodeNeverTheAppsText() throws {
        let error = APIClient.serverError(Self.body(#""error":"Read-only access: your project role (viewer) cannot make changes","code":"read_only","role":"viewer""#), status: 403)
        let told = bothLanguages {
            let passedOn = AgentAPIError(.notAvailable, "The server refused: \(AgentAPIError.serverWords(error))").carrying(error)
            guard case .object(let top) = passedOn.json, case .object(let inner)? = top["error"] else { return "" }
            return inner.keys.sorted().map { key in "\"\(key)\":\"\(inner[key]?.stringValue ?? "")\"" }.joined(separator: ",")
        }
        #expect(told.sv == told.en)
        #expect(told.en.contains("Read-only access: your project role (viewer) cannot make changes"))
        #expect(told.en.contains(#""serverCode":"read_only""#))
        #expect(told.en.contains(#""code":"not_available""#), "the agent API's own code is as before")
        // No code from the server, or no server error at all: nothing is added.
        let plain = AgentAPIError(.internal, "x")
        // (Only the status is kept beside it, unseen, for AgentProjectAccess: block 403→404.)
        let carried = plain.carrying(APIError.server(status: 500, message: "boom"))
        #expect(carried.json == plain.json && carried.serverCode == nil && carried.serverStatus == 500)
        #expect(plain.carrying(APIError.unauthorized).json == plain.json)
        // The agent operations pass it on.
        let asset = AgentAssetOperations.agentError(error, id: "a1", restoring: true)
        #expect(asset.serverCode == "read_only" && asset.message == "The server refused: Read-only access: your project role (viewer) cannot make changes")
    }

    // MARK: The provider's "out of credits" and "key rejected", and a failed job's code

    @Test func outOfCreditsAndARejectedKeyHaveTheAppsOwnTextWithTheProvidersWordsUnder() {
        let words = #"OpenRouter error (402): {"error":{"message":"Insufficient credits"}}"#
        for (code, key) in [("provider_out_of_credits", "serverError.providerOutOfCredits"), ("provider_key_rejected", "serverError.providerKeyRejected")] {
            let named = bothLanguages { ServerErrorText.text(for: ServerAnswer(code: code, provider: "openrouter"), error: words) ?? "" }
            let expected = bothLanguages { L(key, "OpenRouter", words) }
            #expect(named.sv == expected.sv && named.en == expected.en, "\(code)")
            #expect(named.sv != named.en, "\(code) reads the same in both languages")
            // The provider's words are under the app's sentence, word for word, in both languages.
            #expect(named.sv.hasSuffix(words) && named.en.hasSuffix(words) && named.sv.contains("\n\n"), "\(code)")
            #expect(named.sv.contains("OpenRouter") && !named.sv.contains("openrouter "), "the provider by the name the user knows")
            // No provider in the answer: said without a name, the words still under.
            let unnamed = bothLanguages { ServerErrorText.text(for: ServerAnswer(code: code), error: words) ?? "" }
            let unnamedExpected = bothLanguages { L(key + ".unnamed", words) }
            #expect(unnamed.sv == unnamedExpected.sv && unnamed.en == unnamedExpected.en && unnamed.en.hasSuffix(words), "\(code)")
        }
        // As an HTTP error it reaches the user that way.
        let data = Self.body(#""error":"Fal.ai error (401): Invalid API key","code":"provider_key_rejected","provider":"fal""#)
        let shown = bothLanguages { APIClient.serverError(data, status: 500).localizedDescription }
        #expect(shown.sv.hasPrefix("fal.ai godtar inte API-nyckeln.") && shown.sv.hasSuffix("Fal.ai error (401): Invalid API key"))
        #expect(shown.en.hasPrefix("fal.ai does not accept the API key."))
    }

    @Test func aFailedJobIsLookedUpOnItsCodeLikeAnHTTPError() throws {
        let words = "Fal.ai error (403): Exhausted balance"
        // The event: `code` and `provider` beside `error`.
        let frame = Data(#"{"type":"generation:failed","payload":{"generationId":"g1","error":"\#(words)","code":"provider_out_of_credits","provider":"fal"}}"#.utf8)
        let texts = bothLanguages { () -> String in
            if case .generationFailed(_, let error)? = EventSocket.decode(frame) { return error }
            return ""
        }
        let expected = bothLanguages { L("serverError.providerOutOfCredits", "fal.ai", words) }
        #expect(texts.sv == expected.sv && texts.en == expected.en && texts.sv != texts.en)
        // The saved row: the code is in `metadata`.
        let row = Data(#"{"id":"g1","status":"failed","error":"\#(words)","metadata":{"stylePreset":null,"errorCode":"provider_out_of_credits","errorProvider":"fal"}}"#.utf8)
        let log = try JSONDecoder().decode(GenerationLog.self, from: row)
        #expect(bothLanguages { log.failureText ?? "" }.en == expected.en)
        // Without a code (an older server, an older row) and with a code the app does not know: the server's words.
        #expect(ServerErrorText.jobFailure(error: words, code: nil, provider: nil) == words)
        #expect(ServerErrorText.jobFailure(error: words, code: "fal_upload_refused_by_something_new", provider: "fal") == words)
        let old = try JSONDecoder().decode(GenerationLog.self, from: Data(#"{"id":"g2","status":"failed","error":"boom"}"#.utf8))
        #expect(old.failureText == "boom")
        // A plain provider error keeps its words alone.
        #expect(ServerErrorText.jobFailure(error: words, code: "provider_error", provider: "fal") == words)
    }

    /// A server whose registration is closed, the administrator's address, the limits
    /// on sign-in, registration and refresh, and /health/ready: each code has the app's text.
    @Test func registrationRefusalsTheLimitsAndAnUnreadyDatabaseHaveTheAppsText() {
        func shown(_ code: String, _ status: Int) -> (sv: String, en: String) {
            let error = APIClient.serverError(Self.body(#""error":"English words","code":"\#(code)""#), status: status)
            return bothLanguages { error.localizedDescription }
        }
        for (code, key, status) in [("registration_closed", "serverError.registrationClosed", 403),
                                    ("email_reserved", "serverError.emailReserved", 403),
                                    ("db_unavailable", "serverError.dbUnavailable", 503),
                                    ("too_many_attempts", "serverError.tooManyAttempts", 429)] {
            let texts = shown(code, status)
            let expected = bothLanguages { L(key) }
            #expect(texts.sv == expected.sv && texts.en == expected.en, "\(code)")
            #expect(texts.sv != texts.en && !texts.sv.contains("English words"), "\(code)")
        }
    }
}
