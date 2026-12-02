import Foundation
import Testing
@testable import SparkKit

// THE PICTURES DECODED FOR THE SIGNED-IN USER (Sources/SparkKit/Networking/DecodedPictures.swift,
// block imgsignout). ImagePipeline (App/) keeps the canvas tiles it has decoded there, and a
// sign-out (`MediaCache.clear`) lets go of them. A fetch that was running under the last
// session when it ended must not put its picture back afterwards, nor hand it to anyone: a
// canvas tile would show the last account's picture to the next. The fetches here are held at
// a gate the test opens, so the order (fetch started, sign-out, fetch done) is the same in
// every run; nothing waits for a time.
@Suite struct DecodedPicturesTests {
    final class Picture: Sendable {
        let name: String
        init(_ name: String) { self.name = name }
    }

    /// What `MediaCache.onClear` would keep: the handlers a sign-out runs.
    final class SignOut: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [@Sendable () -> Void] = []
        func register(_ handler: @escaping @Sendable () -> Void) { lock.withLock { handlers.append(handler) } }
        /// What `MediaCache.clear()` does with them: runs each, there and then.
        func run() { for handler in lock.withLock({ handlers }) { handler() } }
    }

    final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }

    @Test func aPictureFetchedBeforeSignOutIsNeitherKeptNorServedAfterIt() async {
        let pictures = DecodedPictures<Picture>(costLimit: 1 << 20, clearedBy: { _ in })
        let key = "http://127.0.0.1/uploads/user/tile.png#256"
        let (started, fetchStarted) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        // A canvas tile of the last account: its fetch is under way, and held there.
        let tile = Task {
            await pictures.picture(for: key, cost: { _ in 1 }) {
                fetchStarted.yield()
                for await _ in released { break }
                return Picture("the last account's")
            }
        }
        for await _ in started { break }

        pictures.forget()   // the sign-out
        #expect(!pictures.fetching(key), "a request after the sign-out cannot join the last session's fetch")
        release.yield()     // the fetch ends after the sign-out

        #expect(await tile.value == nil, "the picture is not served to the tile that asked for it")
        #expect(pictures.cached(key) == nil, "nor kept for the next account")
        let fetches = Count()
        let next = await pictures.picture(for: key, cost: { _ in 1 }) {
            fetches.add()
            return Picture("the next account's")
        }
        #expect(next?.name == "the next account's", "the next account's request fetches its own")
        #expect(fetches.value == 1)
    }

    // What NSCache keeps is not asserted: it lets go of pictures by itself when the Mac is short
    // of memory (the gate's run, 2026-11-30). Only what the sign-out must do is, and fetches.

    @Test func theSignOutLetsGoBeforeItReturns() async {
        let signOut = SignOut()
        let pictures = DecodedPictures<Picture>(costLimit: 1 << 20, clearedBy: signOut.register)
        let key = "http://127.0.0.1/uploads/user/held.png#128"
        let (started, fetchStarted) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let tile = Task {
            await pictures.picture(for: key, cost: { _ in 1 }) {
                fetchStarted.yield()
                for await _ in released { break }
                return Picture("the last account's")
            }
        }
        for await _ in started { break }

        signOut.run()   // MediaCache.clear(): the handler runs before clear() returns
        #expect(!pictures.fetching(key), "let go when the sign-out returns, not some time after")
        release.yield()
        #expect(await tile.value == nil)
    }

    @Test func aPictureFetchedInTheSameSessionIsServed() async {
        let pictures = DecodedPictures<Picture>(costLimit: 1 << 20, clearedBy: { _ in })
        let key = "http://127.0.0.1/uploads/user/same.png#512"
        let (started, fetchStarted) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let first = Task {
            await pictures.picture(for: key, cost: { _ in 1 }) {
                fetchStarted.yield()
                for await _ in released { break }
                return Picture("one")
            }
        }
        for await _ in started { break }
        #expect(pictures.fetching(key))
        release.yield()
        #expect(await first.value?.name == "one", "no sign-out came: the picture is the tile's")
        #expect(!pictures.fetching(key), "and the fetch is done")
    }

    @Test func theCanvasKeepsItsDecodedPicturesHereOnly() async throws {
        let pipeline = try AppSource.read("App/Sources/Canvas/ImagePipeline.swift")
        #expect(pipeline.contains("private let pictures = DecodedPictures<CGImage>(costLimit: 512 << 20)"),
                "ImagePipeline's pictures are let go at MediaCache.clear(), the default registration")
        #expect(!pipeline.contains("NSCache") && !pipeline.contains("inFlight") && !pipeline.contains("MediaCache.onClear"),
                "no cache of its own beside it, nor a purge of its own")
    }
}
