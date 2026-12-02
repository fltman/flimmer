import Foundation
import Testing
@testable import SparkKit

@Suite struct PromptComposerTests {
    @Test func cameraSuffixMatchesWebClient() {
        #expect(CameraSettings().promptSuffix == ", shot on 35mm Digital camera, Modern Sharp lens, f/2.8, 50mm")
        #expect(CameraSettings(cameraType: "65mm IMAX", lens: "Macro", aperture: 4, focalLength: 85).promptSuffix
                == ", shot on 65mm IMAX camera, Macro lens, f/4, 85mm")
        // Slider values carry floating point noise; JavaScript would print 1.2, 5.6 and 22.
        #expect(CameraSettings(aperture: 1.2000000000000002).apertureText == "1.2")
        #expect(CameraSettings(aperture: 5.6).apertureText == "5.6")
        #expect(CameraSettings(aperture: 22).apertureText == "22")
    }

    @Test func imagePromptFollowsWebOrder() {
        let noir = StylePreset.all.first { $0.id == "noir" }!
        #expect(PromptComposer.imagePrompt("en katt") == "en katt")
        #expect(PromptComposer.imagePrompt("en katt", styleFragment: "oil paint", preset: noir, camera: CameraSettings())
                == "en katt, oil paint" + noir.promptSuffix + ", shot on 35mm Digital camera, Modern Sharp lens, f/2.8, 50mm")
        #expect(PromptComposer.imagePrompt("en katt", styleFragment: "", camera: nil) == "en katt")
    }

    @Test func motionAmountIsClampedToStepsOfFive() {
        #expect(PromptComposer.motionAmount(50) == 50)
        #expect(PromptComposer.motionAmount(47.6) == 50)
        #expect(PromptComposer.motionAmount(-3) == 0)
        #expect(PromptComposer.motionAmount(140) == 100)
    }

    @Test func negativePromptOnlyForModelsThatTakeIt() {
        let supports = ImageModel(id: "a", name: "A", provider: "fal", supportsNegativePrompt: true, dimensions: [])
        let lacks = ImageModel(id: "b", name: "B", provider: "openai", supportsNegativePrompt: false, dimensions: [])
        let unknown = ImageModel(id: "c", name: "C", provider: "x", dimensions: [])
        #expect(PromptComposer.negativePrompt("  suddig, text ", model: supports) == "suddig, text")
        #expect(PromptComposer.negativePrompt("   ", model: supports) == nil)
        #expect(PromptComposer.negativePrompt("suddig", model: lacks) == nil)
        #expect(PromptComposer.negativePrompt("suddig", model: unknown) == nil)
        #expect(PromptComposer.negativePrompt("suddig", model: nil) == nil)
    }

    @Test func requestsEncodeTheServerFieldNames() throws {
        func json(_ value: some Encodable) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        }
        let image = try json(ImageGenerationRequest(prompt: "p", negativePrompt: "suddig", model: "fake-model", width: 1, height: 1,
                                                    stylePreset: "custom-1", workspaceId: "w"))
        #expect(image["negativePrompt"] as? String == "suddig")
        #expect(image["stylePreset"] as? String == "custom-1")
        let plain = try json(ImageGenerationRequest(prompt: "p", model: "fake-model", width: 1, height: 1, workspaceId: "w"))
        #expect(plain["negativePrompt"] == nil)

        let video = try json(VideoGenerationRequest(prompt: "p", model: "fake-video", sourceImageUrl: nil, width: 1, height: 1,
                                                    duration: 5, motionAmount: 35, workspaceId: "w"))
        #expect(video["motionAmount"] as? Int == 35)
        let still = try json(VideoGenerationRequest(prompt: "p", model: "fake-video", sourceImageUrl: nil, width: 1, height: 1,
                                                    duration: 5, workspaceId: "w"))
        #expect(still["motionAmount"] == nil)
    }
}

