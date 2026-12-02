import Foundation

/// `projects.open`'s wait for the project window to have loaded the project.
///
/// The window first waits for the last save of a window of the same project that closed with
/// it still on its way (`PreviousCanvasSaveWait`), as it does for the user. That time is not
/// counted in the usual 20 seconds: it ends when the server has answered the save, or the request
/// has timed out. Past `previousSaveLimit` of it the agent is told why (409 `not_available`,
/// reason `previous_save`), and `status.get`'s `opening` says so while it waits.
public struct AgentProjectOpening: Sendable {
    /// The usual wait for the window to load the project.
    public static let limit: TimeInterval = 20
    /// The longest wait for the closed window's save.
    public static let previousSaveLimit: TimeInterval = 60

    private var last: Date
    private var counted: TimeInterval = 0
    private var forPreviousSave: TimeInterval = 0
    /// The window waited for the closed window's save at some point.
    public private(set) var waitedForPreviousSave = false

    public init(start: Date) { last = start }

    /// No signed-in account's id yet (a switch to Work on This Mac on its way, block export B2):
    /// the window would wait for it before it opens anything (`SignedInAccountWait`), so the agent
    /// is told at once instead (409 `not_available`, reason `switching_mode`). Nil: go on.
    public static func refusal(userId: String?) -> AgentAPIError? {
        SignedInAccountWait.usable(userId) == nil ? .switchingMode : nil
    }

    /// One look while it waits: throws when the agent is to be told instead of waiting more.
    public mutating func check(now: Date, waitingForPreviousSave: Bool) throws {
        let step = max(0, now.timeIntervalSince(last))
        last = now
        if waitingForPreviousSave {
            waitedForPreviousSave = true
            forPreviousSave += step
            if forPreviousSave >= Self.previousSaveLimit { throw AgentAPIError.previousSave }
        } else {
            counted += step
            if counted >= Self.limit { throw AgentAPIError(.internal, "The project did not finish opening in 20 seconds.") }
        }
    }
}

public extension AgentAPIError {
    /// `projects.open` while the window waits, past `AgentProjectOpening.previousSaveLimit`, for the
    /// last canvas save of a window of the same project that closed.
    static let previousSave = AgentAPIError(
        .notAvailable,
        "The project is not open yet: Flimmer is waiting for the last canvas save of a window of this project that was closed (the server has not answered it), so that the canvas it shows is not older than the server's. Ask again in a moment, or ask the user: the window offers to open it at once.",
        reason: "previous_save")
}

public extension AgentAPIError {
    /// `projects.open` while Flimmer has no signed-in account yet: it is switching to Work on
    /// This Mac, and the helper there has not signed the user in.
    static let switchingMode = AgentAPIError(
        .notAvailable,
        "The project was not opened: Flimmer is switching to Work on This Mac and nobody is signed in there yet, so the project could not keep its canvas changes on this Mac. Ask again in a moment.",
        reason: "switching_mode")
}
