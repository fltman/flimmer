import Darwin
import Foundation
import Testing

/// The tests' port hand-out (TestPorts.swift).
@Suite struct TestPortsTests {
    @Test func everyPortIsHandedOutOnceAndIsInItsRange() throws {
        var seen = Set<UInt16>()
        for _ in 0..<300 {
            let port = try TestPorts.next()
            #expect(TestPorts.range.contains(port))
            #expect(seen.insert(port).inserted, "port \(port) handed out twice")
        }
        let block = try TestPorts.block(6)
        #expect(block.count == 6 && block.allSatisfy { !seen.contains($0) && TestPorts.range.contains($0) })
    }

    @Test func aPortThatIsNotFreeIsPassedOverAndNoneIsGivenTwice() throws {
        let ports = TestPorts.Allocator(range: 20_000...20_004, start: 20_000, isFree: { $0 != 20_001 })
        #expect(try ports.block(1) == 20_000...20_000)
        #expect(try ports.block(1) == 20_002...20_002, "20001 is busy")
        #expect(try ports.block(2) == 20_003...20_004)
        #expect(throws: TestPorts.Failure.self) { try ports.block(1) }   // all given or busy: never one again
    }

    @Test func portsInARowDoNotWrapAndStartOverAtTheBottom() throws {
        let ports = TestPorts.Allocator(range: 20_000...20_009, start: 20_008, isFree: { _ in true })
        #expect(try ports.block(3) == 20_000...20_002, "20008–20010 would leave the range")
        #expect(try ports.block(1) == 20_003...20_003)
    }

    /// A real socket on a port: the trial bind sees it and passes the port over.
    @Test func aBoundPortIsSeenAsBusy() throws {
        let held = try TestPorts.Held()
        defer { held.close() }
        #expect(!TestPorts.canBind(held.port))
        let ports = TestPorts.Allocator(range: TestPorts.range, start: held.port)
        #expect(try ports.block(1) != held.port...held.port)
    }

    /// Another program's listener on the port in another way than ours (flake2, H3): only on
    /// IPv6, on every address, or with SO_REUSEADDR. The trial bind sees each one, and the port is
    /// not handed out. Before flake2 it bound only 127.0.0.1 and 0.0.0.0: a listener only on IPv6
    /// left the port free, and a client that goes to `localhost` may try ::1 first.
    @Test(arguments: OtherListener.allCases)
    func aPortAnotherListenerHasInAnotherWayIsNotHandedOut(_ kind: OtherListener) throws {
        let port = try TestPorts.next()
        let fd = try kind.listen(port)
        defer { close(fd) }
        #expect(!TestPorts.canBind(port), "\(kind): the trial bind did not see the listener on \(port)")
        let ports = TestPorts.Allocator(range: port...port, start: port)
        #expect(throws: TestPorts.Failure.self, "\(kind): \(port) was handed out") { try ports.block(1) }
    }

    enum OtherListener: String, CaseIterable, CustomTestStringConvertible {
        case ipv6AnyBothFamilies = "[::]:P"
        case ipv6AnyOnly = "[::]:P, IPV6_V6ONLY"
        case ipv6Loopback = "[::1]:P"
        case ipv4AnyReuseAddr = "*:P, SO_REUSEADDR"
        case ipv6AnyReuseAddr = "[::]:P, SO_REUSEADDR"
        var testDescription: String { rawValue }

        /// A listening socket on `port`, made this way.
        func listen(_ port: UInt16) throws -> Int32 {
            let six = self != .ipv4AnyReuseAddr
            let fd = socket(six ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
            try #require(fd >= 0, "socket: errno \(errno)")
            var one: Int32 = 1, v6only: Int32 = self == .ipv6AnyOnly ? 1 : 0
            if six { setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6only, socklen_t(MemoryLayout<Int32>.size)) }
            if self == .ipv4AnyReuseAddr || self == .ipv6AnyReuseAddr {
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
            }
            let bound = six ? TestPorts.bind6(fd, port, self == .ipv6Loopback ? in6addr_loopback : in6addr_any)
                            : TestPorts.bind(fd, port, INADDR_ANY)
            let error = errno
            guard bound, Darwin.listen(fd, 4) == 0 else {
                close(fd)
                Issue.record("\(self): bind or listen on \(port) failed, errno \(error)")
                throw TestPorts.Failure.exhausted(1)
            }
            return fd
        }
    }

    /// A held port refuses a connection at once (ECONNREFUSED, not a time limit).
    @Test func aHeldPortRefusesConnections() throws {
        let held = try TestPorts.Held()
        defer { held.close() }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { close(fd) }
        var sin = sockaddr_in()
        sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sin.sin_family = sa_family_t(AF_INET)
        sin.sin_port = held.port.bigEndian
        sin.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        let start = ContinuousClock.now
        let result = withUnsafePointer(to: &sin) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        let error = errno
        #expect(result != 0 && error == ECONNREFUSED, "connect: \(result), errno \(error)")
        #expect(ContinuousClock.now - start < .seconds(1), "refused at once, not after a time limit")
    }

    /// No test server chooses a port of its own: not a random one in a fixed range (they overlapped
    /// each other and the kernel's ephemeral range) and not the kernel's (`.any`). TestPorts does.
    @Test func noTestServerChoosesItsOwnPort() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let own: Set<String> = ["TestPorts.swift", "TestPortsTests.swift"]
        var found: [String] = []
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.pathExtension == "swift" && !own.contains(url.lastPathComponent) {
            for (index, line) in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                for needle in ["UInt16.random(in:", "port: .any", "on: .any"] where code.contains(needle) {
                    found.append("\(url.lastPathComponent):\(index + 1): \(needle)")
                }
            }
        }
        #expect(found.isEmpty, "use TestPorts.next() or TestPorts.block(_:): \(found.joined(separator: "; "))")
    }
}
