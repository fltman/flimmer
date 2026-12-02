import Foundation
import Testing
import CoreGraphics
@testable import SparkKit

// Which uploads tell the server not to analyse them (`autoAnalyze=0` on `POST /api/assets/upload`),
// and where the app says that a server analyses new pictures by itself. A server whose owner
// set AUTO_ANALYZE_UPLOADS=true pays one vision call per analysed picture.
//
// Everything runs against fakes: no server, and nothing that could reach a provider.

@Suite(.temporaryFolders) struct AutoAnalyzeUploadTests {
    private func png() throws -> URL {
        let dir = TestTemp.folder("auto-analyze")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("bild.png")
        try encodedImage(.png, width: 40, height: 20, red: 0.4).write(to: file)
        return file
    }

    // MARK: The rule

    @Test func aVersionDeclinesAndNewMaterialLeavesItToTheServer() {
        #expect(AssetUploadKind.version.fields == ["autoAnalyze": "0"])
        #expect(AssetUploadKind.newMaterial.fields.isEmpty, "no value turns analysis on: the field is only ever sent as 0")
        #expect(AssetUploadKind.newMaterial(from: .user) == .newMaterial)
        #expect(AssetUploadKind.newMaterial(from: .agent(allowPaid: true)) == .newMaterial)
        #expect(AssetUploadKind.newMaterial(from: .agent(allowPaid: false)) == .version)
    }

    // MARK: Versions: linked saves and "Hämta in"

    /// "Redigera i Glimmer" and "Redigera i Photoshop" upload each save with exactly this call
    /// (`SiblingEditController.uploadVersion`, `PhotoshopLinkController`), and so will a caller
    /// that says nothing about what its upload is.
    @Test func aSaveFromALinkedEditTellsTheServerNotToAnalyseIt() async throws {
        let server = FakeAssetServer()
        let api = server.api("aa-linked-save")
        let copy = try png()
        for _ in 0..<3 { _ = try await api.upload(files: [copy], workspaceId: "w", projectId: "p") }
        #expect(server.uploadAutoAnalyze == ["0", "0", "0"], "every ⌘S in the other app")
        _ = try await api.upload(files: [copy], workspaceId: "w", projectId: "p", as: .version)
        #expect(server.uploadAutoAnalyze.last == "0")
    }

