import Foundation

/// `GET /api/v1/status` never waits (point 3).
///
/// Test round D measured 5–10 s (and up to 18 s) for `status.get` in a Flimmer guest that was
/// restarted with `-jammerAppPath` while a link to Jämmer was active (the guest's own network log
/// shows the requests to port 9002 answered after 14 s, 18 s, 6.5 s, 5 s, while others in between
/// took milliseconds). The status itself is built from memory, but on the MAIN ACTOR
/// (`AgentController` is `@MainActor`): an answer waits for whatever the main thread is doing,
/// and in that run the Mac was so loaded that `guest-copy.sh --verify` took 60–70 s instead of 5 s.
/// A status that a sibling or a test uses to see whether the app is alive must not depend on that.
///
/// So the board:
///   - asks the main actor for the fresh status, and when it has not answered within `freshWait`
///     (150 ms) answers with the last one it has (`"fresh": false`, `"statusAt"`), never an error;
///     the late fresh answer is kept for the next request;
///   - says whether each sibling answers from what a BACKGROUND check found last
///     (`siblings.<slug>`: `reachable`, `port`, `checkedAt`): the check runs at most every
///     `checkInterval`, asks only the sibling's remembered or first port with a short timeout
///     (`SiblingDirectory.quickCheck`), and a request never waits for it;
///   - gives the link journal from memory (`links`: `entries`, `broken`, `live`, `readAt`): the
///     folders are read in the background (`LinkedEditStore.journalSummary`), never by a request.
public final class AgentStatusBoard: @unchecked Sendable {
    public static let shared = AgentStatusBoard()

    /// What a background check found for one sibling.
    public struct SiblingSeen: Sendable, Equatable {
        public var reachable: Bool
        public var port: Int?
        public var checkedAt: Date
    }

    /// The link journal as last read.
    public struct LinksSeen: Sendable, Equatable {
        public var entries: Int
        public var broken: Int
        public var live: Int
        public var readAt: Date
    }

    /// How long a request waits for the main actor's fresh status.
    public let freshWait: Duration
    /// How often a sibling is checked again at most (and the journal read again).
    public let checkInterval: TimeInterval
    /// The timeout of one sibling check.
    public let checkTimeout: TimeInterval
    private let siblings: [Sibling]
    private let check: @Sendable (Sibling, TimeInterval) async -> Int?
    private let readLinks: @Sendable () -> (entries: Int, broken: Int, live: Int)
    private let now: @Sendable () -> Date

    private let lock = NSLock()
    private var last: (value: [String: JSONValue], at: Date)?
    private var seen: [String: SiblingSeen] = [:]
    private var checking: Set<String> = []
    private var lastCheckStarted: [String: Date] = [:]
    private var links: LinksSeen?
    private var readingLinks = false
    private var lastLinksStarted: Date?

    public init(siblings: [Sibling] = Sibling.all.filter { $0 != .me },
                freshWait: Duration = .milliseconds(150), checkInterval: TimeInterval = 10, checkTimeout: TimeInterval = 0.5,
                check: (@Sendable (Sibling, TimeInterval) async -> Int?)? = nil,
                readLinks: (@Sendable () -> (entries: Int, broken: Int, live: Int))? = nil,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.siblings = siblings
        self.freshWait = freshWait
        self.checkInterval = checkInterval
        self.checkTimeout = checkTimeout
        self.check = check ?? { sibling, timeout in await SiblingDirectory.shared.quickCheck(sibling, timeout: timeout) }
        self.readLinks = readLinks ?? { LinkedEditStore.standard.journalSummary() }
        self.now = now
    }

