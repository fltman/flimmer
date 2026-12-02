import Foundation
import Testing
@testable import SparkKit

// `-debugModelCatalog` (Debug builds only): a model catalog put in by a launch argument, so a
// pass can see the paid dialog for every kind of price without a provider key, and nothing
// generated with it ever reaches the server.
@Suite @MainActor struct DebugModelCatalogTests {
    @Test func theSampleHasEveryKindOfPriceThePaidDialogCanShow() throws {
        let catalog = DebugModelCatalog.sample
        let known = try #require(catalog.models.first { $0.id == "debug/image-known-price" })
        let unknown = try #require(catalog.models.first { $0.id == "debug/image-unknown-price" })
        let listed = try #require(catalog.models.first { $0.id == "debug/image-listed-price" })
        let perSecond = try #require(catalog.videoModels.first { $0.id == "debug/video-per-second" })
        // A known price: a table row with the day it was read at its source.
        #expect(CostEstimate.image(known) == .usd(0.04) && known.priceOrigin == PriceOrigin(source: "table", asOf: "2026-11-17"))
        #expect(known.priceOrigin?.isTable == true && known.priceOrigin?.date != nil && CostEstimate.shownImage(known) == .usd(0.04))
        // The server's fixed table as it is today: no source, no date. The API states it; the window treats it as unknown.
        let undated = try #require(catalog.models.first { $0.id == "debug/image-table-undated" })
        #expect(undated.priceOrigin == PriceOrigin(source: "table") && undated.priceOrigin?.date == nil)
        #expect(CostEstimate.image(undated) == .usd(0.04) && CostEstimate.shownImage(undated) == .unknown)
        // No price: unknown, and an unknown price has no source.
        #expect(CostEstimate.image(unknown) == .unknown && unknown.priceOrigin == nil)
        // A price from the service's own list: the service is the source, with the day it was fetched.
        #expect(CostEstimate.image(listed) == .usd(0.03))
        #expect(listed.priceOrigin?.source == "fal-api" && listed.priceOrigin?.fetchedAt == "2026-11-17T03:00:00.000Z" && listed.priceOrigin?.date != nil)
        // A price per second: times the length chosen, and unknown without a length.
        #expect(CostEstimate.video(perSecond, seconds: 5) == .usd(0.07 * 5) && CostEstimate.video(perSecond, seconds: 8) == .usd(0.07 * 8))
        #expect(CostEstimate.video(perSecond) == .unknown)
        #expect(CostEstimate.video(catalog.videoModels.first { $0.id == "debug/video-unknown-price" }, seconds: 5) == .unknown)
        // None is a model anyone has, and the "server" has a key for them (so the prompt bar offers them).
        #expect((catalog.models.map(\.id) + catalog.videoModels.map(\.id)).allSatisfy { $0.hasPrefix("debug/") })
        #expect(catalog.providersWithKey?.contains(.fal) == true)
        #expect(catalog.models.count == 4 && catalog.videoModels.count == 2)
    }

    @Test func thePaidDialogSaysWhereTheSamplesPricesComeFrom() {
        let book = ModelPriceBook(catalog: DebugModelCatalog.sample)
        #expect(PaidPrice.images(modelId: "debug/image-known-price", count: 1).origin(book: book)?.isTable == true)
        #expect(PaidPrice.images(modelId: "debug/image-listed-price", count: 1).origin(book: book)?.source == "fal-api")
        #expect(PaidPrice.images(modelId: "debug/image-unknown-price", count: 1).origin(book: book) == nil)
        #expect(PaidPrice.images(modelId: "debug/image-unknown-price", count: 1).estimate(book: book) == .unknown)
        let texts = bothLanguages { PaidPriceText.origin(PriceOrigin(source: "fal", fetchedAt: "2026-11-17T03:00:00.000Z")) }
        #expect(texts.sv.contains("fal.ai") && texts.sv.contains("2026"))
        #expect(texts.sv != texts.en && texts.en.contains("fal.ai"))
        #expect(bothLanguages { PaidPriceText.origin(PriceOrigin(source: "table")) }.en == "The price is from the server’s own table, which states no source or date.")
        // The dates as the server writes them: with and without fractional seconds, and a table's day.
        #expect(PriceOrigin(source: "fal", fetchedAt: "2026-11-17T03:00:00.000Z").date == PriceOrigin(source: "fal", fetchedAt: "2026-11-17T03:00:00Z").date)
        #expect(PriceOrigin(source: "fal", fetchedAt: "2026-11-17T03:00:00Z").date != nil && PriceOrigin(source: "x", asOf: "2026-11-01").date != nil)
        #expect(PriceOrigin(source: "table").date == nil && PriceOrigin(source: "fal", fetchedAt: "yesterday").date == nil)
    }

