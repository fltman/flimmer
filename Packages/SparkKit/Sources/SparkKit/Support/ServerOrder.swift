import Foundation
import Observation

/// One call at a time per target, and the latest value wins: what the
/// controls show changes at once, while the server gets the values in the order they were made
/// and never an older one after a newer. A value set while a call is on its way replaces the one
/// waiting; when the call is done only the latest is sent. A failure puts the control back to
/// what the server has (`confirmed`), drops what was waiting and keeps the reason. Targets are
/// independent: two targets never wait for each other.
@MainActor
@Observable
public final class LatestValueQueue<Key: Hashable & Sendable, Value: Equatable & Sendable> {
    @ObservationIgnored private let send: @MainActor (Key, Value) async throws -> Void
    private var shownValues: [Key: Value] = [:]
    private var confirmedValues: [Key: Value] = [:]
    private var failures: [Key: any Error] = [:]
    @ObservationIgnored private var waiting: [Key: Value] = [:]
    private var running: [Key: Task<Void, Never>] = [:]

    public init(send: @escaping @MainActor (Key, Value) async throws -> Void) {
        self.send = send
    }

    /// Shows `value` now and sends it now, or after the call on its way. `confirmed` is what the
    /// server has, used until a call of this queue has said otherwise.
    public func set(_ key: Key, _ value: Value, confirmed: Value) {
        if confirmedValues[key] == nil { confirmedValues[key] = confirmed }
        shownValues[key] = value
        failures[key] = nil
        if running[key] != nil {
            waiting[key] = value
        } else {
            start(key, value)
        }
    }

    private func start(_ key: Key, _ value: Value) {
        running[key] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.send(key, value)
                self.confirmedValues[key] = value
            } catch {
                self.failures[key] = error
                self.waiting[key] = nil
                self.shownValues[key] = self.confirmedValues[key]
                self.running[key] = nil
                return
            }
            if let next = self.waiting.removeValue(forKey: key), next != self.confirmedValues[key] {
                self.start(key, next)
            } else {
                self.running[key] = nil
            }
        }
    }

    /// What the control shows (nil: nothing set yet).
    public func shown(_ key: Key) -> Value? { shownValues[key] }
    /// What the server has, as far as this queue knows.
    public func confirmed(_ key: Key) -> Value? { confirmedValues[key] }
    /// A call for `key` is on its way: the row shows a small spinner.
    public func isSending(_ key: Key) -> Bool { running[key] != nil }
    /// Why the last call for `key` failed (cleared by the next value).
    public func failure(_ key: Key) -> (any Error)? { failures[key] }

    /// What the server has, read again (a reload): taken when nothing is on its way or waiting.
    public func adopt(_ key: Key, _ value: Value) {
        guard running[key] == nil else { return }
        confirmedValues[key] = value
        shownValues[key] = value
    }

    /// Waits until no call is on its way.
    public func idle() async {
        while let task = running.values.first { await task.value }
    }
}

/// A button that waits on the server takes no second click:
/// while `run` is on its way for a key, another `run` for the same key does nothing. The view
/// disables the button and shows a spinner while `isWorking`.
@MainActor
@Observable
public final class InFlight<Key: Hashable & Sendable> {
    private var working: Set<Key> = []

    public init() {}

    public func isWorking(_ key: Key) -> Bool { working.contains(key) }

    /// Runs `work`, or does nothing (false) when `key` is already on its way.
    @discardableResult
    public func run(_ key: Key, _ work: () async -> Void) async -> Bool {
        guard !working.contains(key) else { return false }
        working.insert(key)
        defer { working.remove(key) }
        await work()
        return true
    }
}