    /// The status to answer with: the main actor's `fresh()` when it comes within `freshWait`,
    /// else the last one (or a minimal one before there has been any), with `siblings`, `links`,
    /// `fresh` and `statusAt` added. Starts the background checks that are due; waits for none.
    public func answer(fresh: @escaping @MainActor @Sendable () -> [String: JSONValue]) async -> JSONValue {
        startDueChecks()
        let wait = freshWait
        let got: (value: [String: JSONValue], at: Date, fresh: Bool) = await withCheckedContinuation { continuation in
            let once = Once()
            Task { @MainActor [self] in
                let value = fresh()
                let at = now()
                keep(value, at: at)
                if once.claim() { continuation.resume(returning: (value, at, true)) }
            }
            Task { [self] in
                try? await Task.sleep(for: wait)
                guard once.claim() else { return }
                let kept = lock.withLock { last }
                continuation.resume(returning: (kept?.value ?? [:], kept?.at ?? now(), false))
            }
        }
        var object = got.value
        object["fresh"] = .bool(got.fresh)
        object["statusAt"] = .string(Self.iso(got.at))
        object["siblings"] = siblingsJSON()
        object["links"] = linksJSON()
        return .object(object)
    }

    /// What the last background checks found, by sibling slug: `{"reachable": …, "port": …,
    /// "checkedAt": …}`, with `reachable` null and `checkedAt` null before the first check.
    public func siblingsJSON() -> JSONValue {
        let seen = lock.withLock { self.seen }
        return .object(Dictionary(uniqueKeysWithValues: siblings.map { sibling in
            let s = seen[sibling.slug]
            return (sibling.slug, JSONValue.object([
                "reachable": s.map { .bool($0.reachable) } ?? .null,
                "port": s?.port.map { .number(Double($0)) } ?? .null,
                "checkedAt": s.map { .string(Self.iso($0.checkedAt)) } ?? .null,
            ]))
        }))
    }

    /// The link journal as last read: `{"entries", "broken", "live", "readAt"}`, nulls before the first read.
    public func linksJSON() -> JSONValue {
        guard let links = lock.withLock({ self.links }) else {
            return .object(["entries": .null, "broken": .null, "live": .null, "readAt": .null])
        }
        return .object(["entries": .number(Double(links.entries)), "broken": .number(Double(links.broken)),
                        "live": .number(Double(links.live)), "readAt": .string(Self.iso(links.readAt))])
    }

    /// The sibling's last known state (for tests and the app).
    public func seen(_ sibling: Sibling) -> SiblingSeen? { lock.withLock { seen[sibling.slug] } }

    /// Starts the background work that is due: a check of each sibling not checked within
    /// `checkInterval` and not being checked, and a read of the journal likewise.
    public func startDueChecks() {
        let at = now()
        let due: [Sibling] = lock.withLock {
            siblings.filter { s in
                guard !checking.contains(s.slug) else { return false }
                if let started = lastCheckStarted[s.slug], at.timeIntervalSince(started) < checkInterval { return false }
                checking.insert(s.slug)
                lastCheckStarted[s.slug] = at
                return true
            }
        }
        for sibling in due {
            Task.detached(priority: .utility) { [self] in
                let port = await check(sibling, checkTimeout)
                let found = SiblingSeen(reachable: port != nil, port: port, checkedAt: now())
                lock.withLock {
                    seen[sibling.slug] = found
                    checking.remove(sibling.slug)
                }
            }
        }
        let readJournal: Bool = lock.withLock {
            guard !readingLinks else { return false }
            if let started = lastLinksStarted, at.timeIntervalSince(started) < checkInterval { return false }
            readingLinks = true
            lastLinksStarted = at
            return true
        }
        if readJournal {
            Task.detached(priority: .utility) { [self] in
                let summary = readLinks()
                let read = LinksSeen(entries: summary.entries, broken: summary.broken, live: summary.live, readAt: now())
                lock.withLock {
                    links = read
                    readingLinks = false
                }
            }
        }
    }

    private func keep(_ value: [String: JSONValue], at: Date) { lock.withLock { last = (value, at) } }

    private static func iso(_ date: Date) -> String { date.formatted(.iso8601) }

    /// Resumes a continuation once, from whichever of two tasks comes first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }
}
