import Foundation
import Testing
@testable import SparkKit

/// Invite links: the link's reader (https only, `http://127.0.0.1` only in a
/// Debug build, every malformed link refused), the servers this Mac knows, the sheet's model
/// (what it shows first, the warning for a new server, what it offers), and the calls.
@Suite struct InviteLinkTests {
    /// A token of the server's shape: 32 bytes as base64url.
    static let token = Data((0..<32).map { UInt8($0 &* 7 &+ 3) }).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")

    private static func link(_ server: String, token: String = token) -> String {
        "flimmer://invite?server=\(server.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? server)&token=\(token)"
    }

    // MARK: Reading a link

    @Test func anHTTPSLinkIsReadAndTheServerIsReducedToItsHost() throws {
        #expect(Self.token.count == 43)
        let link = try InviteLink.parse(Self.link("https://Flimmer.Example.com"), allowsLoopbackHTTP: false).get()
        #expect(link.server == URL(string: "https://flimmer.example.com")!)
        #expect(link.token == Self.token)
        #expect(link.hostLabel == "flimmer.example.com")
        let withPort = try InviteLink.parse(Self.link("https://studio.example.com:8443/"), allowsLoopbackHTTP: false).get()
        #expect(withPort.server.absoluteString == "https://studio.example.com:8443")
        #expect(withPort.hostLabel == "studio.example.com:8443")
        // Pasted with spaces and a line break around it, the scheme in capitals; the server not encoded.
        let pasted = "  FLIMMER://invite?server=https://flimmer.example.com&token=\(Self.token)\n"
        #expect(try InviteLink.parse(pasted, allowsLoopbackHTTP: false).get() == link)
    }

    @Test func plainHTTPIsRefusedAnd127001OnlyInADebugBuild() throws {
        for server in ["http://flimmer.example.com", "http://localhost:3001", "http://192.168.1.10:3001", "http://[::1]:3001", "http://127.0.0.2:3001"] {
            #expect(InviteLink.parse(Self.link(server), allowsLoopbackHTTP: true) == .failure(.notHTTPS), "\(server)")
        }
        #expect(InviteLink.parse(Self.link("http://127.0.0.1:3001"), allowsLoopbackHTTP: false) == .failure(.notHTTPS), "a release build")
        let debug = try InviteLink.parse(Self.link("http://127.0.0.1:3001"), allowsLoopbackHTTP: true).get()
        #expect(debug.server.absoluteString == "http://127.0.0.1:3001")
        // The default follows the build: the test target is built for Debug.
        #if DEBUG
        #expect(InviteLink.loopbackAllowed)
        #else
        #expect(!InviteLink.loopbackAllowed)
        #endif
    }

