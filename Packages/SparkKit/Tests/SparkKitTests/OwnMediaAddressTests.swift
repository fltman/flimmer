import Foundation
import Testing
@testable import SparkKit

/// An own file's address is fetched from the server the app is connected to, never as written
/// (Networking/OwnMediaAddress.swift). The table of cases, for a server and for the local helper.
@Suite struct OwnMediaAddressTests {
    private func resolved(_ address: String, server: String) -> String? {
        APIClient(baseURL: URL(string: server)!, tokenStore: MemoryTokenStore()).resolveMediaURL(address)?.absoluteString
    }

    @Test func aRelativeAddressIsOnTheConnectedServer() {
        for server in ["http://localhost:3001", "http://localhost:4747", "https://flimmer.example", "http://192.168.1.20:3001", "http://127.0.0.1:52011"] {
            #expect(resolved("/uploads/a.png", server: server) == "\(server)/uploads/a.png")
            #expect(resolved("/uploads/thumbs/a.webp?v=2", server: server) == "\(server)/uploads/thumbs/a.webp?v=2")
            #expect(resolved("/uploads/user/with%20space.png", server: server) == "\(server)/uploads/user/with%20space.png")
        }
    }

    /// What older server code stored. The canvas went grey with these against a server on
    /// another port, because they were fetched as written.
    @Test func anOldAbsoluteOwnAddressIsFetchedFromTheConnectedServerWhateverPortItNames() {
        let stored = [
            "http://localhost:3001/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
            "http://localhost/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
            "http://127.0.0.1:3001/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
            "http://[::1]:3001/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
            "HTTP://LOCALHOST:8080/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
            "https://localhost:3443/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png",
        ]
        for server in ["http://localhost:4747", "https://flimmer.example", "http://192.168.1.20:3001", "http://127.0.0.1:52011", "http://localhost:3001"] {
            for address in stored {
                #expect(resolved(address, server: server) == "\(server)/uploads/5e07f4d1-a844-419f-b1fd-35506d04e461.png", "\(address) on \(server)")
            }
            #expect(resolved("http://localhost:3001/uploads/thumbs/a.webp?v=2", server: server) == "\(server)/uploads/thumbs/a.webp?v=2")
        }
    }

    @Test func theServersOwnHostOnAnotherPortOrSchemeIsTheSameServer() {
        #expect(resolved("http://flimmer.example:3001/uploads/a.png", server: "https://flimmer.example") == "https://flimmer.example/uploads/a.png")
        #expect(resolved("http://FLIMMER.example/uploads/a.png", server: "https://flimmer.example") == "https://flimmer.example/uploads/a.png")
        #expect(resolved("http://192.168.1.20:3001/uploads/a.png", server: "http://192.168.1.20:4747") == "http://192.168.1.20:4747/uploads/a.png")
        // A name that only begins or ends like the server's is another host.
        for other in ["https://flimmer.example.evil.test/uploads/a.png", "https://notflimmer.example/uploads/a.png", "https://cdn.flimmer.example/uploads/a.png"] {
            #expect(resolved(other, server: "https://flimmer.example") == other)
        }
    }

    @Test func anyOtherAbsoluteAddressIsLeftAlone() {
        for server in ["http://localhost:4747", "https://flimmer.example", "http://127.0.0.1:52011"] {
            for other in [
                "https://v3.fal.media/files/penguin/x.png", "https://cdn.example/uploads/a.png", "https://cdn.example/x.png?sig=abc#t=1",
                "http://localhost.evil.test/uploads/a.png", "http://127.0.0.2/uploads/a.png",
                // Another program on this Mac that is not the server's uploads: a ComfyUI's own picture.
                "http://localhost:8188/view?filename=a.png&type=output", "http://127.0.0.1:8188/api/uploads/a.png",
                "data:image/png;base64,AAAA",
            ] {
                #expect(resolved(other, server: server) == other, "\(other) on \(server)")
            }
        }
    }

