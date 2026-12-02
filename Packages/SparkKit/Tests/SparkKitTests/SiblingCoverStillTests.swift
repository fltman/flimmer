import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

// The cover's still and its waveform (the series film 2026-11-30): Flimmer sent
// Glimmer only a blank black square and asked for a thin waveform and a small title, and Jämmer's
// waveform, asked too soon after a long sound opened, was all zeros, which Glimmer drew as a flat
// line. Now a still of the project goes behind the cover (`add_image`, `fit=cover`, darkened by
// `set_layer`), the title is bold and large, and Jämmer's waveform is asked until it has sound,
// at most `WaveformWait.limit`, after which the step is skipped rather than drawn flat.
// Glimmer and Jämmer are fakes on TestPorts; nothing here is paid, sleeps or reaches a real app.

/// A small red JPEG: the still's bytes.
func stillJPEG() throws -> Data {
    let context = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
    return data as Data
}

/// A PNG of `width` × `height` filled with `fill`, with `bands` (rectangles, top-left origin) over it.
func picturePNG(width: Int, height: Int, fill: (Double, Double, Double),
                bands: [(CGRect, (Double, Double, Double))] = []) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(colorSpace: space, components: [fill.0, fill.1, fill.2, 1]) ?? CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (rect, c) in bands {
        context.setFillColor(CGColor(colorSpace: space, components: [c.0, c.1, c.2, 1]) ?? CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: rect.minX, y: Double(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
    return data as Data
}

/// Blood on the Linen's title card in small: red, cream letters, a teal line at the foot (340 × 66,
/// the aspect of grafik/titel.png, 1699 × 330).
func titleCardPNG() throws -> Data {
    try picturePNG(width: 340, height: 66, fill: (0.59, 0.10, 0.15),
                   bands: [(CGRect(x: 18, y: 12, width: 300, height: 26), (0.95, 0.91, 0.82)),
                           (CGRect(x: 18, y: 46, width: 120, height: 8), (0.95, 0.91, 0.82)),
                           (CGRect(x: 0, y: 62, width: 340, height: 4), (0.18, 0.40, 0.40))])
}

/// A session with no cookies and no cache: what goes out is what the request says.
private func bareSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    return URLSession(configuration: config)
}

/// The params of step `i` of a steps body.
private func params(_ body: JSONValue?, _ i: Int) -> JSONValue? {
    guard case .array(let steps)? = body?["steps"], i < steps.count else { return nil }
    return steps[i]["params"]
}

/// The ops of a steps body, in order.
private func ops(_ body: JSONValue?) -> [String] {
    guard case .array(let steps)? = body?["steps"] else { return [] }
    return steps.compactMap { $0["op"]?.stringValue }
}

@Suite(.serialized, .swedish) struct SiblingCoverStillTests {
    let base = SiblingCoverTests()

    /// The flow as the app makes it: the still and the title graphic (if any) and the waveform wait.
    func roundTrip(_ s: SiblingCoverTests.Setup, still: CoverStillSource? = nil, title: CoverStillSource? = nil,
                   wait: WaveformWait? = nil) -> SiblingRoundTrip {
        var rt = base.roundTrip(s)
        rt.cover?.still = still
        rt.cover?.title = title
        if let wait { rt.cover?.waveformWait = wait }
        return rt
    }

    static let storyStill = CoverStillRef(path: "/uploads/user/still.jpg", source: .storyStill)
    static let titleGraphic = CoverStillRef(path: "/uploads/user/title.png", source: .namedNode, nodeId: "demo-image-title")

    /// A wait whose pauses are nothing and whose limit is a gate the test opens.
    static func gatedWait(_ limit: FirstOfTests.JobGate) -> WaveformWait {
        var wait = WaveformWait()
        wait.pause = { _ in }
        wait.sleep = { _ in await limit.wait() }
        return wait
    }

    // MARK: The still

    /// With a still: the blank document, the still as a layer of its own (its bytes, fit=cover),
    /// darkened (set_layer opacity 0.55 on that layer, never paid), then the waveform (made
    /// half transparent) and the bold title over it, in the still's colours, then the export.
    @Test func theStillGoesBehindTheWaveformAndTheTitleInOrder() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let bytes = try stillJPEG()
        let still = CoverStillSource(ref: Self.storyStill) { bytes }
        let outcome = await roundTrip(s, still: still).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)

        #expect(await s.glimmerState.order == ["create", "layers", "steps:set_layer", "steps:add_waveform,set_layer,add_text", "export"])
        let layer = try #require(await s.glimmerState.layers.first)
        #expect(await s.glimmerState.layers.count == 1)
        #expect(layer.body == bytes, "the still's own bytes, byte for byte")
        #expect(layer.query["fit"] == "cover" && layer.query["name"] == "Stillbild ur Flimmer")
        #expect(layer.contentType == "image/jpeg")
        let steps = await s.glimmerState.stepBodies
        #expect(steps.first == .object(["steps": .array([.object(["op": "set_layer", "params": .object(["target": "layer-still", "opacity": 0.55])])]),
                                        "allowPaid": false]))
        let wave = CoverPalette.waveformColor(title: nil, still: bytes).hex, text = CoverPalette.textColor(still: bytes, opacity: 0.55).hex
        let origin = CoverLayout.textOrigin("Avsnitt 1", size: 330, side: 3000)
        #expect(steps.last?["steps"] == .array([
            .object(["op": "add_waveform", "params": .object(["color": .string(wave), "height": 0.08, "width": 0.75, "position": "bottom",
                                                             "style": "bars", "document": "doc-1"])]),
            .object(["op": "set_layer", "params": .object(["opacity": 0.5])]),
            .object(["op": "add_text", "params": .object(["text": "Avsnitt 1", "color": .string(text), "bold": true, "size": 330,
                                                         "x": .number(origin.x), "y": .number(origin.y)])]),
        ]))
        #expect(outcome.cover != nil && outcome.results.allSatisfy { $0.result["status"] == "done" })
        let background = try #require(outcome.coverBackground)
        #expect(background.json == .object(["status": "added", "source": "storyStill", "path": "/uploads/user/still.jpg", "nodeId": .null,
                                            "layerId": "layer-still", "opacity": 0.55]))
        await base.expectNothingPaid(s)
    }

    /// Without any picture the cover is as before: black, no `add_image`, no `set_layer`.
    @Test func withoutAStillTheCoverIsBlackAsBefore() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.glimmerState.order == ["create", "steps:add_waveform,set_layer,add_text", "export"])
        #expect(await s.glimmerState.created.first?.body["background"] == "black")
        #expect(outcome.coverBackground == nil && outcome.cover != nil)
    }

    /// A still Glimmer can't read: the cover is made black, and the line and the answer say why.
    @Test func aStillGlimmerRefusesLeavesTheCoverBlackAndSaysSo() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        await s.glimmerState.setLayersFail(true)
        let bytes = try stillJPEG()
        let outcome = await roundTrip(s, still: CoverStillSource(ref: Self.storyStill) { bytes })
            .run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.glimmerState.order == ["create", "layers", "steps:add_waveform,set_layer,add_text", "export"], "no darkening without a layer")
        let last = await s.glimmerState.stepBodies.last
        #expect(params(last, 2)?["color"] == "#FFFFFF", "the cover is black behind the title: white")
        #expect(outcome.cover != nil)
        #expect(outcome.coverBackground?.json["status"] == "failed" && outcome.coverBackground?.layerId == nil)
        #expect(outcome.summary.contains("Stillbilden kunde inte läggas bakom omslaget"), "\(outcome.summary)")
        #expect(outcome.englishSummary.contains("The still could not be put behind the cover"), "\(outcome.englishSummary)")
    }

    // MARK: Jämmer's waveform

    /// Silent twice (its overview still being built), then sound: the flow waits for it and then draws it.
    @Test func aWaveformSilentAtFirstIsWaitedForAndThenDrawn() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        await s.jammerState.setWaveformAnswers([.silent, .building, .silent, .sound])
        var wait = WaveformWait()
        wait.pause = { _ in }
        let outcome = await roundTrip(s, wait: wait).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.jammerState.waveformAsks == ["64", "64", "64", "64"], "asked until it had sound, as Glimmer asks it")
        let steps = await s.glimmerState.stepBodies
        #expect(steps.count == 1)
        #expect(ops(steps.first) == ["add_waveform", "set_layer", "add_text"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "done" })
        #expect(outcome.skipReasons.isEmpty)
    }

    /// Silent until the limit: the waveform step is skipped with the reason, the title is still
    /// made, and no flat line is drawn. The limit is a gate, opened once Jämmer has been asked.
    @Test func aWaveformThatStaysSilentIsSkippedAtTheLimit() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        await s.jammerState.setWaveformAnswers([.silent])
        let limit = FirstOfTests.JobGate()
        let rt = roundTrip(s, wait: Self.gatedWait(limit))
        let tools = s.tools
        let run = Task { await rt.run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: tools, clip: nil, allowPaid: false) }
        await TestWait.until { await s.jammerState.waveformAsks.count >= 2 && limit.arrivals == 1 }
        #expect(await s.glimmerState.created.isEmpty, "Glimmer waits for the waveform")
        limit.open()
        let outcome = await run.value

        let wave = outcome.results[0]
        #expect(wave.id == "cover-waveform" && wave.result["status"] == "skipped")
        #expect(wave.result["reason"]?.stringValue?.contains("still silent after 10 s") == true, "\(wave.result)")
        #expect(outcome.skipReasons[wave.id] == "Vågformen från Jämmer var fortfarande tyst efter 10 s (översikten byggs kanske ännu), så omslaget fick ingen vågform i stället för en platt linje.")
        #expect(outcome.results[1].result["status"] == "done" && outcome.cover != nil)
        let steps = await s.glimmerState.stepBodies
        #expect(steps.count == 1 && ops(steps.first) == ["add_text"],
                "no add_waveform (and no set_layer for it): nothing flat was drawn")
        #expect(params(steps.first, 0)?["position"] == "bottom", "without a waveform the title takes the bottom")
        #expect(outcome.summary.contains("omslaget fick ingen vågform"))
        #expect(outcome.coverAudioDocument?.id == "doc-1", "Jämmer's document stays open")
    }

    /// Jämmer holds its answer past the limit: the flow goes on at the limit, while the answer is
    /// still held, and never waits for it.
    @Test func aWaveformAnswerHeldPastTheLimitIsNotWaitedFor() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let held = FirstOfTests.JobGate(), limit = FirstOfTests.JobGate()
        defer { held.open() }
        await s.jammerState.setWaveformHold(held)
        let rt = roundTrip(s, wait: Self.gatedWait(limit))
        let tools = s.tools
        let run = Task { await rt.run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: tools, clip: nil, allowPaid: false) }
        await TestWait.until { held.arrivals == 1 && limit.arrivals == 1 }
        limit.open()
        let outcome = await run.value
        let answered = await s.jammerState.waveformAsks
        #expect(held.arrivals == 1 && answered.isEmpty, "Jämmer's answer is still held: the flow did not wait for it")
        #expect(outcome.results[0].result["status"] == "skipped" && outcome.cover != nil)
    }

    // MARK: Nothing paid, and the title

    /// The cover's own calls are free: no generate_layer, nothing Glimmer marks paid.
    @Test func theDefaultCallsHaveNoPaidOperation() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let calls = SiblingCoverFlow.defaultCalls(episode: episode1)
        #expect(!calls.isEmpty)
        for call in calls {
            #expect(!call.tool.hasSuffix("generate_layer"), "\(call.tool)")
            let entry = try #require(s.tools.entry(forTool: call.tool), "\(call.tool)")
            #expect(entry.operation.paid == false, "\(call.tool) is paid")
        }
        // The plan of them has nothing paid either: it would need the user's confirmation.
        let (plans, _) = SiblingCallPlan.make(calls, tools: s.tools)
        #expect(plans.allSatisfy { $0.paidOperations.isEmpty })
    }

    @Test func theTitleIsBoldAndAsLargeAsFits() {
        #expect(SiblingCoverFlow.titleSize("Avsnitt 1") == 330, "11 % of 3000")
        let long = SiblingCoverFlow.titleSize("Blood on the Linen and Everything That Followed It")
        #expect(long < 330 && long >= 120, "\(long)")
        #expect(SiblingCoverFlow.titleSize("Blood on the Linen") <= 330)
        let title = SiblingCoverFlow.defaultCalls(episode: episode1).last
        #expect(title?.args["bold"] == true && title?.args["size"] == 330)
    }

    // MARK: Which still

    func node(_ id: String, _ type: CanvasNode.Kind, url: String? = nil, x: Double = 0, y: Double = 0) -> CanvasNode {
        CanvasNode(id: id, type: type, x: x, y: y, width: 100, height: 100, data: url.map { ["url": .string($0)] } ?? [:])
    }

    func shot(_ id: String, asset: Asset?, thumbnail: String? = nil) -> Shot {
        var shot = Shot(id: id, sceneId: "scene-1", name: id, thumbnailUrl: thumbnail)
        if let asset { shot.takes = [Take(id: "take-\(id)", shotId: id, clipId: nil, assetId: asset.id, version: 1, isSelected: true, notes: nil, asset: asset)] }
        return shot
    }

    @Test func theStillIsTheSelectedPictureElseTheStorysFirstElseTheProjectsPicture() {
        let nodes = ["img-b": node("img-b", .image, url: "/uploads/b.jpg", x: 50, y: 10),
                     "img-a": node("img-a", .image, url: "/uploads/a.jpg", x: 500, y: 0),
                     "note": node("note", .stickyNote)]
        let video = Asset(id: "v", type: "video", url: "/uploads/v.mp4", thumbnailUrl: "/uploads/v-thumb.jpg")
        let picture = Asset(id: "p", type: "image", url: "/uploads/p.png", thumbnailUrl: "/uploads/p-thumb.jpg")
        let shots = [shot("s0", asset: nil), shot("s1", asset: video), shot("s2", asset: picture)]

        let selected = CoverStillChoice.automatic(selection: ["note", "img-b", "img-a"], nodes: nodes, storyShots: shots, projectImage: "/uploads/project.jpg")
        #expect(selected == CoverStillRef(path: "/uploads/a.jpg", source: .selectedNode, nodeId: "img-a"), "the first selected picture in reading order")
        let story = CoverStillChoice.automatic(selection: ["note"], nodes: nodes, storyShots: shots, projectImage: "/uploads/project.jpg")
        #expect(story == CoverStillRef(path: "/uploads/v-thumb.jpg", source: .storyStill), "a video take gives its frame")
        #expect(CoverStillChoice.firstStill(of: [shots[2]]) == "/uploads/p.png", "a picture take gives the picture itself")
        let project = CoverStillChoice.automatic(selection: [], nodes: nodes, storyShots: [shots[0]], projectImage: "/uploads/project.jpg")
        #expect(project == CoverStillRef(path: "/uploads/project.jpg", source: .projectImage))
        #expect(CoverStillChoice.automatic(selection: [], nodes: [:], storyShots: [], projectImage: nil) == nil, "none: the black stays")
    }

    /// `backgroundNodeId` must be a picture on THIS project's canvas: another project's node is
    /// 404, a node without a picture 422, before anything is sent anywhere.
    @Test func backgroundNodeIdOfAnotherProjectIsRefused() throws {
        let thisProject = ["img-1": node("img-1", .image, url: "/uploads/user/one.jpg"), "note": node("note", .stickyNote)]
        // "img-other" is a node of another project: not on this canvas.
        #expect(throws: AgentAPIError(.notFound, "No node with id img-other on the open project's canvas (see GET /api/v1/canvas).")) {
            try CoverStillChoice.requested("img-other", nodes: thisProject)
        }
        do {
            _ = try CoverStillChoice.requested("img-other", nodes: thisProject)
            Issue.record("another project's node was taken")
        } catch let error as AgentAPIError {
            #expect(error.status == 404 && error.code == .notFound)
        }
        do {
            _ = try CoverStillChoice.requested("note", nodes: thisProject)
            Issue.record("a sticky note was taken as a picture")
        } catch let error as AgentAPIError {
            #expect(error.status == 422 && error.reason == "not_a_picture")
        }
        #expect(try CoverStillChoice.requested("img-1", nodes: thisProject) == CoverStillRef(path: "/uploads/user/one.jpg", source: .requestedNode, nodeId: "img-1"))
    }

    // MARK: From the project's own server only

    @Test func theStillComesFromTheOwnServerWithItsCredentialAndNeverFromElsewhere() async throws {
        let bytes = try stillJPEG()
        let helper = try await FakeLocalHelper.start(media: ["/uploads/user/still.jpg": bytes])
        defer { helper.stop() }
        let other = try await FakeSibling.start(appName: "A CDN")
        defer { other.stop() }
        let api = APIClient.local(helper.endpoint, session: bareSession())
        #expect(try await api.downloadCoverStill("/uploads/user/still.jpg", session: bareSession()) == bytes)
        let asked = try #require(await helper.log.requests.last)
        #expect(asked.path == "/uploads/user/still.jpg" && asked.header("x-flimmer-secret") == helper.endpoint.secret, "the app's own media request")
        for elsewhere in ["https://cdn.example.com/still.jpg", "http://127.0.0.1:\(other.port)/view?filename=still.jpg"] {
            await #expect(throws: SiblingError.self, "\(elsewhere)") { _ = try await api.downloadCoverStill(elsewhere, session: bareSession()) }
        }
        #expect(await other.log.requests.isEmpty, "nothing was asked of anyone else")
    }

    // MARK: The project's typography (the owner, 2026-11-30: "the typography from Blood on the Linen
    // wasn't followed, and the waveform is too dominant")

    /// With a title graphic: it goes on the cover as an image layer (its own bytes, at its own
    /// size, placed so that the scale about its centre lands it on its frame), is scaled to 75 %
    /// of the width in the lower third, right above the waveform, and no title is written as text.
    @Test func theTitleGraphicIsTheTitleAndNoTextIsWritten() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let still = try stillJPEG(), card = try titleCardPNG()
        let outcome = await roundTrip(s, still: CoverStillSource(ref: Self.storyStill) { still },
                                      title: CoverStillSource(ref: Self.titleGraphic) { card })
            .run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)

        #expect(await s.glimmerState.order == ["create", "layers", "steps:set_layer", "layers", "steps:transform_layer",
                                               "steps:add_waveform,set_layer", "export"])
        let layers = await s.glimmerState.layers
        #expect(layers.count == 2)
        let title = try #require(layers.last)
        #expect(title.body == card, "the title graphic's own bytes, byte for byte")
        #expect(title.contentType == "image/png")
        // 340 × 66 → 2250 × 437 at (375, 2038); at its own size it is put with its centre there.
        let frame = CoverLayout.titleFrame(image: CGSize(width: 340, height: 66), side: 3000, aboveWaveform: true)
        #expect(frame == CGRect(x: 375, y: 2038, width: 2250, height: 437))
        #expect(frame.minY >= 2000, "in the lower third")
        #expect(frame.maxY <= 3000 * (1 - CoverLayout.margin - CoverLayout.waveformHeight), "above the waveform's band")
        #expect(title.query == ["fit": "none", "name": "Titelgrafik ur Flimmer", "x": "1330", "y": "2224"])
        let steps = await s.glimmerState.stepBodies
        #expect(steps.count == 3)
        let transform = try #require(params(steps[1], 0))
        #expect(ops(steps[1]) == ["transform_layer"] && transform["target"] == "layer-title")
        let scale = try #require(transform["scaleX"]?.doubleValue)
        #expect(abs(scale - 2250.0 / 340 * 100) < 0.001 && transform["scaleY"] == transform["scaleX"], "its aspect kept")
        // No add_text anywhere: the graphic is the title.
        #expect(!steps.contains { ops($0).contains("add_text") })
        let text = try #require(outcome.results.first { $0.id == SiblingCoverFlow.titleCallId })
        #expect(text.result["status"] == "skipped")
        #expect(outcome.skipReasons[text.id] == "Projektets titelgrafik är omslagets titel, så titeln skrivs inte också som text.")
        #expect(outcome.cover != nil)
        let report = try #require(outcome.coverTitle)
        #expect(report.json == .object([
            "kind": "graphic", "color": .null,
            "graphic": .object(["status": "added", "source": "namedNode", "path": "/uploads/user/title.png", "nodeId": "demo-image-title",
                                "layerId": "layer-title", "frame": .object(["x": 375, "y": 2038, "width": 2250, "height": 437])]),
        ]))
        await base.expectNothingPaid(s)
    }

    /// Without a title graphic the title is bold text in a contrast taken from the still: a light
    /// tint of its colour over a dark still, a dark shade over a light one.
    @Test func withoutATitleGraphicTheTextTakesAContrastFromTheStill() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let dark = try picturePNG(width: 64, height: 36, fill: (0.45, 0.30, 0.12))   // the brass doors, dim
        let outcome = await roundTrip(s, still: CoverStillSource(ref: Self.storyStill) { dark })
            .run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        let text = try #require(params(await s.glimmerState.stepBodies.last, 2))
        let expected = CoverPalette.textColor(still: dark, opacity: SiblingCoverFlow.stillOpacity)
        #expect(text["text"] == "Avsnitt 1" && text["bold"] == true)
        #expect(text["color"] == .string(expected.hex))
        #expect(expected.luminance > 0.8 && expected != .white && expected.r > expected.b, "a light tint of the still's brass: \(expected.hex)")
        #expect(text["fontName"] == nil, "no typeface of the project is known: Glimmer's own, none invented")
        #expect(outcome.coverTitle?.json == .object(["kind": "text", "graphic": .null, "color": .string(expected.hex)]))

        let light = try picturePNG(width: 64, height: 36, fill: (1.0, 0.97, 0.80))
        let shade = CoverPalette.textColor(still: light, opacity: SiblingCoverFlow.stillOpacity)
        #expect(shade.luminance < 0.3, "a dark shade over a light still: \(shade.hex)")
        #expect(CoverPalette.textColor(still: nil, opacity: 0.55) == .white, "white on the black cover")
    }

    /// The waveform is a narrow band near the bottom (at most 15 % of 3000 px), half transparent
    /// (a set_layer right after it, on it, the active layer), in the title graphic's red, not white.
    @Test func theWaveformIsANarrowQuietBandInTheProjectsColour() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        let card = try titleCardPNG()
        _ = await roundTrip(s, title: CoverStillSource(ref: Self.titleGraphic) { card })
            .run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        let body = try #require(await s.glimmerState.stepBodies.last)
        #expect(ops(body) == ["add_waveform", "set_layer"])
        let wave = try #require(params(body, 0))
        let height = try #require(wave["height"]?.doubleValue)
        #expect(height * 3000 <= 450, "a narrow band: \(height * 3000) px")
        #expect(wave["position"] == "bottom", "near the bottom, never across the middle")
        #expect(params(body, 1) == .object(["opacity": 0.5]), "no target: the waveform just added is the active layer")
        let hex = try #require(wave["color"]?.stringValue)
        let red = try #require(CoverPalette.dominant(card))
        #expect(hex == red.hex, "the title card's own colour")
        #expect(hex != "#FFFFFF" && red.r > 0.5 && red.g < 0.2 && red.b < 0.25, "\(hex): Blood's red, not its cream or white")
        // Without a title graphic: the still's colour, lifted to show on the darkened still; with no picture, a grey.
        #expect(CoverPalette.waveformColor(title: nil, still: try stillJPEG()).brightness >= 0.75)
        #expect(CoverPalette.waveformColor(title: nil, still: nil) == CoverPalette.neutralAccent)
    }

    /// A title graphic Glimmer refuses: the title is written as text, and the line and the answer say why.
    @Test func aTitleGraphicGlimmerRefusesLeavesTheTitleAsText() async throws {
        let s = try await base.setUp()
        defer { s.stop() }
        await s.glimmerState.setLayersFail(true)
        let card = try titleCardPNG()
        let outcome = await roundTrip(s, title: CoverStillSource(ref: Self.titleGraphic) { card })
            .run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.glimmerState.order == ["create", "layers", "steps:add_waveform,set_layer,add_text", "export"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "done" } && outcome.cover != nil)
        let json = try #require(outcome.coverTitle?.json)
        #expect(json["kind"] == "text" && json["color"] == "#FFFFFF")
        #expect(json["graphic"]?["status"] == "failed" && json["graphic"]?["layerId"] == .null && json["graphic"]?["error"] != nil)
        #expect(outcome.summary.contains("Titelgrafiken kunde inte läggas på omslaget"), "\(outcome.summary)")
        #expect(outcome.englishSummary.contains("The title graphic could not be put on the cover"), "\(outcome.englishSummary)")
    }

    /// The rule: an image node named title, titel or logo (any case: label, file name, or the
    /// URL's last part), or in a frame named so; of several, the main canvas's nearest its origin.
    @Test func theTitleGraphicRulePicksTheRightNode() {
        func image(_ id: String, _ data: [String: JSONValue], x: Double = 0, y: Double = 0, group: String? = nil) -> CanvasNode {
            var node = CanvasNode(id: id, type: .image, x: x, y: y, width: 900, height: 175, data: data)
            node.groupId = group
            return node
        }
        var nodes: [String: CanvasNode] = [
            "plain": image("plain", ["url": "/uploads/user/still.jpg", "filename": "brass-doors.jpg"]),
            "sticky": CanvasNode(id: "sticky", type: .stickyNote, x: 0, y: 0, width: 100, height: 100, data: ["text": "Title ideas"]),
            "far-logo": image("far-logo", ["url": "/uploads/user/a1b2-Studio-LOGO.png"], x: 4000, y: 3000),
            "frame": CanvasNode(id: "frame", type: .group, x: 80, y: 0, width: 1000, height: 400, data: ["label": "Titelgrafik"]),
            "framed": image("framed", ["url": "/uploads/user/card.png", "filename": "card.png"], x: 100, y: 50, group: "frame"),
            "elsewhere": image("elsewhere", ["url": "/uploads/user/titel.png", "filename": "titel.png", "canvasId": "wormhole-1"]),
            "title": image("title", ["url": "/uploads/user/9f8e.png", "filename": "TITLE.png"], x: 0, y: 0),
        ]
        #expect(CoverTitleChoice.automatic(nodes: nodes) == CoverStillRef(path: "/uploads/user/9f8e.png", source: .namedNode, nodeId: "title"),
                "the named node at the main canvas's origin")
        nodes["title"] = nil
        #expect(CoverTitleChoice.automatic(nodes: nodes) == CoverStillRef(path: "/uploads/user/card.png", source: .inNamedFrame, nodeId: "framed"),
                "in a frame named Titelgrafik, nearer than the far logo; a sub-canvas node comes after the main canvas")
        nodes["framed"] = nil
        #expect(CoverTitleChoice.automatic(nodes: nodes)?.nodeId == "far-logo", "logo in the URL's last part, any case")
        nodes["far-logo"] = nil
        #expect(CoverTitleChoice.automatic(nodes: nodes)?.nodeId == "elsewhere")
        nodes["elsewhere"] = nil
        #expect(CoverTitleChoice.automatic(nodes: nodes) == nil, "no title graphic: the title is text (a sticky note is no picture)")
    }

    /// `titleNodeId` must be a picture on THIS project's canvas: another project's node is 404,
    /// a node without a picture 422, as with backgroundNodeId.
    @Test func titleNodeIdOfAnotherProjectIsRefused() throws {
        let thisProject = ["title": node("title", .image, url: "/uploads/user/title.png"), "note": node("note", .stickyNote)]
        do {
            _ = try CoverTitleChoice.requested("title-of-another-project", nodes: thisProject)
            Issue.record("another project's node was taken")
        } catch let error as AgentAPIError {
            #expect(error.status == 404 && error.code == .notFound)
        }
        do {
            _ = try CoverTitleChoice.requested("note", nodes: thisProject)
            Issue.record("a sticky note was taken as a title graphic")
        } catch let error as AgentAPIError {
            #expect(error.status == 422 && error.reason == "not_a_picture" && error.message.contains("titleNodeId"))
        }
        #expect(try CoverTitleChoice.requested("title", nodes: thisProject) == CoverStillRef(path: "/uploads/user/title.png", source: .requestedNode, nodeId: "title"))
    }

    // MARK: The app's wiring

    /// The Copilot and the debug route make the same flow: the still chosen by
    /// `CoverStillChoice` and fetched with `downloadCoverStill`; the route checks
    /// `backgroundNodeId` (a non-empty string in the schema) after the open project and before
    /// the run, answers `background`, and stays unpaid.
    @Test func theAppWiresTheStillIntoBothRoutes() throws {
        let assistant = try AppSource.read("App/Sources/Siblings/SiblingAssistant.swift")
        let make = try #require(AppSource.body(of: "private func makeCoverFlow(still requested: CoverStillRef? = nil, title requestedTitle: CoverStillRef? = nil)", in: assistant))
        #expect(make.contains("requested ?? CoverStillChoice.automatic(selection: session.canvas.selection, nodes: session.canvas.nodesByID"))
        #expect(make.contains("projectImage: session.project.thumbnailUrl"))
        #expect(make.contains("flow.still = CoverStillSource(ref: stillRef) { try await api.downloadCoverStill(stillRef.path) }"))
        #expect(make.contains("requestedTitle ?? CoverTitleChoice.automatic(nodes: session.canvas.nodesByID)"))
        #expect(make.contains("flow.title = CoverStillSource(ref: titleRef) { try await api.downloadCoverStill(titleRef.path) }"),
                "the title graphic from the project's own server too")
        #expect(assistant.contains("roundTrip.cover = await makeCoverFlow(still: coverStill, title: coverTitle)"), "the Copilot's run and the route's are one")

        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        #expect(agent.contains(#"AgentParam("backgroundNodeId", .nonEmptyString,"#))
        let route = try #require(AppSource.body(of: "private func debugSiblingCoverRoundTrip(_ params: [String: JSONValue]) async throws -> JSONValue", in: agent))
        let ready = try #require(route.range(of: "try await readySession()"))
        let check = try #require(route.range(of: "CoverStillChoice.requested($0, nodes: session.canvas.nodesByID)"))
        let run = try #require(route.range(of: "await siblings.run("))
        #expect(ready.upperBound < check.lowerBound && check.upperBound < run.lowerBound, "the agent API's check order: the project, then the node, then the run")
        #expect(agent.contains(#"AgentParam("titleNodeId", .nonEmptyString,"#))
        let titleCheck = try #require(route.range(of: "CoverTitleChoice.requested($0, nodes: session.canvas.nodesByID)"))
        #expect(ready.upperBound < titleCheck.lowerBound && titleCheck.upperBound < run.lowerBound, "titleNodeId: after the project, before the run")
        #expect(route.contains(#""title": outcome.coverTitle?.json ?? .null"#))
        #expect(route.contains("allowPaid: false,") && route.contains("coverStill: still, coverTitle: title, undoManager: session.undo.shots)"))
        #expect(!route.contains("allowPaid: true"))
        #expect(route.contains(#""background": outcome.coverBackground?.json ?? .null"#))
    }
}