    @Test func malformedLinksAreRefusedWithoutSayingAnythingOfTheToken() {
        let ok = "https%3A%2F%2Fflimmer.example.com"
        let cases: [(String, InviteLinkProblem)] = [
            ("", .notAnInviteLink),
            ("https://flimmer.example.com/invite?token=\(Self.token)", .notAnInviteLink),
            ("flimmer://open?server=\(ok)&token=\(Self.token)", .notAnInviteLink),
            ("flimmer://invite/extra?server=\(ok)&token=\(Self.token)", .notAnInviteLink),
            ("flimmer://user@invite?server=\(ok)&token=\(Self.token)", .notAnInviteLink),
            ("flimmer://invite?server=\(ok)&token=\(Self.token)#frag", .notAnInviteLink),
            ("flimmer://invite?server=\(ok)&token=\(Self.token)&role=admin", .notAnInviteLink),
            ("flimmer://invite?token=\(Self.token)", .noServer),
            ("flimmer://invite?server=&token=\(Self.token)", .noServer),
            ("flimmer://invite?server=\(ok)&server=\(ok)&token=\(Self.token)", .noServer),
            ("flimmer://invite?server=\(ok)", .noToken),
            ("flimmer://invite?server=\(ok)&token=\(Self.token)&token=\(Self.token)", .noToken),
            ("flimmer://invite?server=\(ok)&token=short", .malformedToken),
            ("flimmer://invite?server=\(ok)&token=\(String(Self.token.dropLast()))+", .malformedToken),
            ("flimmer://invite?server=\(ok)&token=\(String(repeating: "a", count: 201))", .malformedToken),
            ("flimmer://invite?server=ftp%3A%2F%2Fflimmer.example.com&token=\(Self.token)", .badServer),
            ("flimmer://invite?server=https%3A%2F%2Fflimmer.example.com%2Fapi&token=\(Self.token)", .badServer),
            ("flimmer://invite?server=https%3A%2F%2Fme%3Apw%40flimmer.example.com&token=\(Self.token)", .badServer),
            ("flimmer://invite?server=https%3A%2F%2Fflimmer.example.com%3Fx%3D1&token=\(Self.token)", .badServer),
            ("flimmer://invite?server=flimmer.example.com&token=\(Self.token)", .badServer),
        ]
        for (text, problem) in cases {
            #expect(InviteLink.parse(text, allowsLoopbackHTTP: true) == .failure(problem), "\(text)")
            let words = bothLanguages { problem.localizedDescription }
            #expect(!words.sv.isEmpty && words.sv != words.en)
            #expect(!words.sv.contains(Self.token) && !words.en.contains(Self.token))
        }
        #expect(InviteLink.looksLikeInviteLink(" flimmer://invite?x"))
        #expect(!InviteLink.looksLikeInviteLink("https://flimmer.example.com"))
    }

    @Test func aMadeLinkReadsBackAsTheSameLink() throws {
        let made = try #require(InviteLink.make(server: URL(string: "https://flimmer.example.com/")!, token: Self.token, allowsLoopbackHTTP: false))
        #expect(made.absoluteString == "flimmer://invite?server=https%3A%2F%2Fflimmer.example.com&token=\(Self.token)")
        let read = try InviteLink.parse(made.absoluteString, allowsLoopbackHTTP: false).get()
        #expect(read == InviteLink(server: URL(string: "https://flimmer.example.com")!, token: Self.token))
        #expect(InviteLink.make(server: URL(string: "http://flimmer.example.com")!, token: Self.token, allowsLoopbackHTTP: true) == nil)
        #expect(InviteLink.make(server: URL(string: "https://flimmer.example.com")!, token: "not a token", allowsLoopbackHTTP: false) == nil)
        // Asked before an invite is made: a server a link cannot point to gets none.
        #expect(InviteLink.canPoint(to: URL(string: "https://flimmer.example.com")!, allowsLoopbackHTTP: false))
        #expect(!InviteLink.canPoint(to: URL(string: "http://localhost:3001")!, allowsLoopbackHTTP: true))
        #expect(InviteLink.canPoint(to: URL(string: "http://127.0.0.1:3001")!, allowsLoopbackHTTP: true))
        #expect(!InviteLink.canPoint(to: URL(string: "http://127.0.0.1:3001")!, allowsLoopbackHTTP: false))
    }

    // MARK: Known servers

    @Test func aServerIsKnownOnceTheMacHasUsedItByItsSchemeHostAndPort() throws {
        let defaults = try #require(UserDefaults(suiteName: "invite-known-\(UUID().uuidString)"))
        let known = KnownServers(defaults)
        let server = URL(string: "https://flimmer.example.com")!
        #expect(!known.isKnown(server))
        known.remember(URL(string: "https://Flimmer.example.com:443/")!)
        #expect(known.isKnown(server))
        #expect(!known.isKnown(URL(string: "https://flimmer.example.com:8443")!))
        #expect(!known.isKnown(URL(string: "http://flimmer.example.com")!))
        known.remember(server)
        #expect(known.all == ["https://flimmer.example.com:443"], "once, without a path or anything else")
    }

    // MARK: The sheet

    private static let preview = InvitePreview(workspace: .init(id: "w1", name: "Studio Nord"), role: "editor",
                                               invitedBy: .init(id: nil, name: "Anna Andersson"), expiresAt: nil, email: nil)
    private static let https = InviteLink(server: URL(string: "https://flimmer.example.com")!, token: token)

