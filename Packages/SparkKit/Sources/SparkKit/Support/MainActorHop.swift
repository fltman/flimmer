import Foundation

/// The way from a callback whose thread nobody promises to the main actor.
///
/// Drömmer crashed (EXC_BREAKPOINT in `_dispatch_assert_queue_fail` ← `swift_task_isCurrentExecutor`):
/// a CoreAudio property listener written as a closure in a @MainActor class was main-actor
/// isolated, CoreAudio called it on a utility queue, and Swift 6's runtime check trapped.
/// `MainActor.assumeIsolated` in such a callback traps in the same place the first time it is
/// called off the main thread. A callback that may come on any thread (a notification observed
/// with `queue: nil`, key-value observing) reaches the main actor through `run` instead:
/// `Tests/SparkKitTests/OffMainCallbackTests.swift` fails a bare `assumeIsolated` in one.
public enum MainActorHop {
    /// Runs `work` on the main actor: at once when called on the main thread (so what runs on
    /// it keeps its order and timing), else as soon as the main actor is free.
    public static func run(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(work) } else { Task { @MainActor in work() } }
    }
}
