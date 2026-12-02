import Foundation

/// The pictures decoded for the signed-in user (ImagePipeline's canvas tiles, in App/), kept in
/// memory up to `costLimit` and let go at sign-out: `forget()` runs from `MediaCache.clear()`.
///
/// A fetch can still be running when the session ends, and its picture was fetched with the last
/// account's cookie. Until then ImagePipeline let go of its pictures from a
/// `Task`, some time after the sign-out, and put a fetched picture in its cache when the fetch
/// was done, whenever that was: a fetch running at sign-out put the last account's picture back
/// after the purge, a request in between joined that fetch, and the canvas tile showed it to the
/// next account. Now:
/// - each fetch carries the session it started in (a number `forget()` counts up), and a picture
///   whose session has ended is neither kept nor handed to anyone, also to those who joined it;
/// - `forget()` runs at once and under the same lock, so nothing kept is served once the
///   sign-out has returned;
/// - the fetches under way are dropped (no later request joins them) and cancelled.
public final class DecodedPictures<Picture: AnyObject & Sendable>: @unchecked Sendable {
    private final class Fetch: Sendable {
        let session: Int
        let task: Task<Picture?, Never>
        init(session: Int, task: Task<Picture?, Never>) { self.session = session; self.task = task }
    }

    private let lock = NSLock()
    private let cache = NSCache<NSString, Picture>()
    private var session = 0
    private var inFlight: [String: Fetch] = [:]

    /// `clearedBy` registers what lets go of the pictures at sign-out (the tests give their own).
    public init(costLimit: Int, clearedBy register: (@escaping @Sendable () -> Void) -> Void = MediaCache.onClear) {
        cache.totalCostLimit = costLimit
        register { [weak self] in self?.forget() }
    }

    /// Lets go of every picture and every fetch under way: the session they belong to has ended.
    public func forget() {
        let running = lock.withLock {
            session += 1
            cache.removeAllObjects()
            defer { inFlight.removeAll() }
            return Array(inFlight.values)
        }
        for fetch in running { fetch.task.cancel() }
    }

    /// The picture kept for `key`, else the one a fetch under way brings, else `fetch`'s, kept
    /// at `cost` (bytes). Nil when there is none, or when the session ended during the fetch.
    public func picture(for key: String, cost: (Picture) -> Int, fetch: @escaping @Sendable () async -> Picture?) async -> Picture? {
        let (kept, running, started): (Picture?, Fetch?, Bool) = lock.withLock {
            if let kept = cache.object(forKey: key as NSString) { return (kept, nil, false) }
            if let running = inFlight[key] { return (nil, running, false) }
            let running = Fetch(session: session, task: Task { await fetch() })
            inFlight[key] = running
            return (nil, running, true)
        }
        if let kept { return kept }
        guard let running else { return nil }
        let picture = await running.task.value
        return lock.withLock {
            if started, inFlight[key] === running { inFlight[key] = nil }
            // The session's token: fetched for an account that has signed out since.
            guard running.session == session, let picture else { return nil }
            if started { cache.setObject(picture, forKey: key as NSString, cost: cost(picture)) }
            return picture
        }
    }

    func cached(_ key: String) -> Picture? { lock.withLock { cache.object(forKey: key as NSString) } }
    func fetching(_ key: String) -> Bool { lock.withLock { inFlight[key] != nil } }
}
