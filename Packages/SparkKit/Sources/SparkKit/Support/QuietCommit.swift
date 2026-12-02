import Foundation

/// Gathers a quick series of presses on the same thing (⌥↓ five times on a take group, a
/// stepper clicked three times) into ONE change: `push` shows each press at once (the caller
/// does), and `commit` gets the series' first `before` and last `after` once it has been quiet
/// for `delay`, when a press on another thing comes, or at `flush()`. One series is one undo
/// step.
@MainActor
public final class QuietCommit<Key: Equatable, Value> {
    public typealias Commit = @MainActor (_ key: Key, _ before: Value, _ after: Value) -> Void

    private let delay: Duration
    private let commit: Commit
    private var series: (key: Key, before: Value, after: Value)?
    private var timer: Task<Void, Never>?

    public init(delay: Duration = .milliseconds(600), commit: @escaping Commit) {
        self.delay = delay
        self.commit = commit
    }

    /// True while a series waits to be sent.
    public var isPending: Bool { series != nil }

    /// The value the series has reached for `key` (nil: no series for it).
    public func latest(for key: Key) -> Value? {
        guard let series, series.key == key else { return nil }
        return series.after
    }

    /// One press: from `before` to `after`. A press on another key sends the series before it.
    public func push(_ key: Key, before: Value, after: Value) {
        if let open = series, open.key != key { flush() }
        if let open = series {
            series = (key, open.before, after)
        } else {
            series = (key, before, after)
        }
        timer?.cancel()
        let delay = delay
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Sends the series now (the view goes away, another edit comes).
    public func flush() {
        timer?.cancel()
        timer = nil
        guard let open = series else { return }
        series = nil
        commit(open.key, open.before, open.after)
    }
}

/// Holds a `QuietCommit` a view makes the first time it needs one (a view's commit closure
/// cannot be made where its stored properties are).
@MainActor
public final class QuietCommitSlot<Key: Equatable, Value> {
    private var made: QuietCommit<Key, Value>?

    public init() {}

    /// The commit, made by `make` the first time.
    public func callAsFunction(_ make: () -> QuietCommit<Key, Value>) -> QuietCommit<Key, Value> {
        if let made { return made }
        let commit = make()
        made = commit
        return commit
    }

    /// Sends what is waiting (the view goes away).
    public func flush() { made?.flush() }
}
