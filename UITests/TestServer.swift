import Foundation
import XCTest

/// Minimal HTTP client for seeding test data. Only free endpoints: auth, projects, stories,
/// scenes, shots, scripts, audio clips as WAV and take groups. NEVER add /api/assets/upload (every upload triggers a paid vision
/// analysis) or any generate/analyze endpoint here.
struct TestServer: Sendable {
    let base: URL
    var token: String?

    /// `SPARK_UITEST_URL` (pass it to xcodebuild as `TEST_RUNNER_SPARK_UITEST_URL`), default localhost:3998 (the test server, Tools/test-server.sh).
    static var configuredURL: URL {
        let raw = ProcessInfo.processInfo.environment["SPARK_UITEST_URL"] ?? ""
        return URL(string: raw.isEmpty ? "http://localhost:3998" : raw) ?? URL(string: "http://localhost:3998")!
    }

    struct HTTPFailure: Error, CustomStringConvertible {
        let method: String, path: String, status: Int
        var description: String { "\(method) \(path) → HTTP \(status)" }
    }

    /// True when anything answers HTTP at the base URL (any status counts).
    func isReachable() async -> Bool {
        var request = URLRequest(url: base.appending(path: "api/auth/me"))
        request.timeoutInterval = 4
        return (try? await URLSession.shared.data(for: request)) != nil
    }

    @discardableResult
    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: base.absoluteString + path) else { throw HTTPFailure(method: method, path: path, status: -1) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw HTTPFailure(method: method, path: path, status: status) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// A short silent WAV as an audio clip (`POST …/audio/upload-wav`, the body streamed as it is):
    /// free, sound is never sent to a vision model (unlike /api/assets/upload). Returns its id.
    func uploadSilentWAV(projectId: String, name: String, seconds: Double = 1) async throws -> String {
        let rate = 48_000, frames = Int(Double(rate) * seconds)
        var wav = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + frames * 2)); wav.append(contentsOf: Array("WAVEfmt ".utf8))
        le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
        wav.append(contentsOf: Array("data".utf8)); le(UInt32(frames * 2)); wav.append(Data(count: frames * 2))
        let path = "/api/projects/\(projectId)/audio/upload-wav"
        guard var components = URLComponents(string: base.absoluteString + path) else { throw HTTPFailure(method: "POST", path: path, status: -1) }
        components.queryItems = [URLQueryItem(name: "name", value: name)]
        guard let url = components.url else { throw HTTPFailure(method: "POST", path: path, status: -1) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.upload(for: request, from: wav)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let id = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap({ $0["data"] as? [String: Any] })?["id"] as? String
        else { throw HTTPFailure(method: "POST", path: "/api/projects/\(projectId)/audio/upload-wav", status: status) }
        return id
    }

    /// `count` silent clips at the same place in one take group, the newest active (as Jämmer's
    /// takes come back). Returns the clip ids, oldest first.
    func seedTakeGroup(projectId: String, count: Int, name: String) async throws -> [String] {
        var ids: [String] = []
        for n in 1...count {
            ids.append(try await uploadSilentWAV(projectId: projectId, name: "\(name) \(n).wav"))
            try await Task.sleep(for: .milliseconds(20))   // distinct createdAt: the group's order
        }
        let active = ids[ids.count - 1]
        try await send("PUT", "/api/projects/\(projectId)/take-groups/\(ids[0])", [
            "activeId": active, "ifActiveId": NSNull(), "released": [] as [Any],
            "members": ids.map { ["id": $0, "muted": $0 != active] },
        ])
        return ids
    }

    /// POST that returns the id of the created object (`{ data: { id } }`).
    func create(_ path: String, _ body: [String: Any]) async throws -> String {
        let json = try await send("POST", path, body)
        guard let id = (json["data"] as? [String: Any])?["id"] as? String else {
            throw HTTPFailure(method: "POST", path: path, status: -1)
        }
        return id
    }
}

/// The throwaway account and seeded project shared by all tests in one run.
struct Fixture: Sendable {
    let server: TestServer
    let email: String
    let password: String
    let workspaceId: String
    let projectId: String
    let projectName: String
    let shotNames: [String]
    let scriptName: String

    static func make() async throws -> Fixture {
        var server = TestServer(base: TestServer.configuredURL)
        guard await server.isReachable() else {
            throw XCTSkip("Flimmer-servern svarar inte på \(server.base.absoluteString) – UI-testerna hoppas över.")
        }
        // Tools/check.sh passes its run id so its cleanup can find the account afterwards.
        let given = ProcessInfo.processInfo.environment["SPARK_UITEST_RUN"] ?? ""
        let run = given.isEmpty ? String(UUID().uuidString.prefix(8)).lowercased() : given
        let email = "native-e2e-ui-\(run)@spark.test"
        let password = "native-e2e-" + UUID().uuidString
        let auth = try await server.send("POST", "/api/auth/register", ["email": email, "password": password, "name": "UI-test \(run)"])
        server.token = (auth["tokens"] as? [String: Any])?["accessToken"] as? String
        let workspaces = try await server.send("GET", "/api/workspaces")
        guard let workspaceId = (workspaces["data"] as? [[String: Any]])?.first?["id"] as? String else {
            throw TestServer.HTTPFailure(method: "GET", path: "/api/workspaces", status: -1)
        }
        let projectName = "UI-test \(run)"
        let projectId = try await server.create("/api/workspaces/\(workspaceId)/projects", ["name": projectName])
        let storyId = try await server.create("/api/projects/\(projectId)/stories", ["name": "Berättelse"])
        let scene1 = try await server.create("/api/stories/\(storyId)/scenes", ["name": "Torget"])
        let scene2 = try await server.create("/api/stories/\(storyId)/scenes", ["name": "Köket"])
        let shots = ["Etablering \(run)", "Närbild \(run)", "Vidbild \(run)"]
        _ = try await server.create("/api/scenes/\(scene1)/shots", ["name": shots[0], "sortOrder": 0])
        _ = try await server.create("/api/scenes/\(scene1)/shots", ["name": shots[1], "sortOrder": 1])
        _ = try await server.create("/api/scenes/\(scene2)/shots", ["name": shots[2], "sortOrder": 0])
        let scriptName = "Seedat manus \(run)"
        // With a text, the server makes the screenplay's document from it (as Fountain) and its
        // `content` is that document's text: the editor opens with the text (R1:
        // a screenplay made with a text alone used to open empty).
        _ = try await server.create("/api/projects/\(projectId)/scripts",
                                    ["name": scriptName, "content": "INT. KÖKET - DAG\n\nAnna häller upp kaffe.\n", "format": "fountain"])
        return Fixture(server: server, email: email, password: password, workspaceId: workspaceId,
                       projectId: projectId, projectName: projectName, shotNames: shots, scriptName: scriptName)
    }
}
