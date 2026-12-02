import Foundation
import Testing
@testable import SparkKit

/// The register of what Flimmer may need installed (`Resources/requirements.json`): that it is
/// there, and that it says what was decided.
@Suite struct RequirementsTests {
    static func item(_ id: String) throws -> JSONValue { try #require(Requirements.item(id), "no entry \(id)") }

    @Test func theRegisterLoadsWithUniqueIds() {
        let ids = Requirements.ids
        #expect(ids.count == 14, "\(ids)")
        #expect(Set(ids).count == ids.count, "an id twice")
        #expect(Requirements.allItems.count == ids.count, "an entry without an id")
    }

    @Test func localModeNeedsNothingInstalled() {
        #expect(Requirements.localMode["needsNothingInstalled"] == .bool(true))
        let bundled = Requirements.localMode["bundled"]
        guard case .array(let parts)? = bundled else { Issue.record("no bundled"); return }
        let names = parts.compactMap { $0["name"]?.stringValue }
        #expect(names.contains("Node.js"))
    }

    @Test func theDecisionsAreInTheData() throws {
        // Node 26.13.1, with the lock file's range only as information (F3).
        let node = try Self.item("node")
        #expect(node["source"]?["version"] == .string("v26.13.1"))
        #expect(node["source"]?["versionNote"]?.stringValue?.contains(">=20.16.0 <21 || >=22.3.0") == true)
        // Postgres by image and digest; 17 and 18 not tried (F4).
        let pg = try Self.item("postgres-docker")
        #expect(pg["source"]?["image"] == .string("postgres:16.16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857"))
        #expect(pg["source"]?["notTried"]?.stringList == ["PostgreSQL 17", "PostgreSQL 18"])
        #expect(try Self.item("postgres-distro")["source"]?["notTried"]?.stringList == ["PostgreSQL 17", "PostgreSQL 18"])
        // Docker: an option, no SPDX licence, and the paid subscription said with its source.
        let docker = try Self.item("docker-desktop")
        #expect(docker["required"] == .bool(false))
        #expect(docker["license"]?["spdx"] == .null)
        let note = docker["license"]?["note"]?.stringValue ?? ""
        #expect(note.contains("paid subscription") && note.contains("larger organizations") && note.contains("https://docs.docker.com/subscription/desktop-license/"))
        // ffmpeg: 8.0 at least, 8.0.1 and 8.1.3 tried, Homebrew's build GPL and the user's.
        let ffmpeg = try Self.item("ffmpeg")
        #expect(ffmpeg["source"]?["minVersion"] == .string("8.0"))
        #expect(ffmpeg["source"]?["tried"]?.stringList?.map { String($0.prefix(5)) } == ["8.0.1", "8.1.3"])
        let homebrew = ffmpeg["source"]?["variants"]?["homebrew"]?.stringValue ?? ""
        #expect(homebrew.contains("GPL") && homebrew.contains("installed by the user"))
        for distro in ["ubuntu", "fedora", "debian"] { #expect(ffmpeg["source"]?["variants"]?[distro]?.stringValue != nil, "\(distro)") }
        // Ollama and qwen3: Debug only, with the label.
        for id in ["ollama", "ollama-qwen3-8b"] {
            let entry = try Self.item(id)
            #expect(entry["debugOnly"] == .bool(true), "\(id)")
            #expect(entry["label"] == .string("hidden in release; qwen3-8b evaluated 77 %, not approved"), "\(id)")
        }
    }

    /// bcrypt's and canvas's prebuilt binaries: the sums the server's image checks after npm ci
    /// are in the register, said to be our own observation, and amd64 has none (part 7).
    @Test func theBuiltBinariesSumsAreTheServersAndOurOwn() throws {
        let source = try #require(try Self.item("server-npm-packages")["source"])
        let arm64 = try #require(source["builtBinaries"]?["linux-arm64"])
        let bcrypt = try #require(arm64["node_modules/bcrypt/lib/binding/napi-v3/bcrypt_lib.node"]?.stringValue)
        let canvas = try #require(arm64["node_modules/canvas/build/Release/canvas.node"]?.stringValue)
        #expect(bcrypt == "423d7690a2f5cd1d1bb7dacdc15526e117211c1afc7b5385ff27ef7729ab53af")
        #expect(canvas == "a9facc278d4334a178ccea2af4333435e0a04237c9983f5da808e578b9f71556")
        #expect(source["builtBinaries"]?["linux-amd64"] == .null, "amd64 is not read")
        let note = source["builtBinariesNote"]?.stringValue ?? ""
        #expect(note.contains("OUR OWN OBSERVATION and not the sources'") && note.contains("stops the build"))
        #expect(note.contains("To review: bcrypt"))
        // The server's script has the same sums.
        guard let checkout = Self.serverCheckout else { return }
        let script = try String(contentsOf: checkout.appendingPathComponent("server/scripts/check-native-sums.sh"), encoding: .utf8)
        #expect(script.contains("bcrypt_sum=\(bcrypt)") && script.contains("canvas_sum=\(canvas)"))
    }

    // MARK: GET /api/v1/requirements and the guide (part 2)

    static func get(_ api: AgentAPI, _ target: String) async throws -> (Int, JSONValue) {
        let request = AgentHTTPRequest(method: "GET", target: target, path: target, headers: ["Host": "127.0.0.1:9002"])
        let response = await api.handle(request)
        return (response.status, try JSONDecoder().decode(JSONValue.self, from: response.body))
    }

    static func api(_ build: Requirements.Build, installed: AgentAPI.Installed? = nil) -> AgentAPI {
        AgentAPI(port: 9002, perform: { op, _ in
            Issue.record("\(op.name) reached the app: requirements.list is answered by the API itself")
            return .null
        }, requirementsBuild: build, installed: installed)
    }

    static func ids(_ listing: JSONValue) -> [String] {
        guard case .array(let items)? = listing["items"] else { return [] }
        return items.compactMap { $0["id"]?.stringValue }
    }

    @Test func aReleaseListsOnlyWhatItCanUseAndDebugEverything() async throws {
        let (status, release) = try await Self.get(Self.api(.release), "/api/v1/requirements")
        #expect(status == 200)
        #expect(release["build"] == .string("release"))
        #expect(!Self.ids(release).contains("ollama") && !Self.ids(release).contains("ollama-qwen3-8b"))
        #expect(Self.ids(release).count == 12)
        #expect(release["localMode"]?["needsNothingInstalled"] == .bool(true))
        let (_, debug) = try await Self.get(Self.api(.debug), "/api/v1/requirements")
        #expect(Self.ids(debug) == Requirements.ids)
        #expect(debug["build"] == .string("debug"))
    }

    @Test func eachItemSaysWhetherItIsInstalledAndWhere() async throws {
        let api = Self.api(.release, installed: { ["photoshop": .init(installed: true, version: "27.1")] })
        let (_, listing) = try await Self.get(api, "/api/v1/requirements")
        guard case .array(let items)? = listing["items"] else { Issue.record("no items"); return }
        let byId = Dictionary(uniqueKeysWithValues: items.compactMap { item in item["id"]?.stringValue.map { ($0, item) } })
        #expect(byId["photoshop"]?["installed"] == .bool(true))
        #expect(byId["photoshop"]?["installedVersion"] == .string("27.1"))
        #expect(byId["photoshop"]?["on"] == .string("mac"))
        // On the server's computer: Flimmer cannot tell.
        #expect(byId["ffmpeg"]?["installed"] == .null)
        #expect(byId["ffmpeg"]?["installedVersion"] == .null)
        #expect(byId["ffmpeg"]?["on"] == .string("server"))
        for item in items {
            for key in ["id", "name", "kind", "neededBy", "required", "installed", "installedVersion", "sizeBytes", "license", "source", "install", "where", "remove", "modes", "debugOnly", "on"] {
                #expect(item[key] != nil, "\(item["id"]?.stringValue ?? "?") has no \(key)")
            }
            #expect(item["install"]?["how"] == .string("by_user"))
        }
    }

    @Test func theOperationIsListedAndOnlyReads() throws {
        let op = try #require(AgentOperations.named("requirements.list"))
        #expect(op.method == .GET && op.path == "/api/v1/requirements" && !op.paid && op.requires == .nothing)
        #expect(!AgentOperations.all.contains { $0.name.hasPrefix("requirements.") && $0.method != .GET }, "no operation installs anything")
    }

    @Test func theGuideHasTheSectionAndItsRules() {
        let release = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .release)
        #expect(release.contains("## What Flimmer may need installed"))
        #expect(release.contains("**Work on This Mac (local mode) needs nothing installed.**"))
        #expect(release.contains("**The API never starts a download or an installation.**"))
        #expect(release.contains("run a step only after the user said yes to it"))
        #expect(release.contains("Never `curl … | sh`, never `sudo` without the reason the step gives, and never turn off\n   Gatekeeper"))
        for id in Requirements.listed(.release).compactMap({ $0["id"]?.stringValue }) { #expect(release.contains("### `\(id)`:"), "\(id)") }
        #expect(!release.contains("ollama-qwen3-8b") && !release.contains("### `ollama`"), "a release's guide has no Debug-only entry")
        let debug = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .debug)
        #expect(debug.contains("### `ollama-qwen3-8b`:") && debug.contains("**Debug only: hidden in release; qwen3-8b evaluated 77 %, not approved.**"))
    }

    // MARK: requirement in the errors (part 3)

    /// The server's checkout (`VP`, `../videoproducer`, `~/Projekt/videoproducer`), when there is one.
    static var serverCheckout: URL? {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }
    }