    /// An address that looks like an own file and cannot be one is not fetched at all: not as
    /// written (it names this Mac, or the server), and not from the server either.
    @Test func tricksAreNotFetched() {
        for server in ["http://localhost:4747", "https://flimmer.example", "http://127.0.0.1:52011"] {
            for trick in [
                "/uploads/../api/auth/me", "/uploads/a/../../api/x", "/uploads/./a.png", "/uploads/%2e%2e/api/x", "/uploads/%2E%2E/api/x",
                "/uploads/%252e%252e/api/x", "/uploads/..%2fapi", "/uploads/a\\..\\b", "/uploads//a.png", "/uploads/",
                "http://localhost:3001/uploads/../api/auth/me", "http://localhost:3001/uploads/%2e%2e/api/x", "http://127.0.0.1/uploads/a/../../x",
                "http://localhost:3001\\uploads\\a.png",
                // User info: never an own address, and never sent to this Mac.
                "http://user@localhost:3001/uploads/a.png", "http://user:pw@127.0.0.1/uploads/a.png", "http://flimmer.example@localhost/uploads/a.png",
                "//localhost:3001/uploads/a.png", "//cdn.example/x.png",
            ] {
                #expect(resolved(trick, server: server) == nil, "\(trick) on \(server)")
            }
        }
        // The server's own name with user info, under /uploads/: refused. (Its host is the
        // server's; what is in front of the @ is not ours to send.)
        #expect(resolved("https://user:pw@flimmer.example/uploads/a.png", server: "https://flimmer.example") == nil)
        // `localhost` in front of an @ is a user name, and the host is someone else's: left alone, as any other host.
        #expect(resolved("http://localhost:3001@evil.test/uploads/a.png", server: "https://flimmer.example") == "http://localhost:3001@evil.test/uploads/a.png")
    }

    /// In local mode the helper has a new port at every launch; whatever port an address names,
    /// an own file is the helper's, and so its request carries the helper's secret. An address
    /// that is not an own file never does.
    @Test func inLocalModeAnOwnFileIsTheHelpersWhateverPortTheAddressNames() throws {
        let endpoint = LocalServerEndpoint(port: 52011, secret: "not-a-real-secret")
        let api = APIClient.local(endpoint)
        for address in ["/uploads/a.png", "http://localhost:3001/uploads/a.png", "http://127.0.0.1:52010/uploads/a.png", "http://[::1]:9/uploads/a.png"] {
            let url = try #require(api.resolveMediaURL(address), "\(address)")
            #expect(url.absoluteString == "http://127.0.0.1:52011/uploads/a.png", "\(address)")
            #expect(api.isOwnServer(url))
            #expect(api.mediaRequest(for: url).value(forHTTPHeaderField: LocalServerEndpoint.secretHeader) == "not-a-real-secret")
        }
        for address in ["http://localhost:8188/view?filename=a.png", "https://cdn.example/uploads/a.png", "http://localhost:52011/api/projects"] {
            let url = try #require(api.resolveMediaURL(address), "\(address)")
            #expect(url.absoluteString == address)
            #expect(api.mediaRequest(for: url).allHTTPHeaderFields?.isEmpty ?? true, "\(address)")
        }
        #expect(api.resolveMediaURL("http://user@127.0.0.1:52011/uploads/a.png") == nil)
    }

    @Test func classification() {
        let server = URL(string: "https://flimmer.example")!
        #expect(OwnMediaAddress.classify("/uploads/a.png", server: server) == .own(path: "/uploads/a.png"))
        #expect(OwnMediaAddress.classify("http://localhost:3001/uploads/a.png?v=1", server: server) == .own(path: "/uploads/a.png?v=1"))
        #expect(OwnMediaAddress.classify("http://localhost:3001/uploads/../x", server: server) == .refused)
        #expect(OwnMediaAddress.classify("https://cdn.example/uploads/a.png", server: server) == .other)
        #expect(OwnMediaAddress.classify("/api/assets/1/file", server: server) == .other)
        #expect(["localhost", "LOCALHOST", "127.0.0.1", "::1", "[::1]"].allSatisfy(OwnMediaAddress.isLoopback))
        #expect(!["127.0.0.2", "localhost.example", "0.0.0.0", ""].contains(where: OwnMediaAddress.isLoopback))
    }

    /// No media address becomes a request by `URL(string:)` in the app: it goes through
    /// `resolveMediaURL`. The known exceptions are listed (not media of the server).
    @Test func noViewTurnsAStoredMediaAddressIntoARequestByItself() throws {
        let files = SourceCorpus.urls(under: "App/Sources")
        #expect(files.count > 100)
        let pattern = try NSRegularExpression(pattern: #"(AsyncImage\(url:|AVPlayer\(url:|AVURLAsset\(url:|AVPlayerItem\(url:)\s*URL\(string:"#)
        var found: [String] = []
        for file in files {
            let text = try SourceCorpus.text(at: file)
            if pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { found.append(file.lastPathComponent) }
            // A stored address with a scheme was once taken as it was written.
            if text.contains("$0.scheme == nil ? ") && text.contains("resolveMediaURL") { found.append("\(file.lastPathComponent): an absolute address bypasses resolveMediaURL") }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
