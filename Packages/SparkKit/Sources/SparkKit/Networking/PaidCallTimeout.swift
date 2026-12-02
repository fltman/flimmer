import Foundation

/// The paid JSON calls whose answer can take the model minutes: the
/// shot suggestions and the relationship graph. URLSession's own limit (60 s without a
/// byte) used to end the app's request while the server still waited for the model (up to
/// 180 s there): the model was paid for, the answer was lost, and a new try paid again. The app
/// now waits longer than the server does, so it never gives up first; and the server keeps the
/// answer under the run's id (`PaidRunIds`) for a try after a lost connection.
public enum PaidCallTimeout {
    /// How long the app waits for an answer: longer than the server's 180 s for the model.
    public static let seconds: TimeInterval = 200

    /// The paths (their ends) that get `seconds`.
    static let paths = ["/suggestions/analyze", "/screenplay/analyze-relationships"]

    /// `seconds` for a request to one of `paths`; any other request is left as it is.
    static func apply(_ request: inout URLRequest) {
        guard let path = request.url?.path(), paths.contains(where: { path.hasSuffix($0) }) else { return }
        request.timeoutInterval = max(request.timeoutInterval, seconds)
    }
}