@Suite struct PromptPresetStoreTests {
    /// A throw-away defaults domain, so the tests never touch the app's settings.
    func makeStore() -> (PromptPresetStore, UserDefaults, String) {
        let suite = "spark-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (PromptPresetStore(defaults: defaults), defaults, suite)
    }

    @Test func customStylesAreSavedLikeTheWebClient() throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(store.customStyles.isEmpty)
        #expect(store.allStyles == StylePreset.all)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try #require(store.addStyle(name: " Mörk fantasy ", keywords: "dark fantasy art, moody lighting", now: now))
        #expect(first == StylePreset(id: "custom-1700000000000", name: "Mörk fantasy", promptSuffix: ", dark fantasy art, moody lighting"))
        // Keywords that already start with a comma are kept as they are; ids never collide.
        let second = try #require(store.addStyle(name: "Blå", keywords: ", blue hour", now: now))
        #expect(second.promptSuffix == ", blue hour")
        #expect(second.id == "custom-1700000000001")
        #expect(store.addStyle(name: "  ", keywords: "x") == nil)
        #expect(store.addStyle(name: "x", keywords: " ") == nil)
        #expect(store.allStyles.count == StylePreset.all.count + 2)

        // Same JSON shape as the browser's `vp:customStylePresets`.
        let raw = try JSONSerialization.jsonObject(with: #require(defaults.data(forKey: "vp:customStylePresets"))) as? [[String: String]]
        #expect(raw?.first == ["id": "custom-1700000000000", "name": "Mörk fantasy", "promptSuffix": ", dark fantasy art, moody lighting"])

        store.removeStyle(first.id)
        #expect(PromptPresetStore(defaults: defaults).customStyles == [second])
    }

    @Test func cameraPresetsTypesAndLenses() throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(store.cameraTypes == CameraSettings.builtInCameraTypes)
        #expect(store.lenses == CameraSettings.builtInLenses)

        #expect(store.addCameraType(" Super 8 "))
        #expect(!store.addCameraType("Super 8"))          // already there
        #expect(!store.addCameraType("Anamorphic"))       // built in
        #expect(!store.addCameraType("  "))
        #expect(store.cameraTypes.last == "Super 8")
        #expect(store.addLens("Petzval"))
        #expect(store.lenses == CameraSettings.builtInLenses + ["Petzval"])
        store.removeCameraType("Super 8")
        store.removeLens("Petzval")
        #expect(store.customCameraTypes.isEmpty && store.customLenses.isEmpty)

        let settings = CameraSettings(cameraType: "Super 16", lens: "Macro", aperture: 1.4, focalLength: 100)
        let preset = try #require(store.addCameraPreset(name: "Närbild", settings: settings, now: Date(timeIntervalSince1970: 5)))
        #expect(preset.id == "cam-5000")
        #expect(store.addCameraPreset(name: " ", settings: settings) == nil)
        #expect(store.cameraPresets == [preset])
        #expect(store.cameraPresets.first?.settings.promptSuffix == ", shot on Super 16 camera, Macro lens, f/1.4, 100mm")
        store.removeCameraPreset(preset.id)
        #expect(store.cameraPresets.isEmpty)
    }

    @Test func unreadableStoredDataCountsAsEmpty() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: "vp:customStylePresets")
        #expect(store.customStyles.isEmpty)
        #expect(store.addStyle(name: "A", keywords: "b") != nil)
        #expect(store.customStyles.count == 1)
    }
}

@Suite struct MentionNavigationTests {
    @Test func arrowKeysClampAtTheEnds() {
        #expect(Mentions.move(0, by: 1, count: 3) == 1)
        #expect(Mentions.move(2, by: 1, count: 3) == 2)
        #expect(Mentions.move(0, by: -1, count: 3) == 0)
        #expect(Mentions.move(5, by: -1, count: 3) == 2)    // list shrank under the selection
        #expect(Mentions.move(0, by: 1, count: 0) == 0)
    }

