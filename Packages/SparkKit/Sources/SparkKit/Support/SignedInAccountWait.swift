import Foundation
import Observation

/// A project is never open without its canvas journal. The journal is the
/// signed-in account's (`CanvasJournal`, per user id), so a project window opened while the app
/// has no account's id waits for one before it reads the canvas and makes its session.
///
/// That happens in one place in the app: the switch from a server to Work on This Mac clears the
/// user at once, but the phase stays signed in until the helper on this Mac has answered and
/// signed the user in again (`AppSession.switchMode`, then `startLocal`). A project opened in
/// those seconds used to open without a journal; its canvas changes could not be kept on this
/// Mac. Now the window waits, and past `showAfter` (0.3 s, as `PreviousCanvasSaveWait`) it says
/// "Byter till den här Macen…". There is no Stopp: opening without the journal is what this
/// prevents. The wait ends when the id comes, or when the window goes away (the task is
/// cancelled, for instance because the phase leaves signed-in). An agent's `projects.open` is
/// told at once instead (`AgentProjectOpening.refusal(userId:)`).
@MainActor
@Observable
public final class SignedInAccountWait {
    /// How long a wait goes unseen: an id that comes in time shows nothing.
    public nonisolated static let showAfter: Duration = .milliseconds(300)

    /// It waits now.
    public private(set) var isWaiting = false
    /// It has waited longer than `showAfter`: the window shows the line.
    public private(set) var isShown = false

    @ObservationIgnored private let showAfter: Duration
    @ObservationIgnored private var wake: CheckedContinuation<Void, Never>?

    public init(showAfter: Duration = SignedInAccountWait.showAfter) {
        self.showAfter = showAfter
    }

    /// An id a journal can be kept for: not nil, not empty.
    public nonisolated static func usable(_ userId: String?) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return userId
    }

    /// The signed-in account's id, read with `read` from an observable source (the app's
    /// `AppSession.user`): at once when there is one, otherwise when it comes. Nil only when the
    /// caller was cancelled. Never an empty id.
    public func userId(_ read: @escaping @MainActor () -> String?) async -> String? {
        if let id = Self.usable(read()) { return id }
        isWaiting = true
        let shows = Task { [weak self, showAfter] in
            try? await Task.sleep(for: showAfter)
            guard !Task.isCancelled, let self, self.isWaiting else { return }
            self.isShown = true
        }
        defer {
            shows.cancel()
            isWaiting = false
            isShown = false
        }
        while !Task.isCancelled {
            // Nothing suspends between the read above (or the last one) and the observation:
            // no change is missed.
            await nextChange(of: read)
            if let id = Self.usable(read()) { return id }
        }
        return nil
    }

    /// Until what `read` reads changes, or the caller is cancelled.
    private func nextChange(of read: @escaping @MainActor () -> String?) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                wake = continuation
                withObservationTracking {
                    _ = read()
                } onChange: { [weak self] in
                    Task { @MainActor in self?.wakeUp() }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.wakeUp() }
        }
    }

    private func wakeUp() {
        let continuation = wake
        wake = nil
        continuation?.resume()
    }

    /// "Byter till den här Macen…"
    public nonisolated static var message: String { L("projectOpen.waitingForAccount") }
}
