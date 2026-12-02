import Foundation
import Network
import Testing
@testable import SparkKit

/// The agent server counted a connection out at
/// `.failed` AND at `.cancelled`. A connection that fails and is then cancelled (a client that
/// resets before it has sent its request: the receive fails and cancels) reports both, so the
/// count went below the connections that were open and `maxConnections` no longer held. Now
/// each connection leaves the count once.
@Suite(.serialized) struct AgentConnectionCountTests {
    @Test func aConnectionLeavesTheCountOnceWhateverStatesFollow() {
        let slot = AgentHTTPServer.ConnectionSlot()
        #expect(!AgentHTTPServer.leaves(.ready, slot))
        #expect(AgentHTTPServer.leaves(.failed(.posix(.ECONNRESET)), slot), "the first end counts")
        #expect(!AgentHTTPServer.leaves(.cancelled, slot), "the cancel after the failure does not count again")
        #expect(!AgentHTTPServer.leaves(.failed(.posix(.ECONNRESET)), slot))
        let plain = AgentHTTPServer.ConnectionSlot()
        #expect(AgentHTTPServer.leaves(.cancelled, plain) && !AgentHTTPServer.leaves(.cancelled, plain))
    }

    /// Connects to 127.0.0.1:`port`, sends half a request head, and resets the connection
    /// (SO_LINGER 0: an RST, not a FIN), as a client that goes away in the middle.
    private func resetHalfway(port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { Darwin.close(fd); return false }
        let half = "GET /api/v1 HTTP/1.1\r\nHost: 127.0.0.1\r\n"   // no blank line: the head is not complete
        _ = half.withCString { Darwin.send(fd, $0, strlen($0), 0) }
        usleep(150_000)   // the server has taken it and waits for the rest
        var option = linger(l_onoff: 1, l_linger: 0)
        setsockopt(fd, SOL_SOCKET, SO_LINGER, &option, socklen_t(MemoryLayout<linger>.size))
        Darwin.close(fd)
        return true
    }

    @Test func aClientThatResetsHalfwayLeavesTheCountAtZeroNotBelow() async throws {
        let server = AgentHTTPServer(handler: TestServerMark.marking { _, _ in .json(.object(["ok": .bool(true)])) })
        let port = try await server.start(ports: try TestPorts.block(3))
        defer { server.stop() }
        for _ in 0..<3 { #expect(resetHalfway(port: port)) }
        // Then an ordinary request, answered and closed by the server.
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/v1")!)
        request.timeoutInterval = 10
        _ = try? await URLSession.shared.data(for: request)
        let deadline = Date().addingTimeInterval(5)
        while server.connectionCount != 0, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))   // every state the connections go through has come
        #expect(server.connectionCount == 0, "each connection left the count once (with .failed and .cancelled both counted it went below zero)")
    }
}