    @Test func visibleRowsFollowTheSelection() {
        #expect(Mentions.visibleRange(selected: 0, count: 3, maxRows: 5) == 0..<3)
        #expect(Mentions.visibleRange(selected: 0, count: 8, maxRows: 5) == 0..<5)
        #expect(Mentions.visibleRange(selected: 4, count: 8, maxRows: 5) == 0..<5)
        #expect(Mentions.visibleRange(selected: 5, count: 8, maxRows: 5) == 1..<6)
        #expect(Mentions.visibleRange(selected: 7, count: 8, maxRows: 5) == 3..<8)
        #expect(Mentions.visibleRange(selected: 0, count: 0, maxRows: 5).isEmpty)
    }
}

/// The queue never reaches a real server: every request goes to `StubProtocol`, which counts
/// the generation POSTs.
@MainActor
@Suite struct GenerationQueueTests {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        func record(_ path: String) -> Int { lock.withLock { paths.append(path); return paths.count } }
        func count(_ path: String) -> Int { lock.withLock { paths.filter { $0 == path }.count } }
    }

    func makeCoordinator(host: String) -> (GenerationCoordinator, Counter) {
        let counter = Counter()
        StubProtocol.setHandler({ request in
            let path = request.url!.path
            guard path == "/api/ai/generate" || path == "/api/ai/generate-video" else { return (404, #"{"error":"nope"}"#) }
            let n = counter.record(path)
            return (200, #"{"data":{"generationId":"g\#(n)","status":"processing","estimatedCost":0}}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return (GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil), counter)
    }

    func image(_ prompt: String = "a cat") -> ImageGenerationRequest {
        ImageGenerationRequest(prompt: prompt, model: "fake-model", width: 1024, height: 1024, workspaceId: "w")
    }

    func video() -> VideoGenerationRequest {
        VideoGenerationRequest(prompt: "a pan", model: "fake-video", sourceImageUrl: nil, width: 1280, height: 720, duration: 5,
                               motionAmount: 50, workspaceId: "w")
    }

    /// Queued jobs are started from a task; give it a moment.
    /// Waits for `condition`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func waitUntil(_ condition: @MainActor () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("waitUntil: the condition did not hold within 10 s", sourceLocation: sourceLocation) }
    }

    func isProcessing(_ job: GenerationCoordinator.Job?) -> Bool {
        if case .processing = job?.status { true } else { false }
    }

    @Test func thirdImageWaitsForAFreeSlot() async {
        let (coordinator, counter) = makeCoordinator(host: "queue-limit")
        await coordinator.generateImage(image("one"), anchor: .zero)
        await coordinator.generateImage(image("two"), anchor: .zero)
        await coordinator.generateImage(image("three"), anchor: .zero)
        #expect(counter.count("/api/ai/generate") == 2)
        #expect(coordinator.jobs.first?.prompt == "three" && coordinator.jobs.first?.status == .queued)
        #expect(coordinator.queuedCount == 1)

        // A video has its own slot and is not held up by the images.
        await coordinator.generateVideo(video(), anchor: .zero)
        #expect(counter.count("/api/ai/generate-video") == 1)
        await coordinator.generateVideo(video(), anchor: .zero)
        #expect(counter.count("/api/ai/generate-video") == 1)

        coordinator.handle(.generationFailed(id: "g1", error: "nope"))
        await waitUntil { coordinator.queuedCount == 1 && counter.count("/api/ai/generate") == 3 }
        #expect(counter.count("/api/ai/generate") == 3)
        await waitUntil { isProcessing(coordinator.jobs.first { $0.prompt == "three" }) }
        #expect(isProcessing(coordinator.jobs.first { $0.prompt == "three" }))
        #expect(coordinator.queuedCount == 1)          // the second video still waits
    }

    @Test func pausedQueueSendsNothingUntilResumed() async {
        let (coordinator, counter) = makeCoordinator(host: "queue-pause")
        coordinator.pauseQueue()
        #expect(coordinator.queuePaused)
        await coordinator.generateImage(image("one"), anchor: .zero)
        await coordinator.generateImage(image("two"), anchor: .zero)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(counter.count("/api/ai/generate") == 0)
        #expect(coordinator.jobs.allSatisfy { $0.status == .queued })

        coordinator.resumeQueue()
        await waitUntil { counter.count("/api/ai/generate") == 2 && coordinator.jobs.allSatisfy { isProcessing($0) } }
        #expect(!coordinator.queuePaused)
        #expect(counter.count("/api/ai/generate") == 2)
        #expect(coordinator.jobs.allSatisfy { isProcessing($0) })
    }

    @Test func dismissingAQueuedJobCancelsIt() async {
        let (coordinator, counter) = makeCoordinator(host: "queue-dismiss")
        coordinator.pauseQueue()
        await coordinator.generateImage(image("drop me"), anchor: .zero)
        await coordinator.generateImage(image("keep me"), anchor: .zero)
        let dropped = coordinator.jobs.first { $0.prompt == "drop me" }!
        coordinator.dismiss(dropped.id)
        coordinator.resumeQueue()
        await waitUntil { counter.count("/api/ai/generate") == 1 && isProcessing(coordinator.jobs.first) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(counter.count("/api/ai/generate") == 1)
        #expect(coordinator.jobs.map(\.prompt) == ["keep me"])
    }

    @Test func failedSubmitFreesTheSlot() async {
        let (coordinator, _) = makeCoordinator(host: "queue-fail")
        StubProtocol.setHandler({ _ in (400, #"{"error":"Unknown model: fake-model"}"#) }, host: "queue-fail")
        for name in ["one", "two", "three"] { await coordinator.generateImage(image(name), anchor: .zero) }
        await waitUntil { coordinator.jobs.allSatisfy { $0.status == .failed("Unknown model: fake-model") } }
        #expect(coordinator.jobs.count == 3)
        #expect(coordinator.jobs.allSatisfy { $0.status == .failed("Unknown model: fake-model") })
    }
}

@MainActor
@Suite(.swedish) struct PromptOptionsUndoTests {
    // 32 (post 22)
    @Test func attTaBortEnStilÄrEttStegOchÅngraLäggerTillbakaDenPåSinPlats() throws {
        let suite = "k1b-styles-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let options = PromptPresetStore(defaults: defaults)
        let noir = try #require(options.addStyle(name: "Noir", keywords: "svartvitt"))
        _ = options.addStyle(name: "Pastell", keywords: "mjukt", now: .now.addingTimeInterval(1))
        let m = UndoManager()
        var reloads = 0
        options.removeStyle(noir.id, undoManager: m) { reloads += 1 }
        #expect(options.customStyles.map(\.name) == ["Pastell"])
        #expect(m.undoActionName == "Ta bort stilförval ”Noir”")
        m.undo()
        #expect(options.customStyles.map(\.name) == ["Noir", "Pastell"], "på sin plats")
        #expect(reloads == 1, "prompt bar läser om listan")
        m.redo()
        #expect(options.customStyles.map(\.name) == ["Pastell"])
        options.addLens("Gammal zoom")
        options.removeLens("Gammal zoom", undoManager: m)
        #expect(m.undoActionName == "Ta bort objektiv ”Gammal zoom”")
        m.undo()
        #expect(options.customLenses == ["Gammal zoom"])
    }

    @Test @concurrent nonisolated func enLokalNyckelFrågarFöreRaderingSomServernyckeln() async throws {
        let pane = try AppSource.read("App/Sources/Settings/ModeSettingsPane.swift")
        #expect(pane.contains("{ removing = provider }"), "Radera frågar först")
        #expect(pane.contains(".confirmDestructive(L(\"localSettings.keys.remove.question\""))
    }
}
