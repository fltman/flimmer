import Foundation
import Testing
@testable import SparkKit

/// The round trip against a real Flimmer test server (a keyless one from `Tools/test-server.sh`
/// on a clone, never the owner's), with the fake Jämmer. Skipped unless
/// `FLIMMER_SIBLING_E2E_SERVER` (e.g. http://localhost:3995), `FLIMMER_SIBLING_E2E_EMAIL` and
/// `FLIMMER_SIBLING_E2E_PASSWORD` are set; `FLIMMER_SIBLING_E2E_UPLOADS` is the clone's
/// `server/uploads`, where the new take must land. Only free endpoints are called.
@Suite(.serialized) struct SiblingServerIntegrationTests {
    static let env = ProcessInfo.processInfo.environment
    static var enabled: Bool { env["FLIMMER_SIBLING_E2E_SERVER"] != nil }

    @Test(.enabled(if: enabled)) func clipToJammerAndBackOnTheServer() async throws {
        let api = APIClient(baseURL: URL(string: Self.env["FLIMMER_SIBLING_E2E_SERVER"]!)!, tokenStore: MemoryTokenStore(nil))
        let email = Self.env["FLIMMER_SIBLING_E2E_EMAIL"]!, password = Self.env["FLIMMER_SIBLING_E2E_PASSWORD"]!
        do { _ = try await api.register(email: email, password: password, name: "Syskon Testare") } catch AccountError.emailTaken {
            _ = try await api.login(email: email, password: password)
        }
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Syskonpilot (integration)")
        let story = try await api.createStory(projectId: project.id, name: "Story 1")
        let scene = try await api.createScene(storyId: story.id, name: "Bryggan")
        let shot = try await api.createShot(sceneId: scene.id, name: "1A")

        // The original: a sine tone, linked to the shot 0.5 s in, at volume 0.8.
        let dir = TestTemp.root.appendingPathComponent("sibling-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tone = dir.appendingPathComponent("Repliken.wav")
        try FileManager.default.moveItem(at: try sineWAV(seconds: 1.5, rate: 44_100), to: tone)
        let uploaded = try await api.uploadAudio(tone, projectId: project.id, sceneId: scene.id)
        try await api.linkAudio(uploaded.id, projectId: project.id, to: shot.id, clipRelativeOffset: 0.5)
        try await api.updateAudio(uploaded.id, projectId: project.id, AudioPatch(volume: 0.8))
        let original = try #require(try await api.audioTracks(projectId: project.id).first { $0.id == uploaded.id })

        let state = FakeJammerState()
        let jammer = try await startFakeJammer(state)
        defer { jammer.stop() }
        let sibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [jammer.port])
        let directory = SiblingDirectory.forTests()
        let tools = SiblingToolSet(sibling, try await directory.client(for: sibling).operations())
        let roundTrip = SiblingRoundTrip(editing: api, projectId: project.id, directory: directory) { track in
            (try await api.downloadAudio(track), true)
        }
        let outcome = await roundTrip.run([SiblingCall(id: "c1", tool: "jammer_gain", args: ["db": 6]),
                                           SiblingCall(id: "c2", tool: "jammer_echo", args: ["delay": 0.3, "tail": true])],
                                          tools: tools, clip: original, allowPaid: false)
        let take = try #require(outcome.take, "\(outcome.summary)")
        #expect(await state.opened.first?.name == "Flimmer – Repliken")
        #expect(ClipAudio.header(of: await state.opened.first?.body ?? Data())?.bitsPerSample == 24)
        #expect(ClipAudio.header(of: await state.opened.first?.body ?? Data())?.sampleRate == 44_100)

        // On the server: the new take next to the original, linked like it, the original muted.
        var tracks = try await api.audioTracks(projectId: project.id)
        let new = try #require(tracks.first { $0.id == take.newTrack.id })
        #expect(new.originalName == "Repliken (Jämmer).wav", "UTF-8 file name survives multipart")
        #expect(Array(new.originalName.unicodeScalars) == Array("Repliken (Jämmer).wav".precomposedStringWithCanonicalMapping.unicodeScalars),
                "composed (NFC), not just canonically equal")
        #expect(new.sourceTrackId == original.id)
        #expect(new.linkedShotId == shot.id && new.clipRelativeOffset == 0.5)
        #expect(new.timelineOffset == original.timelineOffset)
        #expect(new.volume == 0.8 && new.sceneId == scene.id)
        #expect(tracks.first { $0.id == original.id }?.volume == 0, "the original is muted")
        #expect(tracks.first { $0.id == original.id }?.url == original.url, "and otherwise untouched")
        if let uploads = Self.env["FLIMMER_SIBLING_E2E_UPLOADS"] {
            let file = URL(fileURLWithPath: uploads).appendingPathComponent("audio").appendingPathComponent(new.filename)
            #expect(FileManager.default.fileExists(atPath: file.path), "the take is in the clone's uploads")
        }

        // One undo step: the new track goes, the original is heard again.
        try await take.undo(api)
        tracks = try await api.audioTracks(projectId: project.id)
        #expect(!tracks.contains { $0.id == take.newTrack.id })
        #expect(tracks.first { $0.id == original.id }?.volume == 0.8)
        // Redo brings it back from the kept bytes.
        let again = try await take.redo(api)
        tracks = try await api.audioTracks(projectId: project.id)
        #expect(tracks.contains { $0.id == again.newTrack.id && $0.sourceTrackId == original.id })
        #expect(tracks.first { $0.id == original.id }?.volume == 0)
    }
}
