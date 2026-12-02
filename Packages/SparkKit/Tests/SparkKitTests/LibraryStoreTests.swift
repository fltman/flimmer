import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct LibraryStoreTests {
    func make(_ host: String, handler: @escaping StubProtocol.Handler) -> LibraryStore {
        StubProtocol.setHandler(handler, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return LibraryStore(api: api, projectId: "p")
    }

    @Test func createLooksUpAssetAndBecomesMentionable() async throws {
        let store = make("lib-create") { r in
            let path = r.url!.path
            if path == "/api/assets/lookup" {
                #expect(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "/uploads/pip.png")
                return (200, #"{"data":{"id":"asset-1","type":"image","url":"/uploads/pip.png"}}"#)
            }
            if path == "/api/projects/p/characters", r.httpMethod == "POST" {
                let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                #expect(body["referenceAssetIds"] as? [String] == ["asset-1"])
                return (201, #"{"data":{"id":"c1","projectId":"p","name":"Pip","description":null,"referenceAssetIds":["asset-1"]}}"#)
            }
            return (404, #"{"error":"nope"}"#)
        }
        let created = await store.create(.character, name: "Pip", referenceURL: "/uploads/pip.png")
        #expect(created?.kind == .character)
        let character = try #require(created)
        #expect(store.thumbnailURL(for: character) == "/uploads/pip.png")
        #expect(store.mentionCandidates.map(\.name) == ["Pip"])
        #expect(await store.urls(for: Mentions.referencedAssetIds(in: "@pip flyger", candidates: store.mentionCandidates)) == ["/uploads/pip.png"])
    }

    @Test(.swedish) func nonAssetImageGivesClearError() async {
        let store = make("lib-404") { _ in (404, #"{"error":"Asset not found"}"#) }
        let created = await store.create(.location, name: "Torget", referenceURL: "/uploads/thumbs/x.webp")
        #expect(created == nil)
        #expect(store.lastError?.contains("finns inte som asset") == true)
        #expect(store.entities.isEmpty)
    }

    @Test func loadTagsKindsAndResolvesThumbnails() async {
        let store = make("lib-load") { r in
            switch r.url!.path {
            case "/api/projects/p/characters": return (200, #"{"data":[{"id":"c","projectId":"p","name":"Anna","referenceAssetIds":["a1"],"states":[]}]}"#)
            case "/api/projects/p/locations": return (200, #"{"data":[{"id":"l","projectId":"p","name":"Torget","referenceAssetIds":[],"states":[]}]}"#)
            case "/api/projects/p/props": return (200, #"{"data":[]}"#)
            case "/api/assets/a1": return (200, #"{"data":{"id":"a1","type":"image","url":"/uploads/anna.png"}}"#)
            default: return (404, "{}")
            }
        }
        await store.load()
        #expect(store.entities(of: .character).map(\.name) == ["Anna"])
        #expect(store.entities(of: .location).map(\.name) == ["Torget"])
        #expect(store.thumbnailURL(for: store.entities(of: .character)[0]) == "/uploads/anna.png")
    }
}
