#if DEBUG
import Foundation
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "debug-catalog")

/// DEBUG BUILDS ONLY: a model catalog put in by a launch argument, so that a pass on screen can
/// see the paid dialog for a known price, an unknown price, a price per second and a price from
/// "the service's own list" WITHOUT any provider key and without a model on the server.
///
///     -debugModelCatalog sample          the built-in example (`sample`)
///     -debugModelCatalog /path/file.json a catalog in the shape of the server's GET /api/ai/models `data`
///
/// Read from the ARGUMENT DOMAIN only (never a stored default, never the environment), and the
/// whole file is inside `#if DEBUG`: a Release build has neither the name nor the code, and
/// `Tools/lib/release-guard.zsh` refuses a released binary that has either.
///
/// **It can never lead to a real call.** While the switch is given, every request that starts
/// paid work on the server (a generation, an upscale, lip sync, a quick action) is stopped in
/// the app before it is built (`APIClient.send` asks `stops`), with `Stopped` as its error: the
/// paid dialog can be confirmed, and what follows is a line that says it was a Debug run.
/// That holds for every model, also a real one, and also when the file could not be read (the
/// catalog is then empty, and the stop still stands).
public enum DebugModelCatalog {
    /// The launch argument's name (given as two words: the name with a dash in front, then the value).
    public static let argument = "debugModelCatalog"

    /// The catalog of this run, or nil when the switch was not given.
    public static let injected: ModelCatalog? = {
        let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[argument]
        let found = Self.catalog(argumentValue: value)
        if let found {
            log.notice("the model catalog is injected in this run (\(found.models.count) image, \(found.videoModels.count) video models): nothing paid reaches the server")
        }
        return found
    }()

    /// The catalog for the argument's value: nil without one; the sample for `sample`; a file's
    /// catalog for a path; and an EMPTY catalog for a file that cannot be read or decoded (the
    /// switch was given, so nothing real may be used in its place).
    public static func catalog(argumentValue value: Any?) -> ModelCatalog? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text == "sample" { return sample }
        let file = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        guard let data = try? Data(contentsOf: file) else { return ModelCatalog() }
        // The server's own answer (`{"data": {…}}`) or the catalog itself.
        struct Wrapped: Decodable { let data: ModelCatalog }
        if let wrapped = try? JSONDecoder().decode(Wrapped.self, from: data) { return wrapped.data }
        return (try? JSONDecoder().decode(ModelCatalog.self, from: data)) ?? ModelCatalog()
    }

    private static let sizes = [OutputSize(label: "1:1", width: 1024, height: 1024), OutputSize(label: "16:9", width: 1280, height: 720)]

    /// The built-in example. Every id begins with `debug/`: none is a model anyone has.
    public static let sample: ModelCatalog = {
        func image(_ id: String, _ name: String, price: Double?, source: String? = nil, asOf: String? = nil, fetchedAt: String? = nil) -> ImageModel {
            var model = ImageModel(id: id, name: name, provider: "fal", costPerImage: price, dimensions: sizes)
            model.priceSource = source
            model.priceAsOf = asOf
            model.priceFetchedAt = fetchedAt
            return model
        }
        func video(_ id: String, _ name: String, perClip: Double? = nil, perSecond: Double? = nil, source: String? = nil, asOf: String? = nil) -> VideoModel {
            var model = VideoModel(id: id, name: name, provider: "fal", maxDuration: 10, defaultDuration: 5, supportsImageToVideo: true,
                                   costPerGeneration: perClip, dimensions: sizes)
            model.costPerSecond = perSecond
            model.priceSource = source
            model.priceAsOf = asOf
            return model
        }
        return ModelCatalog(
            models: [
                // A known price: a table row WITH the day it was read at its source.
                image("debug/image-known-price", "Debug: known price (table, dated)", price: 0.04, source: "table", asOf: "2026-11-17"),
                // The server's fixed table as it is today: a price with no source and no date. The
                // window treats it as UNKNOWN (the dialog says why); the agent API states it as it is.
                image("debug/image-table-undated", "Debug: table price without a date", price: 0.04, source: "table"),
                // No price at all: the paid dialog says so and needs the tick for the service.
                image("debug/image-unknown-price", "Debug: unknown price", price: nil),
                // A price from the service's own list: the service is the source, with the date it was fetched.
                image("debug/image-listed-price", "Debug: price from the service’s list", price: 0.03, source: "fal-api", fetchedAt: "2026-11-17T03:00:00.000Z"),
            ],
            videoModels: [
                // Billed by length: the price is this times the length chosen in the prompt bar.
                video("debug/video-per-second", "Debug: price per second", perSecond: 0.07, source: "table", asOf: "2026-11-17"),
                video("debug/video-unknown-price", "Debug: video without a price"),
            ],
            // The server "has a key" for these, so the prompt bar offers the models.
            providers: ["fal"], videoProviders: ["fal-video"])
    }()

    /// The server paths that start paid work: nothing is sent to them while a catalog is injected.
    static let paidPrefixes = ["/api/ai/", "/api/workflows"]

    /// Whether a request is stopped in the app: any request that is not a read, to a path that
    /// starts paid work (everything under `/api/ai/` and `/api/workflows`, and every
    /// `…/generate`: voices, radio plays, 3D worlds), while the switch is given (`on`).
    public static func stops(method: String, path: String, on: Bool = injected != nil) -> Bool {
        on && method.uppercased() != "GET" && (paidPrefixes.contains { path.hasPrefix($0) } || path.hasSuffix("/generate"))
    }

    /// What a stopped request fails with: said to the user as it is, where the failure is shown.
    public struct Stopped: LocalizedError, Equatable {
        public init() {}
        public var errorDescription: String? { L("debug.modelCatalog.stopped") }
    }
}
#endif
