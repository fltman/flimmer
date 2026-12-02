import Foundation
import Testing
@testable import SparkKit

/// A generation against a server that has stopped answering fails within minutes, with what
/// happened, instead of waiting 15. The generation coordinator polls a job whose
/// event may have been missed; a poll that got no answer was skipped, and only a server that
/// answered "still running" for 15 minutes ended the wait, so against a silent server the job
/// waited on. Now every answer from the server counts (an event, a poll's answer, a refusal),
/// and a poll without one fails the job once the server has said nothing for `silenceLimit`
/// (2 minutes). A long generation is not cut short: the server answers its polls.
@MainActor
@Suite(.serialized) struct GenerationSilenceTests {
    func coordinator(_ host: String, _ reply: @escaping AudioStubProtocol.Handler) -> GenerationCoordinator {
        AudioStubProtocol.setHandler(reply, host: host)
        let coordinator = GenerationCoordinator(api: AudioStubProtocol.api(host), canvas: CanvasModel(), events: nil, projectId: "p1")
        coordinator.silenceLimit = 0.5
        coordinator.pollInterval = .milliseconds(50)
        coordinator.pollTimeout = 1
        // A job the server has been running for a while, as one re-attached after a restart is.
        coordinator.apply(serverJobs: [ServerJob(id: "g1", kind: "video", status: "processing",
                                                 metadata: .object(["prompt": "en katt"]), createdAt: Date(timeIntervalSinceNow: -200))])
        return coordinator
    }

    @Test(.swedish) func aSilentServerFailsTheJobWithWhatHappened() async throws {
        let coordinator = coordinator("silence-silent") { _ in .fail(.timedOut) }
        coordinator.start()
        defer { coordinator.stop() }
        #expect(await TestWait.until(5) { coordinator.jobs.first?.status.isFinished == true }, "the job ended")
        #expect(coordinator.jobs.first?.status == .failed(GenerationCoordinator.silenceMessage(0.5)))
        #expect(GenerationCoordinator.silenceMessage(120)
                == "Servern har inte svarat på 2 minuter, så Flimmer slutade vänta på den här genereringen. Den kan ändå bli klar på servern och kosta pengar.")
        #expect(Localization.$override.withValue(.english) { GenerationCoordinator.silenceMessage(60) }
                == "The server has not answered for 1 minute, so Flimmer stopped waiting for this generation. It may still finish on the server and cost money.")
    }

    @Test func aServerThatAnswersStillRunningIsWaitedFor() async throws {
        let coordinator = coordinator("silence-running") { _ in .json(200, #"{"data":{"id":"g1","status":"processing"}}"#) }
        coordinator.start()
        defer { coordinator.stop() }
        try await Task.sleep(for: .seconds(1.5))
        #expect(coordinator.jobs.first?.status == .processing(progress: nil, message: nil), "still waited for: the server answers")
        #expect(AudioStubProtocol.log("silence-running").count >= 5, "it was asked")
    }

    @Test func aRefusalIsAnAnswerToo() async throws {
        let coordinator = coordinator("silence-refused") { _ in .json(503, #"{"error":"busy"}"#) }
        coordinator.start()
        defer { coordinator.stop() }
        try await Task.sleep(for: .seconds(1.5))
        #expect(coordinator.jobs.first?.status.isFinished == false, "the server is there")
    }

    /// An event from the server counts as its answer, so a quiet socket with events keeps the job.
    @Test func anEventCountsAsAnAnswer() async throws {
        let coordinator = coordinator("silence-events") { _ in .fail(.timedOut) }
        coordinator.silenceLimit = 1
        coordinator.start()
        defer { coordinator.stop() }
        for _ in 0..<6 {
            coordinator.handle(.generationProgress(id: "g1", progress: 0.5, message: nil))
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(coordinator.jobs.first?.status.isFinished == false, "progress kept coming")
        #expect(await TestWait.until(5) { coordinator.jobs.first?.status.isFinished == true }, "and once it stopped, the silence ended the wait")
    }

    @Test func theDefaults() {
        let coordinator = GenerationCoordinator(api: AudioStubProtocol.api("silence-defaults"), canvas: CanvasModel(), events: nil)
        #expect(coordinator.silenceLimit == 120 && coordinator.pollInterval == .seconds(4) && coordinator.pollTimeout == 20)
    }
}