    @Test func theSheetShowsTheHostFirstThenWhatTheLinkIsForAndOffersNothingBeforeThePreview() {
        var model = InviteSheetModel(link: Self.https, situation: .signedOut, serverIsKnown: true)
        #expect(model.host == "flimmer.example.com")
        #expect(model.workspaceName == nil && model.roleTitle == nil && model.invitedBy == nil)
        #expect(model.offer == .none, "nothing to do before the server has said what the link is for")
        model.loading = .failed("Inbjudningslänken har gått ut.")
        #expect(model.offer == .none)
        model.loading = .ready(Self.preview)
        #expect(model.workspaceName == "Studio Nord")
        #expect(model.invitedBy == "Anna Andersson")
        let role = bothLanguages { InviteSheetModel(link: Self.https, situation: .signedOut, serverIsKnown: true, loading: .ready(Self.preview)).roleTitle ?? "" }
        #expect(role.sv == "Redigerare" && role.en == "Editor")
        #expect(model.offer == .createAccountOrSignIn)
        #expect(model.newServerWarning == nil)
    }

    @Test func aNewServerIsSaidWithTheWarningAboutPasswordsInBothLanguages() {
        let words = bothLanguages { InviteSheetModel(link: Self.https, situation: .signedOut, serverIsKnown: false).newServerWarning ?? "" }
        #expect(words.sv == "Du ansluter till en server du inte använt förut: flimmer.example.com. Använd inte ett lösenord du har någon annanstans.")
        #expect(words.en == "You're connecting to a server you haven't used before: flimmer.example.com. Don't use a password you use anywhere else.")
    }

    @Test func whatTheSheetOffersFollowsWhereTheAppIs() {
        func offer(_ situation: InviteSheetModel.Situation) -> InviteSheetModel.Offer {
            InviteSheetModel(link: Self.https, situation: situation, serverIsKnown: true, loading: .ready(Self.preview)).offer
        }
        #expect(offer(.local) == .switchToServerMode)
        #expect(offer(.signedOut) == .createAccountOrSignIn)
        #expect(offer(.signedIn(server: URL(string: "https://flimmer.example.com:443")!)) == .join, "the same server, the port written out")
        #expect(offer(.signedIn(server: URL(string: "https://other.example.com")!)) == .signOutFirst(otherHost: "other.example.com"))
        #expect(offer(.signedIn(server: URL(string: "http://127.0.0.1:3001")!)) == .signOutFirst(otherHost: "127.0.0.1:3001"))
        let locked = InviteSheetModel(link: Self.https, situation: .signedOut, serverIsKnown: true,
                                      loading: .ready(InvitePreview(workspace: .init(id: "w1", name: "Studio Nord"), role: "viewer",
                                                                    invitedBy: .init(id: nil, name: "Anna"), email: "nora@example.com")))
        #expect(locked.lockedEmail == "nora@example.com")
        #expect(bothLanguages { locked.roleTitle ?? "" } == (sv: "Läsare", en: "Viewer"))
    }

    // MARK: The server's answers

