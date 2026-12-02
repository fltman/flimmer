import Foundation
import Testing
@testable import SparkKit

@Suite struct SettingsDecodingTests {
    @Test func settingsDecodeMaskedKeysAndMembers() throws {
        let json = #"{"data":{"name":"WS","slug":"ws","ownerId":"u1","apiKeys":{"fal":"fal_...9f2a","openai":null},"defaultModel":"fal-ai/flux/schnell","creditBalance":0,"members":[{"id":"m1","userId":"u1","role":"owner","createdAt":"2026-11-13T10:00:00.000Z","userName":"Alice","userEmail":"a@x.se","userAvatar":null}]}}"#
        struct Env: Decodable { let data: WorkspaceSettings }
        let s = try APIClient.decoder.decode(Env.self, from: Data(json.utf8)).data
        #expect(s.apiKeys?["fal"] == .some("fal_...9f2a"))
        #expect(s.apiKeys?["openai"] == .some(nil))
        #expect(s.members?.first?.role == "owner" && s.members?.first?.userName == "Alice")
    }

    @Test func providerIdsMatchServer() {
        // The ids the server's settings route knows (`API_KEY_PROVIDERS` in routes/settings.ts).
        #expect(APIProvider.allCases.map(\.rawValue) == ["fal", "openai", "openrouter", "elevenlabs", "google_ai", "anthropic", "xai", "berget", "grunden", "hedra"])
    }
}

/// Workspace settings against a real server. With SPARK_LIVE_FAL_KEY set it also stores that key
/// in the workspace and runs ONE fal.ai ESRGAN 2× upscale (paid, ~a cent).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveSettingsTests {
    /// An address the test server accepts for a custom model and that nothing answers at: an
    /// address literal in TEST-NET-1 (RFC 5737, never routed). A NAME ("example.com") is looked
    /// up when the model is registered, and the test server's network guard refuses every
    /// lookup (400 `endpoint_not_allowed`, `unresolvable`); 127.0.0.1 is refused as the server's
    /// own machine (`private_address`) unless the operator set CUSTOM_MODEL_ALLOW_PRIVATE.
    /// Nothing is called when a model is registered, and this test never generates with it.
    static let unreachableEndpoint = "https://192.0.2.1/v1"

    @Test func settingsMembersModelsAndUpscale() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let ws = try #require(try await api.workspaces().first)

        try await api.updateWorkspaceSettings(ws.id, WorkspaceSettingsPatch(name: "Alices studio", defaultChatModel: "google/gemini-2.5-flash"))
        var s = try await api.workspaceSettings(ws.id)
        #expect(s.name == "Alices studio" && s.defaultChatModel == "google/gemini-2.5-flash")

        // Custom models (admin only)
        let custom = try await api.addCustomModel(ws.id, name: "Lokal SD", modelId: "sdxl", baseUrl: Self.unreachableEndpoint, apiKey: "sk-test-12345678")
        #expect(custom.apiKeyMasked?.contains("12345678") == false)
        #expect(try await api.customModels(ws.id).contains { $0.id == custom.id })
        try await api.deleteCustomModel(ws.id, id: custom.id)

        // Members: workspace and project
        let samWasMember = try await api.workspaceSettings(ws.id).members?.contains { $0.userEmail == "native-e2e-sam@spark.test" } ?? false
        let project = try await api.createProject(in: ws.id, name: "Settings test")
        try await api.addProjectMember(project.id, email: "native-e2e-sam@spark.test", role: "viewer")
        let pm = try await api.projectMembers(project.id)
        let sam = try #require(pm.first { $0.user.email == "native-e2e-sam@spark.test" })
        #expect(sam.role == "viewer")
        s = try await api.workspaceSettings(ws.id)
        let wsSam = try #require(s.members?.first { $0.userEmail == "native-e2e-sam@spark.test" })
        if !samWasMember { #expect(wsSam.role == "viewer") } // project viewers no longer become workspace editors
        try await api.setWorkspaceMemberRole(ws.id, memberId: wsSam.id, role: "editor")
        #expect(try await api.workspaceSettings(ws.id).members?.first { $0.id == wsSam.id }?.role == "editor")
        try await api.removeProjectMember(project.id, memberId: sam.id)
        #expect(try await api.projectMembers(project.id).contains { $0.id == sam.id } == false)

        guard let falKey = env["SPARK_LIVE_FAL_KEY"], !falKey.isEmpty else { return }
        let masked = try await api.setAPIKey(ws.id, provider: .fal, key: falKey)
        #expect(!masked.isEmpty && !masked.contains(falKey))
        #expect((try await api.workspaceSettings(ws.id).apiKeys?["fal"] ?? nil) != nil)

        let models = try await api.discoverModels(ws.id, type: "image")
        #expect(models.contains { $0.provider == "fal" })
        let pick = Array(models.filter { $0.provider == "fal" }.prefix(2).map(\.id))
        try await api.setEnabledModels(ws.id, pick)
        #expect(Set(try await api.enabledModels(ws.id)) == Set(pick))
        try await api.setEnabledModels(ws.id, [])

        // One upscale of a local upload: the server must inline it (fal can't reach localhost).
        let png = try makePNG(width: 96, height: 54)
        defer { try? FileManager.default.removeItem(at: png) }
        let uploaded = try await api.upload(files: [png], workspaceId: ws.id, projectId: project.id)
        let absolute = try #require(api.resolveMediaURL(uploaded[0].url)).absoluteString
        let job = try await api.upscale(imageUrl: absolute, scale: 2, workspaceId: ws.id, projectId: project.id)
        struct Status: Decodable { struct R: Decodable { let url: String; let width: Double?; let height: Double? }; let status: String; let result: R?; let error: String? }
        var status: Status?
        for _ in 0..<60 {
            status = try await api.get("/api/ai/upscale/\(job.jobId)/status")
            if status?.status == "completed" || status?.status == "failed" { break }
            try await Task.sleep(for: .seconds(2))
        }
        #expect(status?.status == "completed", "upscale: \(status?.error ?? "timeout")")
        #expect((status?.result?.width ?? 0) >= 190)
        print("upscaled to", status?.result?.url ?? "-", status?.result?.width ?? 0, "x", status?.result?.height ?? 0)
    }
}