    @Test func theArgumentGivesTheSampleAFilesCatalogOrNothing() throws {
        #expect(DebugModelCatalog.catalog(argumentValue: nil) == nil)
        #expect(DebugModelCatalog.catalog(argumentValue: "") == nil && DebugModelCatalog.catalog(argumentValue: "  ") == nil)
        #expect(DebugModelCatalog.catalog(argumentValue: true) == nil, "only a string is a value")
        #expect(DebugModelCatalog.catalog(argumentValue: "sample") == DebugModelCatalog.sample)
        let folder = TestTemp.folder("debug-catalog")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = #"{"models":[{"id":"debug/own","name":"Own","provider":"fal","costPerImage":null,"dimensions":[{"label":"1:1","width":512,"height":512}]}],"videoModels":[],"providers":["fal"]}"#
        // The catalog itself, and the server's own answer around it.
        for (name, text) in [("plain.json", models), ("wrapped.json", "{\"data\":\(models)}")] {
            let file = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            let catalog = try #require(DebugModelCatalog.catalog(argumentValue: file.path))
            #expect(catalog.models.map(\.id) == ["debug/own"] && catalog.models[0].costPerImage == nil, "\(name)")
        }
        // The switch was given but the file cannot be read: an EMPTY catalog, never the real one.
        #expect(DebugModelCatalog.catalog(argumentValue: folder.appendingPathComponent("missing.json").path) == ModelCatalog())
        let broken = folder.appendingPathComponent("broken.json")
        try Data("{nope".utf8).write(to: broken)
        #expect(DebugModelCatalog.catalog(argumentValue: broken.path) == ModelCatalog())
    }

    @Test func nothingThatStartsPaidWorkIsSentWhileACatalogIsInjected() {
        for path in ["/api/ai/generate", "/api/ai/generate-video", "/api/ai/generate-lipsync", "/api/ai/upscale", "/api/workflows/execute",
                     "/api/radio-plays/r1/generate", "/api/voiceover/generate", "/api/world3d/generate"] {
            #expect(DebugModelCatalog.stops(method: "POST", path: path, on: true), "\(path)")
            // Without the switch nothing is stopped.
            #expect(!DebugModelCatalog.stops(method: "POST", path: path, on: false), "\(path)")
        }
        // Reading and everything that is not paid work goes on as usual.
        #expect(!DebugModelCatalog.stops(method: "GET", path: "/api/ai/models", on: true))
        for path in ["/api/projects", "/api/assets/upload", "/api/canvas/p1/changes", "/api/auth/login"] {
            #expect(!DebugModelCatalog.stops(method: "POST", path: path, on: true), "\(path)")
        }
        // The failure says what happened, in the app's language.
        let said = bothLanguages { DebugModelCatalog.Stopped().localizedDescription }
        #expect(said.sv == bothLanguages { L("debug.modelCatalog.stopped") }.sv && said.sv != said.en)
        #expect(said.en.contains("-debugModelCatalog") && said.en.contains("Nothing was sent"))
        // This test process was not started with the switch.
        #expect(DebugModelCatalog.injected == nil)
    }

    // MARK: Debug only, and from the argument domain only (the sources)

    @Test @concurrent nonisolated func theSwitchIsReadFromTheArgumentDomainAndEverythingIsInsideDebug() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func kit(_ path: String) throws -> String { try String(contentsOf: root.deletingLastPathComponent().appendingPathComponent("Sources/SparkKit/\(path)"), encoding: .utf8) }
        let file = try kit("Generation/DebugModelCatalog.swift")
        #expect(file.hasPrefix("#if DEBUG\n") && file.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("#endif"))
        #expect(file.split(separator: "\n").filter { $0.hasPrefix("#if ") || $0.hasPrefix("#endif") }.count == 2, "one #if around the whole file")
        #expect(file.contains("UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[argument]"))
        // Not a stored default and not the environment.
        #expect(!file.contains("ProcessInfo") && !file.contains(".string(forKey") && !file.contains("getenv") && !file.contains("UserDefaults.standard.object"))
        // The two places that use it do so inside #if DEBUG, before anything is asked of the server.
        let api = try kit("Networking/APIClient.swift")
        #expect(api.contains("#if DEBUG\n        // A Debug run with an injected model catalog never starts paid work on the server: the\n        // request is not even built (`DebugModelCatalog`).\n        if DebugModelCatalog.stops(method: method, path: path) { throw DebugModelCatalog.Stopped() }\n        #endif\n        var comps = URLComponents("))
        let models = try kit("Models/Generation.swift")
        #expect(models.contains("#if DEBUG\n        // A Debug run with `-debugModelCatalog`: the injected catalog, and nothing is asked of the server.\n        if let injected = DebugModelCatalog.injected { return injected }\n        #endif\n        return try await get(\"/api/ai/models\""))
        // Nowhere else, in the package or the app, is it named outside those.
        for (name, text) in [("APIClient", api), ("Generation", models)] {
            #expect(text.components(separatedBy: "DebugModelCatalog").count - 1 <= 3, "\(name)")
        }
    }
}