    @Test func theInviteCodesHaveTheAppsTextAndTheServerSaysItHasInvites() throws {
        for (code, key, status) in [("invite_not_found", "serverError.inviteNotFound", 404), ("invite_expired", "serverError.inviteExpired", 410),
                                    ("invite_used", "serverError.inviteUsed", 409), ("invite_role_not_allowed", "serverError.inviteRoleNotAllowed", 400),
                                    ("invite_email_mismatch", "serverError.inviteEmailMismatch", 403)] {
            let error = APIClient.serverError(Data(#"{"error":"English words","code":"\#(code)"}"#.utf8), status: status)
            let shown = bothLanguages { error.localizedDescription }
            #expect(shown == bothLanguages { L(key) }, "\(code)")
            #expect(!shown.sv.contains("English words"))
        }
        let info = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"invites":true}"#.utf8))
        #expect(info.invites == true)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"invites":"yes"}"#.utf8)).invites == nil)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data("{}".utf8)).invites == nil)
    }

    @Test func thePreviewSendsNoSessionAndTheTokenOnlyInTheBody() async throws {
        StubProtocol.setHandler({ request in
            let auth = request.value(forHTTPHeaderField: "Authorization")
            guard request.url?.path() == "/api/invites/preview", auth == nil,
                  request.url?.query()?.contains(InviteLinkTests.token) != true else { return (500, #"{"error":"wrong request"}"#) }
            return (200, #"{"data":{"workspace":{"id":"w1","name":"Studio Nord"},"role":"viewer","invitedBy":{"name":"Anna"},"expiresAt":"2026-11-27T10:00:00.000Z","email":null}}"#)
        }, host: "invite-preview")
        let api = APIClient(baseURL: URL(string: "http://invite-preview")!, tokenStore: NoTokenStore(), session: StubProtocol.session)
        let preview = try await api.previewInvite(token: Self.token)
        #expect(preview.workspace.name == "Studio Nord" && preview.role == "viewer" && preview.invitedBy.name == "Anna" && preview.email == nil)
        #expect(preview.expiresAt != nil)
    }

    @Test func aRegistrationWithALinkThatWasUsedIsNotEmailTaken() async throws {
        StubProtocol.setHandler({ _ in (409, #"{"error":"used","code":"invite_used"}"#) }, host: "invite-used")
        let api = APIClient(baseURL: URL(string: "http://invite-used")!, tokenStore: MemoryTokenStore(), session: StubProtocol.session)
        do {
            _ = try await api.register(email: "nora@example.com", password: "made-up 1234", name: "Nora", inviteToken: Self.token)
            Issue.record("expected a refusal")
        } catch APIError.server(status: 409, _, let answer) {
            #expect(answer?.code == "invite_used")
        }
        StubProtocol.setHandler({ _ in (409, #"{"error":"taken","code":"email_taken"}"#) }, host: "invite-taken")
        let taken = APIClient(baseURL: URL(string: "http://invite-taken")!, tokenStore: MemoryTokenStore(), session: StubProtocol.session)
        await #expect(throws: AccountError.emailTaken) {
            _ = try await taken.register(email: "nora@example.com", password: "made-up 1234", name: "Nora", inviteToken: Self.token)
        }
    }

    // MARK: The app

    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The scheme is declared where the build reads it (project.yml, which xcodegen writes into
    /// App/Info.plist), per configuration, and no entitlement was needed for it.
    @Test func theSchemeIsRegisteredInProjectYmlAndInfoPlistAndNoEntitlementChanged() throws {
        let yml = try String(contentsOf: Self.repo.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(yml.contains("CFBundleURLTypes:") && yml.contains("CFBundleURLSchemes: [$(FLIMMER_URL_SCHEME)]") && yml.contains("CFBundleURLName: com.brattoo.flimmer.invite"))
        let plistData = try Data(contentsOf: Self.repo.appendingPathComponent("App/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        let types = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
        #expect(types.count == 1)
        #expect(types.first?["CFBundleURLSchemes"] as? [String] == ["$(FLIMMER_URL_SCHEME)"], "the configuration's setting, not a fixed scheme")
        #expect(types.first?["CFBundleURLName"] as? String == "com.brattoo.flimmer.invite")
        let entitlements = try String(contentsOf: Self.repo.appendingPathComponent("Spark.entitlements"), encoding: .utf8)
        #expect(!entitlements.lowercased().contains("flimmer://") && !entitlements.contains("invite"))
    }

    /// FLIMMER_URL_SCHEME of the app target in each configuration of project.yml: the base (the
    /// Release build's) and every config that sets its own. Read line by line: the target's
    /// `settings:` → `base:` and `configs:` → `<Config>:`.
    static func urlSchemes() throws -> [String: String] {
        let yml = try String(contentsOf: repo.appendingPathComponent("project.yml"), encoding: .utf8)
        let lines = yml.components(separatedBy: "\n")
        guard let target = lines.firstIndex(of: "  Spark:"), let end = lines[(target + 1)...].firstIndex(where: { $0.hasPrefix("  ") && !$0.hasPrefix("   ") && $0.hasSuffix(":") }) else { return [:] }
        var found: [String: String] = [:]
        var section = ""
        for line in lines[target..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("      base:") { section = "Release" }
            else if line.hasPrefix("        "), !line.hasPrefix("         "), trimmed.hasSuffix(":"), !trimmed.contains(" ") { section = String(trimmed.dropLast()) }
            if trimmed.hasPrefix("FLIMMER_URL_SCHEME:") { found[section] = trimmed.dropFirst("FLIMMER_URL_SCHEME:".count).trimmingCharacters(in: .whitespaces) }
        }
        return found
    }

    /// Only Release registers flimmer://; Debug flimmer-debug://; the guest flimmer-guest://
    /// (Tools/guest-copy.sh changes it with the bundle id). The app's own idea of each sort's scheme agrees.
    @Test func eachConfigurationRegistersItsOwnSortsScheme() throws {
        let schemes = try Self.urlSchemes()
        #expect(schemes == ["Release": "flimmer", "Debug": "flimmer-debug"], "\(schemes)")
        #expect(InviteLink.scheme(for: .release) == schemes["Release"])
        #expect(InviteLink.scheme(for: .debug) == schemes["Debug"])
        let guest = try String(contentsOf: Self.repo.appendingPathComponent("Tools/guest-copy.sh"), encoding: .utf8)
        #expect(guest.contains("GUEST_URL_SCHEME=\"\(InviteLink.scheme(for: .guest))\""))
        #expect(guest.contains("guest_url_scheme \"$OUT/Contents/Info.plist\""), "the copy's scheme is changed with its bundle id")
        #expect(guest.contains("guest_url_schemes_are_guest \"$OUT/Contents/Info.plist\""), "and checked after signing")
        #expect(Set(InviteLink.schemes) == ["flimmer", "flimmer-debug", "flimmer-guest"])
        // The Debug build in this tree's DerivedData, when it was built after project.yml: its Info.plist has flimmer-debug.
        let built = Self.repo.appendingPathComponent("DerivedData/Build/Products/Debug/Flimmer.app/Contents/Info.plist")
        if let data = try? Data(contentsOf: built),
           let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let types = plist["CFBundleURLTypes"] as? [[String: Any]], let built = types.first?["CFBundleURLSchemes"] as? [String],
           built != ["flimmer"] {  // a build from before this change says flimmer: not this test's business
            #expect(built == ["flimmer-debug"])
        }
    }

    /// A build opens only its own sort's links; one of another sort is refused, and says which.
    @Test func aLinkOfAnotherSortIsRefusedAndSaysSo() throws {
        let release = Self.link("https://flimmer.example.com")
        let debug = release.replacingOccurrences(of: "flimmer://", with: "flimmer-debug://")
        let guest = release.replacingOccurrences(of: "flimmer://", with: "flimmer-guest://")
        #expect(try InviteLink.parse(release, kind: .release).get().server.host == "flimmer.example.com")
        #expect(InviteLink.parse(debug, kind: .release) == .failure(.otherKind(link: "flimmer-debug", own: "flimmer")))
        #expect(InviteLink.parse(guest, kind: .release) == .failure(.otherKind(link: "flimmer-guest", own: "flimmer")))
        #expect(InviteLink.parse(release, kind: .debug) == .failure(.otherKind(link: "flimmer", own: "flimmer-debug")))
        #expect(InviteLink.parse(guest, kind: .debug) == .failure(.otherKind(link: "flimmer-guest", own: "flimmer-debug")))
        #expect(try InviteLink.parse(debug, kind: .debug).get().token == Self.token)
        #expect(try InviteLink.parse(guest, kind: .guest).get().token == Self.token)
        #expect(InviteLink.parse(debug.uppercased().replacingOccurrences(of: Self.token.uppercased(), with: Self.token), kind: .release)
                == .failure(.otherKind(link: "flimmer-debug", own: "flimmer")), "in capitals too")
        // Another sort's link is an invite link (the sign-in card and the URL handler take it, to say why not).
        #expect(InviteLink.looksLikeInviteLink(debug) && InviteLink.looksLikeInviteLink(guest))
        let debugURL = try #require(URL(string: debug))
        #expect(InviteLink.isInviteScheme(debugURL) && !InviteLink.isInviteScheme(URL(string: "https://flimmer.example.com")!))
        // The words name both schemes and nothing of the token, in both languages.
        let texts = bothLanguages { InviteLinkProblem.otherKind(link: "flimmer-debug", own: "flimmer").localizedDescription }
        for text in [texts.sv, texts.en] {
            #expect(text.contains("flimmer-debug://") && text.contains("flimmer://") && !text.contains(Self.token))
        }
        #expect(texts.sv != texts.en)
    }

    /// The link Invite… copies has the scheme of the sort the server expects: flimmer:// for a
    /// real (https) server from any build, the build's own only for a test server on 127.0.0.1.
    @Test func theCopiedLinkHasTheSchemeTheServerExpects() throws {
        let real = URL(string: "https://flimmer.example.com")!, test = URL(string: "http://127.0.0.1:3001")!
        for kind in SiblingKind.allCases {
            #expect(InviteLink.make(server: real, token: Self.token, allowsLoopbackHTTP: true, kind: kind)?.scheme == "flimmer", "\(kind)")
        }
        #expect(InviteLink.make(server: test, token: Self.token, allowsLoopbackHTTP: true, kind: .debug)?.scheme == "flimmer-debug")
        #expect(InviteLink.make(server: test, token: Self.token, allowsLoopbackHTTP: true, kind: .guest)?.scheme == "flimmer-guest")
        #expect(InviteLink.make(server: test, token: Self.token, allowsLoopbackHTTP: false, kind: .release) == nil, "a release makes none for http")
        // What a build makes, it opens.
        let made = try #require(InviteLink.make(server: test, token: Self.token, allowsLoopbackHTTP: true, kind: .debug))
        #expect(try InviteLink.parse(made.absoluteString, allowsLoopbackHTTP: true, kind: .debug).get().server == test)
    }

    /// Nothing that handles a link logs it: no Logger, os_log or print in the views and the open handler.
    @Test func noCodeThatHandlesALinkLogsIt() throws {
        let views = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/Session/InviteLinkViews.swift"), encoding: .utf8)
        for word in ["Logger", "os_log", "print(", "NSLog", "log."] { #expect(!views.contains(word), "\(word)") }
        let app = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/SparkApp.swift"), encoding: .utf8)
        // Opened URLs go through one router, which logs nothing; the app's only
        // line about them is a refused package's sender, and the delegate's handler logs nothing.
        let open = try #require(AppSource.body(of: "func application(_ application: NSApplication, open urls: [URL])", in: app))
        #expect(!open.contains("Logger"), "the delegate's open handler logs nothing")
        let router = try String(contentsOf: Self.repo.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/OpenedURLRouter.swift"), encoding: .utf8)
        for word in ["Logger", "os_log", "print(", "NSLog"] { #expect(!router.contains(word), "\(word)") }
        let shared = try #require(AppSource.body(of: "extension OpenedURLRouter", in: app))
        let interpolations = shared.components(separatedBy: "\\(").dropFirst().map { $0.prefix(while: { $0 != "," && $0 != ")" }) }
        #expect(interpolations.map(String.init) == ["sender ?? \"?\"", "SiblingKind.current.rawValue"], "only the sender and Flimmer's sort are logged: \(interpolations)")
        let kit = try String(contentsOf: Self.repo.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Workspace/Invites.swift"), encoding: .utf8)
        for word in ["Logger", "os_log", "print(", "NSLog"] { #expect(!kit.contains(word), "\(word)") }
    }
}