    /// Every id the server can put in `requirement` (its `lib/requirements.json`) is an entry of
    /// the register, and every code it gives one to is a code the app knows (the series' rule: "an error
    /// with `requirement` without an entry fails the register").
    @Test func everyRequirementTheServerNamesHasAnEntry() throws {
        guard let checkout = Self.serverCheckout,
              let data = try? Data(contentsOf: checkout.appendingPathComponent("server/src/lib/requirements.json")) else { return }
        let ids = try JSONDecoder().decode([String: [String: String]].self, from: data)
        let byCode = try #require(ids["byCode"]), localModels = try #require(ids["localModels"])
        let known = Set(Requirements.ids)
        for (code, id) in byCode {
            #expect(known.contains(id), "\(code) names \(id), which has no entry")
            #expect(ServerErrorCode(rawValue: code) != nil, "\(code) is not a code the app knows")
        }
        for (model, id) in localModels { #expect(known.contains(id), "\(model) names \(id), which has no entry") }
        #expect(byCode["needs_ffmpeg"] == "ffmpeg" && byCode["comfyui_not_connected"] == "comfyui" && byCode["model_unavailable"] == "ollama")
    }

    @Test func theAppReadsRequirementAndPassesItToAnAgent() throws {
        let error = APIClient.serverError(Data(#"{"error":"Rendering needs ffmpeg …","code":"needs_ffmpeg","requirement":"ffmpeg"}"#.utf8), status: 501)
        guard case APIError.server(_, _, let answer?) = error else { Issue.record("no answer"); return }
        #expect(answer.requirement == "ffmpeg")
        let agent = AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error)
        #expect(agent.json["error"]?["requirement"] == .string("ffmpeg"))
        #expect(agent.json["error"]?["serverCode"] == .string("needs_ffmpeg"))
        // Without one, no field.
        let plain = APIClient.serverError(Data(#"{"error":"Project not found","code":"not_found"}"#.utf8), status: 404)
        #expect(AgentAPIError(.notFound, "x").carrying(plain).json["error"]?["requirement"] == nil)
        // A requirement of another type is left out, never failing the answer.
        let odd = APIClient.serverError(Data(#"{"error":"x","code":"model_missing","requirement":7}"#.utf8), status: 422)
        guard case APIError.server(_, _, let oddAnswer?) = odd else { Issue.record("no answer"); return }
        #expect(oddAnswer.code == "model_missing" && oddAnswer.requirement == nil)
    }

    @Test func theNewCodesHaveTheirOwnWords() {
        for code in [ServerErrorCode.modelMissing, .modelUnavailable] {
            let text = ServerErrorText.text(for: ServerAnswer(code: code.rawValue, requirement: "ollama"), error: "Ollama does not answer (ECONNREFUSED)") ?? ""
            #expect(!text.isEmpty && !text.contains("ECONNREFUSED"), "\(code)")
        }
        // A render's failure: needs_ffmpeg now, ffmpeg_missing its alias; the same words.
        #expect(RenderFailureText.message(code: "needs_ffmpeg", serverSentence: "x") == RenderFailureText.message(code: "ffmpeg_missing", serverSentence: "x"))
        #expect(RenderFailureText.message(code: "needs_ffmpeg", serverSentence: "x") != "x")
        #expect(ServerErrorText.text(for: ServerAnswer(code: "ffmpeg_missing"), error: "x") == RenderFailureText.message(code: "ffmpeg_missing", serverSentence: nil))
    }
}
