import Foundation

/// A job's answer, or nil when `limit` passes first: the caller gets whichever comes first, and
/// after the limit it does not wait for the job any more.
///
/// It is NOT a task group: `withTaskGroup` returns only when every child has finished, so a
/// group that races the job against `Task.sleep` and cancels the rest still waits for a job
/// that does not stop when it is cancelled (a save on its way, a continuation nobody resumes),
/// and its "limit" is no limit. Here the job and the limit each run
/// in a task of their own, and the first of them resumes one continuation, once (`ResumeOnce`).
///
/// - The job is never cancelled unless `cancelsJobAtLimit` says so (the Stop rule: a save sent
///   at quit is sent from a task nobody cancels); after the limit it goes on by itself.
/// - `late` gets the job's answer when it comes after the limit (nothing else does).
/// - `sleep` is the limit's wait (tests replace it with a gate; by default `Task.sleep(for:)`).
public func firstOf<T: Sendable>(limit: Duration,
                                 cancelsJobAtLimit: Bool = false,
                                 sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
                                 late: @escaping @Sendable (T) -> Void = { _ in },
                                 _ job: @escaping @Sendable () async -> T) async -> T? {
    let work = Task { await job() }
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let once = ResumeOnce(continuation)
        let timer = Task {
            await sleep(limit)
            guard !Task.isCancelled, once.resume(nil) else { return }
            if cancelsJobAtLimit { work.cancel() }
        }
        Task {
            let answer = await work.value
            timer.cancel()
            if !once.resume(answer) { late(answer) }
        }
    }
}

/// A continuation that only the first `resume` reaches; the rest are told they came too late.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    /// True for the call that resumed the wait.
    func resume(_ value: T) -> Bool {
        let taken = lock.withLock { () -> CheckedContinuation<T, Never>? in
            defer { continuation = nil }
            return continuation
        }
        taken?.resume(returning: value)
        return taken != nil
    }
}
