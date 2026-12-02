import Foundation
import Testing
@testable import SparkKit

/// Block B: how the app shows the way a server keeps its keys, taking every share link back,
/// and that every secret the app keeps is in the inventory (videoproducer `docs/SECRETS.md`).
@Suite struct SecretsTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized
    static func text(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }

    /// The server's checkout `Tools/check.sh` uses (`VP`, `../videoproducer` or `~/Projekt/videoproducer`).
    static func serverFile(_ path: String) -> String? {
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          root.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let checkout = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }) else { return nil }
        return try? String(contentsOf: checkout.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: The key box

    static func settings(_ keyStorage: String?) throws -> WorkspaceSettings {
        let field = keyStorage.map { #","keyStorage":\#($0)"# } ?? ""
        let json = #"{"name":"W","slug":"w","ownerId":"u1","apiKeys":{"fal":"****","openai":"sk-m...2222"},"creditBalance":0,"members":[]\#(field)}"#
        return try APIClient.decoder.decode(WorkspaceSettings.self, from: Data(json.utf8))
    }

    @Test(.swedish) func theAdministratorIsWarnedWhenTheServerKeepsTheKeysUnencryptedAndToldHowItIsPutRight() throws {
        // A server without SETTINGS_ENCRYPTION_KEY.
        let unencrypted = try Self.settings(#"{"encrypted":false,"plaintext":["api_key:fal","api_key:openai"],"unreadable":[]}"#)
        let warning = try #require(KeyStorageNotice.warning(unencrypted.keyStorage))
        #expect(warning == L("keyStorage.unencrypted"))
        for needed in ["okrypterade", "SETTINGS_ENCRYPTION_KEY", "openssl rand -base64 32", "npm run secrets:encrypt -- --apply"] { #expect(warning.contains(needed), "\(needed)") }
        // With the key, and keys from before that are not sealed yet: how many, and the one command.
        let some = try Self.settings(#"{"encrypted":true,"plaintext":["api_key:fal","custom_model:abc"],"unreadable":[]}"#)
        #expect(KeyStorageNotice.warning(some.keyStorage) == L("keyStorage.someUnencrypted", count: 2))
        let one = try Self.settings(#"{"encrypted":true,"plaintext":["api_key:fal"],"unreadable":[]}"#)
        #expect(KeyStorageNotice.warning(one.keyStorage)?.hasPrefix("1 sparad nyckel") == true)
        // Everything sealed: nothing is said.
        #expect(KeyStorageNotice.warning(try Self.settings(#"{"encrypted":true,"plaintext":[],"unreadable":[]}"#).keyStorage) == nil)
        // Not an administrator (the server sends no `keyStorage`), or an older server: nothing is said.
        #expect(try Self.settings(nil).keyStorage == nil)
        #expect(KeyStorageNotice.warning(nil) == nil)
    }

    @Test(.swedish) func aStoredKeyTheServerCannotReadIsAnErrorOnItsOwnRow() throws {
        let settings = try Self.settings(#"{"encrypted":true,"plaintext":[],"unreadable":[{"row":"api_key:fal","reason":"wrong_key"},{"row":"custom_model:abc","reason":"no_key"}]}"#)
        #expect(KeyStorageNotice.problem(for: .fal, settings.keyStorage) == L("keyStorage.unreadable.wrongKey"))
        #expect(KeyStorageNotice.problem(for: .openai, settings.keyStorage) == nil, "only the row that cannot be read")
        #expect(KeyStorageNotice.problem(for: .fal, nil) == nil)
        #expect(KeyStorageNotice.problem(reason: "no_key") == L("keyStorage.unreadable.noKey"))
        #expect(KeyStorageNotice.problem(reason: "something-new") == nil && KeyStorageNotice.problem(reason: nil) == nil)
        // A custom model says it on its own row.
        let model = try APIClient.decoder.decode(CustomModel.self, from: Data(#"{"id":"c1","name":"Egen","modelId":"m","apiKeyMasked":"****","keyProblem":"wrong_key","type":"image"}"#.utf8))
        #expect(KeyStorageNotice.problem(reason: model.keyProblem) == L("keyStorage.unreadable.wrongKey"))
        // The call that needed the key says so in the app's own words.
        let body = Data(#"{"error":"x","code":"secret_unreadable","row":"api_key:fal","reason":"wrong_key"}"#.utf8)
        #expect(APIClient.errorMessage(body, status: 500, isLocal: false) == L("serverError.secretUnreadable"))
    }

    @Test func theKeyBoxShowsTheWarningAndTheProblemWithTheStatusViews() throws {
        let sheet = try Self.text("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        #expect(sheet.contains("if let warning = KeyStorageNotice.warning(settings.keyStorage) {"))
        #expect(sheet.contains("StatusLabel(.warning, warning)"))
        #expect(sheet.contains(#".accessibilityIdentifier("wsSettings.keys.storageWarning")"#))
        #expect(sheet.contains("if let problem = KeyStorageNotice.problem(for: provider, settings.keyStorage) {"))
        #expect(sheet.contains("StatusLabel(.error, problem)"))
        // In local mode the keys are the Keychain's: a custom model's key goes there, and the helper is handed it.
        #expect(sheet.contains("await app.localCustomModelAdded(id: m.id, key: apiKey)") && sheet.contains("await app.localCustomModelRemoved(id: m.id)"))
        let session = try Self.text("App/Sources/Session/AppSession.swift")
        #expect(session.contains("await KeyChangeSignal.shared.handOver(to: localServer)"), "the running helper is handed the keys (`LocalServer.handOverKeys`), through the signal the open projects follow")
        #expect(!session.contains("restartIfKeysChanged") && !session.contains("keyRestartPending"), "nothing restarts the helper for a key any more")
    }

    // MARK: Every share link at once

    @Test(.swedish) func theQuestionBeforeEveryLinkIsRevokedSaysHowMany() throws {
        #expect(ShareRevokeAll.title(.project, count: 3) == "Dra tillbaka projektets alla 3 delningslänkar?")
        #expect(ShareRevokeAll.title(.project, count: 1) == "Dra tillbaka projektets 1 delningslänk?")
        #expect(ShareRevokeAll.title(.workspace, count: 12) == "Dra tillbaka alla 12 delningslänkar i arbetsytan?")
        #expect(ShareRevokeAll.title(.workspace, count: 0) == nil && ShareRevokeAll.title(.project, count: 0) == nil, "nothing to revoke: nothing is asked")
        #expect(ShareRevokeAll.done(2) == "2 delningslänkar drogs tillbaka." && ShareRevokeAll.done(0) == ShareRevokeAll.nothing)
        #expect(ShareRevokeAll.count(5) == "5 delningslänkar i arbetsytans projekt." && ShareRevokeAll.count(0) == ShareRevokeAll.nothing)
        let summary = try APIClient.decoder.decode(ShareLinkSummary.self, from: Data(#"{"total":5,"projects":[{"projectId":"p1","name":"Andra","links":2},{"projectId":"p2","name":"Projekt","links":3}]}"#.utf8))
        #expect(summary.total == 5 && summary.links(ofProject: "p2") == 3 && summary.links(ofProject: "nope") == 0)
    }

    /// "Dra tillbaka alla länkar…" was grey right after "Skapa länk" and came alive only when the
    /// sheet was opened again: the count was read once. A link made or revoked counts at once,
    /// and the sheet reads the server's number again after either.
    @Test func theSheetCountsALinkMadeOrRevokedAtOnce() throws {
        var count = ShareRevokeAll.ProjectCount()
        #expect(!count.isOffered && !count.canRevokeAll, "not read yet: no button")
        count.made()
        #expect(count.links == nil, "a user the server does not answer gets no button by making a link")
        let none = try APIClient.decoder.decode(ShareLinkSummary.self, from: Data(#"{"total":0,"projects":[]}"#.utf8))
        count.read(none, project: "p1")
        #expect(count.isOffered && !count.canRevokeAll, "an administrator, no links yet: the button is there and grey")
        count.made()
        #expect(count.links == 1 && count.canRevokeAll, "the link just made can be revoked at once")
        count.revoked()
        #expect(count.links == 0 && !count.canRevokeAll)
        count.revoked()
        #expect(count.links == 0, "never below none")
        let two = try APIClient.decoder.decode(ShareLinkSummary.self, from: Data(#"{"total":2,"projects":[{"projectId":"p1","name":"P","links":2}]}"#.utf8))
        count.read(two, project: "p1")
        #expect(count.links == 2 && count.canRevokeAll, "the server's number wins when it is read again")
        count.read(nil, project: "p1")
        #expect(!count.isOffered)
    }

    @Test(.english) func andInEnglish() {
        #expect(ShareRevokeAll.title(.project, count: 3) == "Revoke all 3 share links of the project?")
        #expect(ShareRevokeAll.title(.workspace, count: 1) == "Revoke the workspace’s 1 share link?")
        #expect(ShareRevokeAll.done(1) == "1 share link was revoked.")
    }

    @Test func revokingEveryLinkGoesToTheServersTwoRoutesAndAsksInTheAppsOwnSheet() async throws {
        let log = RevokeRequestLog()
        let api = FakeRevokeServer.api("revoke-all", log: log)
        #expect(try await api.revokeAllShareLinks(projectId: "p1") == 3)
        #expect(try await api.revokeAllShareLinks(workspaceId: "w1") == 7)
        #expect(try await api.shareLinkSummary(workspaceId: "w1")?.total == 5)
        #expect(log.lines == ["DELETE /api/projects/p1/share-links", "DELETE /api/workspaces/w1/share-links", "GET /api/workspaces/w1/share-links/summary"])
        // An older server cannot say how many there are: the app then offers no "revoke all".
        #expect(try await api.shareLinkSummary(workspaceId: "old") == nil)
        try await api.removeAPIKey("w1", provider: .googleAI)
        #expect(log.lines.last == "DELETE /api/workspaces/w1/api-keys/google_ai")

        // The workspace's settings are the one place left that revokes links (the client-link
        // sheet went with the discontinued web client, ClientLinkUITests).
        let settings = try Self.text("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        #expect(settings.contains(#"identifier: "share.revokeAll")"#), "the app's own sheet, with identifiers")
        #expect(settings.contains("message: ShareRevokeAll.message"))
        #expect(settings.contains("ShareRevokeAll.title(.workspace, count: summary.total)"))
        // The summary is read by a view that exists (a task on an empty view never runs).
        #expect(settings.contains("await loadShareSummary()") && !settings.contains("EmptyView().task"))
    }

    /// An agent revokes ONE link, by an id that is not the token. There is no operation that
    /// takes every link back, and none that reads or sets a key.
    @Test func theAgentAPICannotRevokeEveryLinkOrTouchAKey() {
        let share = AgentOperations.all.filter { $0.path.contains("share") }
        #expect(Set(share.map(\.name)) == ["share.list", "share.revoke"])
        let revoke = AgentOperations.all.filter { $0.method == .DELETE && $0.path.contains("share") }
        #expect(revoke.map(\.path) == ["/api/v1/share/links/{id}"], "one link per call")
        for operation in AgentOperations.all {
            #expect(!operation.path.contains("api-keys") && !operation.path.lowercased().contains("/keys"), "\(operation.name)")
            #expect(!operation.name.lowercased().contains("revokeall"), "\(operation.name)")
        }
    }

    // MARK: The inventory

    /// Every account the app keeps in its Keychain is named in the server's docs/SECRETS.md,
    /// and the app's own docs point there.
    @Test func everyKeychainItemOfTheAppIsInTheInventory() throws {
        #expect(LocalCustomModelKeys.account("ABC-123") == "custom-model.abc-123")
        #expect(LocalEncryptionKey.account == "settings-encryption-key")
        #expect(LocalAIKeys.Provider.fal.account == "local-ai-key.fal")
        let pointer = try Self.text("docs/SECRETS.md")
        #expect(pointer.contains("videoproducer") && pointer.contains("docs/SECRETS.md"))
        for account in ["local-ai-key.", "custom-model.", "settings-encryption-key", "tokens@"] { #expect(pointer.contains(account), "\(account)") }
        guard let inventory = Self.serverFile("docs/SECRETS.md") else { return }   // no server checkout
        for account in ["`local-ai-key.<provider>`", "`custom-model.<model id>`", "`settings-encryption-key`", "`tokens@<host>`", "`FLIMMER_LOCAL_SECRET`", "`SUPublicEDKey`"] {
            #expect(inventory.contains(account), "\(account) is not in the server's docs/SECRETS.md")
        }
        // The sources: every literal account handed to the Keychain is one of those.
        var accounts: Set<String> = []
        for folder in ["Packages/SparkKit/Sources/SparkKit", "App/Sources"] {
            for file in SourceCorpus.urls(under: folder) {
                guard let source = try? SourceCorpus.text(at: file) else { continue }
                // `account = "…"`, `account: String { "…\(…)" }`, `account(…) -> String { "…\(…)" }`, `account: "…\(…)"`.
                for match in source.matches(of: /\baccount\b[^\n"]{0,48}"([a-z][a-z0-9-]*[.@]?)[\\"]/) { accounts.insert(String(match.1)) }
            }
        }
        let known: Set<String> = ["local-ai-key.", "custom-model.", "settings-encryption-key", "tokens@"]
        #expect(accounts.isSubset(of: known), "a Keychain account the inventory does not name: \(accounts.subtracting(known).sorted())")
        #expect(accounts == known, "the test no longer finds the accounts: \(accounts.sorted())")
    }

    // MARK: The encryption key is in no copy

    /// The helper's encryption key (Keychain `settings-encryption-key`, `SETTINGS_ENCRYPTION_KEY`)
    /// is never in a backup, an export, a project package, a guest copy or a test copy: the one
    /// place that reads it hands it to the helper's environment (AppSession), and nothing else
    /// in the app's code names it; the scripts that make guest and test copies never touch the
    /// Keychain and start every copy with `-ai.noKeychain YES` (a key of its own, in memory).
    /// The server side (a real backup with the key in the environment) is videoproducer
    /// `server/test/encryption-key-copies.test.ts`.
    @Test func theEncryptionKeyIsInNoCopy() throws {
        var users: [String] = []
        for folder in ["Packages/SparkKit/Sources/SparkKit", "App/Sources"] {
            for file in SourceCorpus.urls(under: folder) {
                guard let source = try? SourceCorpus.text(at: file) else { continue }
                let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
                if code.contains("LocalEncryptionKey(") || code.contains("LocalEncryptionKey.account") || code.contains("settings-encryption-key") {
                    users.append(file.lastPathComponent)
                }
            }
        }
        #expect(Set(users) == ["LocalCustomModelKeys.swift", "AppSession.swift"], "\(users.sorted())")
        let session = try Self.text("App/Sources/Session/AppSession.swift")
        #expect(session.contains("keys.environment().merging(encryption.environment())"), "handed to the helper's environment, and only there")
        for script in ["Tools/guest-copy.sh", "Tools/guest-clean.sh", "scripts/guest-copy.sh", "scripts/guest-clean.sh", "Tools/test-scripts.sh"] {
            guard let text = try? Self.text(script) else { continue }
            let lines = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
            for word in ["security find-generic-password", "security export", "security dump-keychain", "settings-encryption-key", "SETTINGS_ENCRYPTION_KEY"] {
                #expect(!lines.contains(word), "\(script) has \(word)")
            }
        }
        let guest = try Self.text("Tools/guest-copy.sh")
        #expect(guest.contains("-ai.noKeychain YES"), "a guest copy is started without the Keychain")
        // A run without the Keychain makes a key of its own, in memory: the owner's never reaches it.
        let first = try #require(LocalEncryptionKey(store: LocalAIKeysTests.MemorySecrets()).loadOrCreate())
        #expect(LocalEncryptionKey(store: LocalAIKeysTests.MemorySecrets()).loadOrCreate() != first)
    }
}

/// A stub server for the revoke-all calls: it logs each request and answers what the real one does.
final class RevokeRequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var lines: [String] { lock.withLock { list } }
    func add(_ line: String) { lock.withLock { list.append(line) } }
}

enum FakeRevokeServer {
    static func api(_ host: String, log: RevokeRequestLog) -> APIClient {
        StubProtocol.setHandler({ request in
            let path = request.url?.path ?? ""
            log.add("\(request.httpMethod ?? "") \(path)")
            switch (request.httpMethod ?? "", path) {
            case ("DELETE", "/api/projects/p1/share-links"): return (200, #"{"data":{"projectId":"p1","revoked":3}}"#)
            case ("DELETE", "/api/workspaces/w1/share-links"): return (200, #"{"data":{"workspaceId":"w1","revoked":7}}"#)
            case ("GET", "/api/workspaces/w1/share-links/summary"): return (200, #"{"data":{"total":5,"projects":[{"projectId":"p1","name":"Projekt","links":5}]}}"#)
            case ("DELETE", "/api/workspaces/w1/api-keys/google_ai"): return (200, #"{"data":{"provider":"google_ai","removed":true}}"#)
            default: return (404, #"{"error":"Not found","code":"not_found"}"#)
            }
        }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }
}
