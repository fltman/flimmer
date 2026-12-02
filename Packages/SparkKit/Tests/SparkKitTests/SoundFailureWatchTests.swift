import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// A SOUND WHOSE FILE IS GONE SAYS SO, ALSO WHEN ONLY THE SERVER KNOWS
// (Sources/SparkKit/Models/SoundFailureWatch.swift).
//
// The whole path the canvas's sound player takes, with a real `AVPlayerItem` and a real server
// on 127.0.0.1 (`LoopbackListener`): the item is started, the server answers 404, the item
// fails, the watch asks the server (HEAD) and the words are the same as for a missing film.
// The tests wait for the failure itself (the callback), never for a fixed time; the limit is
// only there so that a fault ends the test instead of hanging it. No sound is heard: the
// player's own volume is 0.
@MainActor @Suite(.serialized) struct SoundFailureWatchTests {
    /// The message for a sound whose file is gone (the catalog's `media.message.missing.sound`).
    static var gone: String { L("media.message.missing.sound") }
    /// The watch speaks from the player's own callback, outside the test's chosen language:
    /// there the message is in the language the test process runs in, Swedish or English.
    static func isGone(_ message: String?) -> Bool {
        let texts = bothLanguages { L("media.message.missing.sound") }
        return message == texts.sv || message == texts.en
    }

    /// Starts `url` as the canvas does and returns what the watch said (nil: nothing within the limit).
    private func play(_ url: URL, limit: Duration = .seconds(90)) async -> String? {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        let (said, tell) = AsyncStream<String>.makeStream()
        let watch = SoundFailureWatch(item: item, url: url, api: nil) { tell.yield($0); tell.finish() }
        player.play()
        let timeout = Task { try? await Task.sleep(for: limit); tell.finish() }
        var message: String?
        for await text in said { message = text; break }
        timeout.cancel()
        watch.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        return message
    }

    @Test(.swedish) func aSoundTheServerAnswers404ForSaysTheFileIsGone() async throws {
        let server = try await LoopbackListener { _ in (404, [:], "") }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/audio/gone.mp3"))
        let message = await play(url)
        #expect(Self.isGone(message))
        // The player asked for the file, and the watch asked once more (HEAD) before it spoke.
        #expect(server.seen.contains { $0.method == "GET" && $0.path == "/uploads/audio/gone.mp3" })
        #expect(server.seen.contains { $0.method == "HEAD" && $0.path == "/uploads/audio/gone.mp3" })
    }

    /// Anything but "the file is not there" is not called missing: the watch's question to the
    /// server (HEAD) decides, with real answers.
    @Test(.swedish) func anotherAnswerThanNotFoundIsNotCalledMissing() async throws {
        for status in [200, 403, 500] {
            let server = try await LoopbackListener { _ in (status, [:], "") }
            defer { server.stop() }
            let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/audio/broken.mp3"))
            #expect(await SoundPlaybackFailure.explain(url: url, reason: "Kan inte öppna", api: nil) == "Ljudet kunde inte spelas: Kan inte öppna", "status \(status)")
            #expect(server.seen.map(\.method) == ["HEAD"])
        }
        // Nothing answers at all: not known to be missing either.
        let nobody = try #require(URL(string: "http://127.0.0.1:9/uploads/audio/x.mp3"))
        #expect(await SoundPlaybackFailure.explain(url: nobody, reason: nil, api: nil) == "Ljudet kunde inte spelas.")
    }

    /// Block F: the question to the server is built by `api.mediaRequest`, so it carries the
    /// session to a Flimmer server (Bearer) and the secret to the local helper, as the player's
    /// request did; without it a Flimmer server answers 401 and the sound is not called missing.
    @Test(.swedish) func theQuestionToTheServerCarriesTheSession() async throws {
        let server = try await LoopbackListener { seen in
            seen.headers["authorization"] == "Bearer sound-token" || seen.headers["x-flimmer-secret"] == "helper-secret" ? (404, [:], "") : (401, [:], "")
        }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/audio/gone.mp3"))
        let store = InMemoryTokenStore()
        store.save(AuthTokens(accessToken: "sound-token", refreshToken: "r"))
        let api = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)")), tokenStore: store,
                            cookieStorage: try #require(URLSessionConfiguration.ephemeral.httpCookieStorage))
        #expect(await api.isAuthenticated)
        #expect(await SoundPlaybackFailure.explain(url: url, reason: "x", api: api) == Self.gone)
        #expect(server.seen.last?.method == "HEAD" && server.seen.last?.headers["authorization"] == "Bearer sound-token")
        let local = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)")), tokenStore: store,
                              extraHeaders: [LocalServerEndpoint.secretHeader: "helper-secret"])
        #expect(await SoundPlaybackFailure.explain(url: url, reason: "x", api: local) == Self.gone)
        #expect(server.seen.last?.headers["x-flimmer-secret"] == "helper-secret" && server.seen.last?.headers["authorization"] == nil)
        // Without the session (an older caller): the 401 is not "the file is gone".
        #expect(await SoundPlaybackFailure.explain(url: url, reason: "x", api: nil) == "Ljudet kunde inte spelas: x")
    }

    @Test(.swedish) func aFileAddressIsLookedUpOnDisk() async throws {
        let missing = URL(fileURLWithPath: "/nonexistent-flimmer-test/\(UUID().uuidString).mp3")
        #expect(await SoundPlaybackFailure.explain(url: missing, reason: "x", api: nil) == Self.gone)
    }

    /// A sound that was stopped says nothing afterwards, although its item still fails.
    @Test(.swedish) func aStoppedSoundSaysNothing() async throws {
        let server = try await LoopbackListener { _ in (404, [:], "") }
        defer { server.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/audio/gone.mp3"))
        let item = AVPlayerItem(url: url)
        var said: [String] = []
        let stopped = SoundFailureWatch(item: item, url: url, api: nil) { said.append($0) }
        stopped.cancel()
        // A second watch on the same item tells when the failure has come (and been explained).
        let (heard, tell) = AsyncStream<String>.makeStream()
        let witness = SoundFailureWatch(item: item, url: url, api: nil) { tell.yield($0); tell.finish() }
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        player.play()
        let timeout = Task { try? await Task.sleep(for: .seconds(90)); tell.finish() }
        var message: String?
        for await text in heard { message = text; break }
        timeout.cancel()
        witness.cancel()
        player.replaceCurrentItem(with: nil)
        #expect(Self.isGone(message), "the item did fail")
        #expect(said.isEmpty)
    }

    @Test(.swedish) func nodesAndTheirButtonsAreFoundByTheNodesId() {
        let sound = CanvasNode(id: "n-1", type: .audio, x: 0, y: 0, width: 280, height: 64, data: ["originalName": "tone.mp3"])
        #expect(sound.accessibilityIdentifier == "canvas.node.n-1")
        #expect(sound.buttonAccessibilityIdentifier == "canvasAudio.play.n-1")
        // The label follows the file's name and the state; the identifier does not.
        #expect(sound.spokenButtonLabel(playing: false) == "Spela upp tone.mp3" && sound.spokenButtonLabel(playing: true) == "Pausa tone.mp3")
        #expect(CanvasNode(id: "g", type: .group, x: 0, y: 0, width: 10, height: 10).buttonAccessibilityIdentifier == "canvas.group.toggle.g")
        #expect(CanvasNode(id: "i", type: .image, x: 0, y: 0, width: 10, height: 10).buttonAccessibilityIdentifier == nil)
    }
}
