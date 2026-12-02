import Foundation

/// What happened to one sibling call, read from its tool result: what the Copilot card shows
/// for it (an SF Symbol and a label in the app's language), so the card matches the summary.
public enum SiblingCallStatus: String, Sendable, Hashable, CaseIterable {
    case done, failed, reverted, skipped, cancelled
    /// Skipped because this call was what made the turn invalid (unknown tool, bad args).
    case invalid

    /// A result without `status` is an endpoint's own answer (a measurement, a finished job): done.
    public init(_ result: SiblingToolResult) {
        switch result.result["status"]?.stringValue {
        case "failed": self = .failed
        case "reverted": self = .reverted
        case "skipped": self = result.result["error"] == nil ? .skipped : .invalid
        case let word? where Self.isCanceled(word): self = .cancelled
        default: self = .done
        }
    }

    /// The word Flimmer WRITES for a canceled call or job, to a model and to an agent:
    /// American spelling, as the series' job statuses (the series' shared rules).
    public static let canceledWord = "canceled"

    /// Whether a status Flimmer READS means canceled: a sibling may write either spelling
    /// (`cancelled` was the series' word until 2026-11-17).
    public static func isCanceled(_ status: String?) -> Bool { status == "canceled" || status == "cancelled" }

    public var systemImage: String {
        switch self {
        case .done: StatusKind.successSymbol
        // An error is the octagon, here as everywhere (`xmark.circle` means "clear" or "remove").
        case .failed: StatusKind.errorSymbol
        case .reverted: "arrow.uturn.backward.circle"
        case .skipped: "minus.circle"
        case .cancelled: "stop.circle"
        // A fault in the plan is an error too (the triangle is a warning and nothing else);
        // the row's own word tells the two apart.
        case .invalid: StatusKind.errorSymbol
        }
    }

    /// The state the row is in, for its colour: done, or an error. The rest are neutral.
    public var kind: StatusKind? {
        switch self {
        case .done: .success
        case .failed, .invalid: .error
        case .reverted, .skipped, .cancelled: nil
        }
    }

    public var label: String {
        switch self {
        case .done: L("siblingCall.done")
        case .failed: L("siblingCall.failed")
        case .reverted: L("siblingCall.reverted", Sibling.jammer.displayName)
        case .skipped: L("siblingCall.skipped")
        case .cancelled: L("siblingCall.canceled")
        case .invalid: L("siblingCall.invalid")
        }
    }

    /// The label for a call to `sibling` ("Ångrat i Glimmer").
    public func label(in sibling: Sibling?) -> String {
        guard self == .reverted, let sibling else { return label }
        return L("siblingCall.reverted", sibling.displayName)
    }

    /// The English reason of a step skipped because an earlier one failed (`SiblingRoundTrip.skipped`).
    static let earlierCallFailed = "an earlier call failed"

    /// What the card says under a step's row: why it was skipped, in the app's language. `userReason` is
    /// the run's own reason for that call, for the user (`Outcome.skipReasons`); without one, the one
    /// reason every run shares is said in the app's language, and any other (English, for the model) is
    /// not shown. Nil for a step that was not skipped.
    public static func note(for result: SiblingToolResult, userReason: String?) -> String? {
        guard SiblingCallStatus(result) == .skipped else { return nil }
        if let userReason = userReason?.trimmingCharacters(in: .whitespacesAndNewlines), !userReason.isEmpty { return userReason }
        return result.result["reason"]?.stringValue == earlierCallFailed ? L("siblingCall.earlierFailed") : nil
    }

    /// The row's help and accessibility value: the label, and the reason when there is one.
    public static func rowValue(label: String, note: String?) -> String {
        guard let note, !note.isEmpty else { return label }
        return "\(label): \(note)"
    }

    /// Every call is done: what the card's checkmark goes by (the state, never the title's words).
    public static func allDone(_ statuses: [SiblingCallStatus]) -> Bool { statuses.allSatisfy { $0 == .done } }

    /// The card's button after a run: "Klart" only when every call is done.
    public static func cardTitle(_ statuses: [SiblingCallStatus]) -> String {
        if allDone(statuses) { return L("siblingCall.card.done") }
        if statuses.contains(.cancelled) { return L("siblingCall.card.canceled") }
        return statuses.contains(.done) ? L("siblingCall.card.partly") : L("siblingCall.card.notRun")
    }
}
