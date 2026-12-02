import Foundation

/// The report of missing files read again (`MissingMediaRefresh`), awaitable:
/// `refresh` returns when a read that began after it was asked has landed. Before, a request
/// while a read was on its way only asked for one more read and returned at once, before the
/// marks had followed; an agent's `assets.delete` then answered with the old marks in place.
@MainActor
public final class MissingMediaReads {
    private var refresh = MissingMediaRefresh()
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Reads the report for `trigger` (`read` reads it and adopts it), one read at a time. A call
    /// while a read is on its way waits for that read and the one more it asks for.
    public func refresh(_ trigger: MissingMediaRefresh.Trigger, now: Date = Date(), read: @escaping @MainActor () async -> Void) async {
        guard refresh.request(trigger, now: now) else {
            if refresh.isReading { await withCheckedContinuation { waiting.append($0) } }
            return
        }
        repeat { await read() } while refresh.finished(now: Date())
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume() }
    }

    /// A read is on its way.
    public var isReading: Bool { refresh.isReading }
}