    /// The whole path of a save: the upload, then the version on the original asset.
    @MainActor
    @Test func aRecordedVersionCostsNoAnalysis() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: "/uploads/user/original.png")
        let api = server.api("aa-version")
        let node = CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300,
                              data: ["url": "/uploads/user/original.png", "assetId": "A"])
        let canvas = CanvasModel(nodes: [node])
        let versions = await LinkedImageVersions.link(node, editedIn: "glimmer", api: api, canvas: canvas,
                                                      originalSize: CGSize(width: 40, height: 20), projectId: "p")
        let url = try #require(try await api.upload(files: [try png()], workspaceId: "w", projectId: "p").first?.url)
        _ = await versions.record(uploadedURL: url, size: CGSize(width: 40, height: 20))
        #expect(server.versions(of: "A").count == 2)
        #expect(server.uploadAutoAnalyze == ["0"])
        // Nothing else the version path calls is an upload.
        #expect(server.requests.filter { $0 == "POST /api/assets/upload" }.count == 1)
    }

    // "Hämta in" of an unreturned edit: `UnreturnedEditReturnTests.aPictureComesBackAsANewVersionInOneUndoStep`
    // (LinkedEditCopiesTests.swift) checks the same field on its upload.

    // MARK: New material: the user's own files

    @Test func aDropByTheUserLeavesTheServersSettingInCharge() async throws {
        let server = FakeAssetServer()
        let api = server.api("aa-drop")
        let file = try png()
        // `ProjectSession.uploadFiles` (a drop from Finder) and takes added from files.
        _ = try await api.upload(files: [file, file], workspaceId: "w", projectId: "p", as: .newMaterial(from: .user))
        _ = try await api.upload(files: [file], workspaceId: "w", projectId: "p", as: .newMaterial)
        #expect(server.uploadAutoAnalyze == [nil, nil], "no autoAnalyze field at all")
    }

    // MARK: The agent API

    @Test func anAgentUploadWithoutAllowPaidDeclinesWhateverTheRequestSays() async throws {
        let server = FakeAssetServer()
        let api = server.api("aa-agent")
        let file = try png()
        // What an agent's request can carry: nothing, false, and things that are not `true`.
        let refused: [[String: JSONValue]] = [[:], ["allowPaid": false], ["allowPaid": "true"], ["allowPaid": 1], ["allowPaid": .null]]
        for params in refused {
            #expect(PaidActionOrigin.agent(request: params) == .agent(allowPaid: false))
            _ = try await api.upload(files: [file], workspaceId: "w", projectId: "p", as: .newMaterial(from: .agent(request: params)))
        }
        #expect(server.uploadAutoAnalyze == Array(repeating: "0", count: refused.count))
    }

    @Test func anAgentUploadWithAllowPaidFollowsTheServersSetting() async throws {
        let server = FakeAssetServer()
        let api = server.api("aa-agent-paid")
        // Against the fake only: nothing here can reach a server that analyses.
        _ = try await api.upload(files: [try png()], workspaceId: "w", projectId: "p",
                                 as: .newMaterial(from: .agent(request: ["allowPaid": true])))
        #expect(server.uploadAutoAnalyze == [nil])
    }

    /// A batch has `allowPaid` at its top. A step whose operation takes `allowPaid` without
    /// being a paid operation (an upload that does less without it) gets the batch's.
    @Test func aBatchHandsItsAllowPaidToAStepThatTakesIt() async throws {
        let drop = AgentOperation("test.drop", .POST, "/api/v1/test/drop", summary: "Uploads files.",
                                  params: [AgentParam("paths", .array, required: true, "Files."), AgentParam("allowPaid", .boolean, "Lets the server analyse.")],
                                  example: .init(path: "/api/v1/test/drop", body: #"{"paths":["/a.png"]}"#, response: "{}"))
        actor Seen { var origins: [PaidActionOrigin] = []; func add(_ o: PaidActionOrigin) { origins.append(o) } }
        let seen = Seen()
        let api = AgentAPI(port: 9002, operations: AgentOperations.all + [drop]) { op, params in
            if op.name == drop.name { await seen.add(.agent(request: params)) }
            return .object([:])
        }
        func run(_ body: String) async -> Int {
            await api.handle(AgentHTTPRequest(method: "POST", target: "/api/v1/batch", path: "/api/v1/batch", query: [:],
                                              headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"], body: Data(body.utf8))).status
        }
        let step = #"{"op":"test.drop","params":{"paths":["/a.png"]}}"#
        #expect(await run(#"{"steps":[\#(step)]}"#) == 200)
        #expect(await run(#"{"steps":[\#(step)],"allowPaid":false}"#) == 200)
        #expect(await run(#"{"steps":[\#(step)],"allowPaid":true}"#) == 200)
        #expect(await seen.origins == [.agent(allowPaid: false), .agent(allowPaid: false), .agent(allowPaid: true)])
        // Inside a step it is still refused, and nothing runs.
        #expect(await run(#"{"steps":[{"op":"test.drop","params":{"paths":["/a.png"],"allowPaid":true}}]}"#) != 200)
        #expect(await seen.origins.count == 3)
        // On its own, the operation reads its own field.
        let alone = await api.handle(AgentHTTPRequest(method: "POST", target: drop.path, path: drop.path, query: [:],
                                                      headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"],
                                                      body: Data(#"{"paths":["/a.png"],"allowPaid":true}"#.utf8)))
        #expect(alone.status == 200)
        #expect(await seen.origins.last == .agent(allowPaid: true))
    }

    // MARK: Sibling results

    /// The cover that comes back from Glimmer is made of what the project has (the episode's
    /// title and the waveform of its sound): a derivative, never analysed, whoever started the
    /// round trip. This is the upload `CoverImporter.importCover` makes through the app's client.
    /// (Jämmer's result is sound: `audio/upload`, which no server analyses.)
    @Test func aCoverFromGlimmerTellsTheServerNotToAnalyseIt() async throws {
        let server = FakeAssetServer()
        let api = server.api("aa-cover")
        let uploaded = try await api.uploadCover(try png(), workspaceId: "w", projectId: "p")
        #expect(uploaded.url == "/uploads/user/upload-1.png" && uploaded.assetId == "upload-asset-1")
        #expect(server.uploadAutoAnalyze == ["0"])
    }
}

@Suite struct ServerInfoTests {
    private func account(_ body: String, host: String) async throws -> SignedInAccount {
        StubProtocol.setHandler({ r in r.url?.path() == "/api/auth/me" ? (200, body) : (404, #"{"error":"Not found"}"#) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return try await api.account()
    }

    private let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#

    @Test func theSignedInAnswerSaysWhetherTheServerAnalyses() async throws {
        let on = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true}}"#, host: "si-on")
        #expect(on.user.name == "Anna" && on.server == ServerInfo(autoAnalyze: true))
        let off = try await account(#"{"data":\#(user),"server":{"autoAnalyze":false}}"#, host: "si-off")
        #expect(off.server?.autoAnalyze == false)
    }

    @Test func anOlderServerSaysNothingAndTheSessionStillStarts() async throws {
        let old = try await account(#"{"data":\#(user)}"#, host: "si-old")
        #expect(old.user.id == "u1" && old.server == nil)
        // Nothing odd in `server` may stop the sign-in or be read as "on".
        for (i, odd) in [#""yes""#, "null", "[true]", "{}", #"{"autoAnalyze":"true"}"#, #"{"autoAnalyze":1}"#, #"{"autoAnalyze":null}"#].enumerated() {
            let answer = try await account(#"{"data":\#(user),"server":\#(odd)}"#, host: "si-odd-\(i)")
            #expect(answer.user.id == "u1", "\(odd)")
            #expect(answer.server?.autoAnalyze == nil, "\(odd)")
        }
    }

    @Test func theSettingsLineAppearsOnlyWhenTheServerSaysSo() {
        let on = ServerInfo(autoAnalyze: true)
        #expect(AutoAnalyzeNotice.isShown(server: on, isLocal: false, signedIn: true))
        #expect(!AutoAnalyzeNotice.isShown(server: ServerInfo(autoAnalyze: false), isLocal: false, signedIn: true))
        #expect(!AutoAnalyzeNotice.isShown(server: ServerInfo(autoAnalyze: nil), isLocal: false, signedIn: true), "an older server")
        #expect(!AutoAnalyzeNotice.isShown(server: nil, isLocal: false, signedIn: true), "an older server")
        #expect(!AutoAnalyzeNotice.isShown(server: on, isLocal: true, signedIn: true), "local mode: the helper has it off")
        #expect(!AutoAnalyzeNotice.isShown(server: on, isLocal: false, signedIn: false))
    }

    /// The operator's explicit choice, off by default (2026-11-19): nothing the
    /// app reads or starts turns it on, and nothing is said until a server says it is on.
    @Test func itIsOffByDefault() async throws {
        #expect(ServerInfo().autoAnalyze == nil && ServerInfo().autoAnalyzeBy == nil)
        #expect(!AutoAnalyzeNotice.isShown(server: ServerInfo(), isLocal: false, signedIn: true), "a server that says nothing")
        let silent = try await account(#"{"data":\#(user),"server":{"structureTrash":true}}"#, host: "si-default")
        #expect(silent.server?.autoAnalyze == nil && silent.server?.autoAnalyzeBy == nil)
        #expect(!AutoAnalyzeNotice.isShown(server: silent.server, isLocal: false, signedIn: true))
        // A service named without `autoAnalyze: true` does not turn the line on.
        let named = try await account(#"{"data":\#(user),"server":{"autoAnalyzeBy":{"service":"OpenRouter","modelName":"Gemini 2.5 Flash","price":null}}}"#, host: "si-named")
        #expect(named.server?.autoAnalyzeBy != nil && !AutoAnalyzeNotice.isShown(server: named.server, isLocal: false, signedIn: true))
        // The app's own helper (local mode) is started with it off: LocalModeTests reads FLIMMER's
        // environment, and the default of an upload kind that is not new material is `autoAnalyze=0`.
        #expect(AssetUploadKind.version.fields == ["autoAnalyze": "0"])
    }

    @Test func theAnswerSaysWhereThePicturesGoAndAtWhatPrice() async throws {
        let on = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"serviceId":"openrouter","service":"OpenRouter","model":"google/gemini-2.5-flash","modelName":"Gemini 2.5 Flash","price":null}}}"#, host: "si-by")
        #expect(on.server == ServerInfo(autoAnalyze: true, autoAnalyzeBy: AutoAnalyzeService(service: "OpenRouter", modelName: "Gemini 2.5 Flash")))
        let priced = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"service":"S","modelName":"M","price":{"amount":0.04,"currency":"USD","per":"image","source":"https://example.test/p","asOf":"2026-11-19"}}}}"#, host: "si-priced")
        #expect(priced.server?.autoAnalyzeBy?.price?.amount == 0.04)
        // Odd values: no service (the line says it is not named), never a failed sign-in.
        for (i, odd) in [#""OpenRouter""#, "{}", #"{"service":"","modelName":"M"}"#, #"{"service":"S"}"#, "null"].enumerated() {
            let answer = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":\#(odd)}}"#, host: "si-by-odd-\(i)")
            #expect(answer.server?.autoAnalyze == true && answer.server?.autoAnalyzeBy == nil, "\(odd)")
        }
        // A price that cannot be read is an unknown price, the service is kept.
        let badPrice = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"service":"S","modelName":"M","price":"cheap"}}}"#, host: "si-by-badprice")
        #expect(badPrice.server?.autoAnalyzeBy == AutoAnalyzeService(service: "S", modelName: "M"))
    }

    @Test func theTextSaysWhereEveryPictureGoesThatItCostsMoneyAndThePrice() {
        let unknown = ServerInfo(autoAnalyze: true, autoAnalyzeBy: AutoAnalyzeService(service: "OpenRouter", modelName: "Gemini 2.5 Flash"))
        let known = ServerInfo(autoAnalyze: true, autoAnalyzeBy: AutoAnalyzeService(service: "fal.ai", modelName: "Vision",
            price: ListedPrice(amount: 0.04, per: "image", source: "https://example.test/p", asOf: "2026-11-19")))
        let unnamed = ServerInfo(autoAnalyze: true)
        Localization.$override.withValue(.swedish) {
            #expect(AutoAnalyzeNotice.title(unknown) == "Den här servern analyserar nya bilder automatiskt: varje bild som laddas upp eller genereras skickas då till OpenRouter (Gemini 2.5 Flash) och kostar pengar.")
            #expect(AutoAnalyzeNotice.price(unknown) == "Pris per bild: okänt pris.")
            #expect(AutoAnalyzeNotice.projectLine(unknown) == "Automatisk bildanalys är på: varje bild som laddas upp eller genereras skickas till OpenRouter (Gemini 2.5 Flash) och kostar pengar (okänt pris per bild).")
            #expect(AutoAnalyzeNotice.priceText(known.autoAnalyzeBy) == "ca $0,04")
            #expect(AutoAnalyzeNotice.projectLine(unnamed).contains("en AI-tjänst som servern inte namnger"))
            #expect(AutoAnalyzeNotice.projectLine(unnamed).contains("okänt pris per bild"))
            #expect(AutoAnalyzeNotice.detail.hasPrefix("Det betalas med serverns nyckel. En arbetsytas egen nyckel används bara om"))
        }
        Localization.$override.withValue(.english) {
            #expect(AutoAnalyzeNotice.title(unknown) == "This server analyzes new images automatically: every image that is uploaded or generated is then sent to OpenRouter (Gemini 2.5 Flash) and costs money.")
            #expect(AutoAnalyzeNotice.price(unknown) == "Price per image: unknown price.")
            #expect(AutoAnalyzeNotice.projectLine(unknown) == "Automatic image analysis is on: every image that is uploaded or generated is sent to OpenRouter (Gemini 2.5 Flash) and costs money (unknown price per image).")
            #expect(AutoAnalyzeNotice.projectLine(unnamed).contains("an AI service the server does not name"))
        }
        // A price per megapixel or token is not one price per picture: unknown.
        let perToken = AutoAnalyzeService(service: "S", modelName: "M", price: ListedPrice(amount: 0.01, per: "megapixel", source: "x", asOf: nil))
        #expect(AutoAnalyzeNotice.priceText(perToken) == L("autoAnalyze.price.unknown"))
        #expect(AutoAnalyzeNotice.accessibilityLabel(unknown) == "\(AutoAnalyzeNotice.title(unknown)) \(AutoAnalyzeNotice.price(unknown)) \(AutoAnalyzeNotice.detail)")
    }

    /// Whose key (videoproducer workspace-keys.ts rule 4): the server's; the workspace's own
    /// only by its owner's or administrator's choice; or none, and then nothing is analysed.
    @Test func theTextsSayWhoseKeyAndThatNothingIsAnalysedWithoutOne() async throws {
        let answer = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"service":"OpenRouter","modelName":"Gemini 2.5 Flash","price":null,"key":"none","ownKeyByChoice":true}}}"#, host: "si-key-none")
        #expect(answer.server?.autoAnalyzeBy?.key == .noKey)
        let withKey = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"service":"OpenRouter","modelName":"Gemini 2.5 Flash","key":"server"}}}"#, host: "si-key-server")
        #expect(withKey.server?.autoAnalyzeBy?.key == .server)
        let odd = try await account(#"{"data":\#(user),"server":{"autoAnalyze":true,"autoAnalyzeBy":{"service":"S","modelName":"M","key":"everyone"}}}"#, host: "si-key-odd")
        #expect(odd.server?.autoAnalyzeBy == AutoAnalyzeService(service: "S", modelName: "M"), "an unknown key is not said, the service is kept")
        let by = AutoAnalyzeService(service: "OpenRouter", modelName: "Gemini 2.5 Flash", key: .noKey)
        let server = ServerInfo(autoAnalyze: true, autoAnalyzeBy: by)
        Localization.$override.withValue(.swedish) {
            #expect(AutoAnalyzeNotice.noServerKeyLine(server) == "Servern har ingen egen nyckel till OpenRouter: ingen bild analyseras och inget debiteras, utom i en arbetsyta vars ägare eller administratör har valt att använda arbetsytans egen nyckel.")
            #expect(AutoAnalyzeNotice.noServerKeyLine(ServerInfo(autoAnalyze: true, autoAnalyzeBy: AutoAnalyzeService(service: "OpenRouter", modelName: "M", key: .server))) == nil)
            #expect(AutoAnalyzeNotice.noServerKeyLine(ServerInfo(autoAnalyze: true)) == nil, "a server that does not say")
            #expect(AutoAnalyzeNotice.projectLine(server, workspace: WorkspaceAutoAnalysis(on: true, ownKey: false, key: .server))
                    == "Automatisk bildanalys är på: varje bild som laddas upp eller genereras skickas till OpenRouter (Gemini 2.5 Flash) och kostar pengar (okänt pris per bild), på serverns nyckel.")
            #expect(AutoAnalyzeNotice.projectLine(server, workspace: WorkspaceAutoAnalysis(on: true, ownKey: true, key: .workspace)).hasSuffix("på arbetsytans egen nyckel."))
            #expect(AutoAnalyzeNotice.projectLine(server, workspace: WorkspaceAutoAnalysis(on: true, ownKey: false, key: .noKey))
                    == "Automatisk bildanalys är på, men servern har ingen nyckel till OpenRouter och arbetsytan har inte valt sin egen: ingen bild analyseras och inget debiteras.")
        }
        Localization.$override.withValue(.english) {
            #expect(AutoAnalyzeNotice.projectLine(server, workspace: WorkspaceAutoAnalysis(key: .noKey))
                    == "Automatic image analysis is on, but the server has no key for OpenRouter and the workspace has not chosen its own: no image is analyzed and nothing is charged.")
            #expect(AutoAnalyzeNotice.projectLine(server, workspace: WorkspaceAutoAnalysis(key: .server)).hasSuffix("on the server’s key."))
            #expect(AutoAnalyzeNotice.noServerKeyLine(server)?.hasPrefix("The server has no key of its own for OpenRouter") == true)
        }
        #expect(AutoAnalyzeNotice.projectLineWarns(WorkspaceAutoAnalysis(key: .noKey)))
        #expect(!AutoAnalyzeNotice.projectLineWarns(WorkspaceAutoAnalysis(key: .server)) && !AutoAnalyzeNotice.projectLineWarns(nil))
    }

    /// The workspace's settings say it, off by default; an odd value never stops them from being read.
    @Test func theWorkspacesSettingsSayWhoseKeyAndThePatchSendsTheChoiceOnlyWhenMade() throws {
        func settings(_ analysis: String) throws -> WorkspaceSettings {
            try JSONDecoder().decode(WorkspaceSettings.self, from: Data(#"{"name":"A","autoAnalysis":\#(analysis)}"#.utf8))
        }
        #expect(try settings(#"{"on":true,"ownKey":false,"key":"server"}"#).autoAnalysis == WorkspaceAutoAnalysis(on: true, ownKey: false, key: .server))
        #expect(try settings(#"{"on":true,"ownKey":true,"key":"workspace"}"#).autoAnalysis?.key == .workspace)
        #expect(try settings(#"{"on":true,"ownKey":false,"key":"none"}"#).autoAnalysis?.key == .noKey)
        for odd in [#""yes""#, "[1]", #"{"ownKey":"true","key":7}"#] {
            let read = try settings(odd)
            #expect(read.name == "A" && read.autoAnalysis?.ownKey == nil && read.autoAnalysis?.key == nil, "\(odd)")
        }
        #expect(try JSONDecoder().decode(WorkspaceSettings.self, from: Data(#"{"name":"A"}"#.utf8)).autoAnalysis == nil, "an older server")
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(WorkspaceSettingsPatch(autoAnalyzeOwnKey: true)), as: UTF8.self) == #"{"autoAnalyzeOwnKey":true}"#)
        #expect(!String(decoding: try encoder.encode(WorkspaceSettingsPatch(name: "B")), as: UTF8.self).contains("autoAnalyzeOwnKey"))
    }
}
