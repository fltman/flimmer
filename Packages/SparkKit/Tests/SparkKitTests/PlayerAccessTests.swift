import AVFoundation
import Foundation
import Testing
@testable import SparkKit

/// Block 403→404, the media (plan 3.7, A4): `/uploads` answers a file of a project the user was
/// taken out of as one that is not there. A sound's 404 asks the project first (`ProjectAccess`):
/// gone, nothing is said about the sound; there, the file is missing as before. A player that fails
/// on a file of the window's own server reports once; another host's never.
@MainActor
@Suite(.swedish) struct PlayerAccessTests {

    @Test func aSoundsNotFoundAsksTheProjectFirst() async throws {
        let server = try await LoopbackListener { seen in
            if seen.path.hasPrefix("/uploads/") { return (404, ["Content-Type": "text/plain"], "Not found") }
            if seen.path.hasPrefix("/api/projects/p1") { return (404, ["Content-Type": "application/json"], #"{"error":"Not found","code":"not_found"}"#) }
            return (404, [:], "")
        }
        let api = ProjectAccessTests.api(port: server.port)
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/uploads/audio/a.wav"))
        let access = ProjectAccess(probe: ProjectAccess.probe(api: api, projectId: "p1"))
        let said = await SoundPlaybackFailure.explain(url: url, reason: "x", api: api, access: access, session: URLSession(configuration: .ephemeral))
        #expect(said == nil, "the project is gone: nothing about the sound")
        #expect(access.state == .lost(.unknown))

        let reached = try await LoopbackListener { seen in
            if seen.path.hasPrefix("/uploads/") { return (404, ["Content-Type": "text/plain"], "Not found") }
            return (200, ["Content-Type": "application/json"], #"{"data":{"id":"p1"}}"#)
        }
        let api2 = ProjectAccessTests.api(port: reached.port)
        let url2 = try #require(URL(string: "http://127.0.0.1:\(reached.port)/uploads/audio/a.wav"))
        let open = ProjectAccess(probe: ProjectAccess.probe(api: api2, projectId: "p1"))
        let missing = await SoundPlaybackFailure.explain(url: url2, reason: "x", api: api2, access: open, session: URLSession(configuration: .ephemeral))
        #expect(missing == SoundFailureWatchTests.gone, "the project is there: the file is missing, as before")
        #expect(open.state == .open)
    }

    @Test func aPlayerThatFailsOnAnOwnFileReportsOnce() async throws {
        let server = try #require(URL(string: "http://127.0.0.1:3998"))
        let own = try #require(URL(string: "http://127.0.0.1:3998/uploads/films/f.mp4"))
        #expect(PlayerAccessWatch.isOwn(own, server: server))
        #expect(!PlayerAccessWatch.isOwn(try #require(URL(string: "http://127.0.0.1:3999/uploads/f.mp4")), server: server), "another port")
        #expect(!PlayerAccessWatch.isOwn(try #require(URL(string: "https://cdn.example/f.mp4")), server: server), "another host")
        #expect(!PlayerAccessWatch.isOwn(URL(fileURLWithPath: "/tmp/f.mp4"), server: server))

        let item = AVPlayerItem(url: own)
        var reports = 0
        let watch = PlayerAccessWatch(item: item, url: own, server: server) { reports += 1 }
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        try #require(await TestWait.until { reports > 0 })
        #expect(watch.isDone)
        // A third, after the first was told: the watch is done and says nothing more.
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
        let marker = Marker()
        Task { @MainActor in marker.passed = true }
        try #require(await TestWait.until { marker.passed }, "the main actor has run what was posted before")
        #expect(reports == 1, "once")
        // Another host's film is never reported.
        let other = try #require(URL(string: "https://cdn.example/f.mp4"))
        let otherItem = AVPlayerItem(url: other)
        let quiet = PlayerAccessWatch(item: otherItem, url: other, server: server) { reports += 1 }
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: otherItem)
        #expect(reports == 1)
        quiet.cancel()
    }

    @MainActor final class Marker { var passed = false }

}
