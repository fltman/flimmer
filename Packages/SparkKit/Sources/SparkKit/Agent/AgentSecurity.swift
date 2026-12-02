import Foundation

/// The checks every agent request passes before it is routed.
///
/// - The Host header must name the loopback listener (`127.0.0.1:<port>` or
///   `localhost:<port>`), so a web page cannot reach the API through DNS rebinding.
/// - A request with an `Origin` header, or a `Sec-Fetch-Site` other than `none`, comes from a
///   browser page and is refused; agents (curl, scripts) send neither.
/// - Requests that change something (POST, PATCH, PUT, DELETE) must carry
///   `X-Flimmer-Agent: 1`, which a browser cannot add to a cross-site request without a
///   preflight that this server never answers.
public enum AgentSecurity {
    public static let agentHeader = "X-Flimmer-Agent"
    public static let mutatingMethods: Set<String> = ["POST", "PATCH", "PUT", "DELETE"]

    public static func allowedHosts(port: Int) -> Set<String> { ["127.0.0.1:\(port)", "localhost:\(port)"] }

    /// Nil when the request may proceed.
    public static func check(_ request: AgentHTTPRequest, port: Int) -> AgentAPIError? {
        let host = request.header("host")?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        guard allowedHosts(port: port).contains(host) else {
            return AgentAPIError(.forbidden, "The Host header must be 127.0.0.1:\(port) or localhost:\(port).")
        }
        if request.header("origin") != nil {
            return AgentAPIError(.forbidden, "Requests from web pages (with an Origin header) are not allowed.")
        }
        if let site = request.header("sec-fetch-site"), site.lowercased() != "none" {
            return AgentAPIError(.forbidden, "Requests from web pages are not allowed.")
        }
        if mutatingMethods.contains(request.method), request.header(agentHeader)?.trimmingCharacters(in: .whitespaces) != "1" {
            return AgentAPIError(.forbidden, "\(request.method) requests need the header \(agentHeader): 1.")
        }
        return nil
    }
}
