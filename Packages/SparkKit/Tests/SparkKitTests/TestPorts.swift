import Darwin
import Foundation
import Network

/// Ports for the tests' own servers: unique in this process, out of 20000–29999, and each one
/// bound on trial before it is handed out.
///
///     let port = try TestPorts.next()            // one
///     let ports = try TestPorts.block(6)         // six in a row (a server that falls back to the next)
///
/// Why. The servers chose a random base in fixed ranges (41 000–59 000, 49 100–51 000, …) and
/// `LoopbackListener` let the kernel choose (`port: .any`, 49 152–65 535). Those overlap each
/// other and the kernel's ephemeral range, and Swift Testing runs the suites in parallel in one
/// process: a port one test had just stopped could be another test's the moment after, so a
/// "closed" port answered (ServerCheckTests.closedPortIsUnreachable) or a server got a request
/// meant for another (SecretSessionTests' redirect test, SiblingSecondTryTests), 2026-11-26.
///
/// 20 000–29 999 is under the ephemeral range and away from the sibling apps' ports (9001–9419).
/// Something else on the Mac may still use a port there, or another test process at the same
/// time: so every port is bound on trial (127.0.0.1, 0.0.0.0, ::1 and ::, without SO_REUSEADDR)
/// and a busy one is passed over. A port that could not be bound is never handed out, and no port is
/// handed out twice in one process. Two processes at once start at different places (a random
/// start), and the trial bind keeps them apart for what is already bound. A source test
/// (TestPortsTests) fails `UInt16.random(in:` and `port: .any` / `on: .any` in the tests.
enum TestPorts {
    static let range: ClosedRange<UInt16> = 20_000...29_999

    enum Failure: Error, CustomStringConvertible {
        case exhausted(Int)
        var description: String {
            switch self { case .exhausted(let count): "TestPorts: no \(count) free ports in a row left in \(TestPorts.range)" }
        }
    }

    /// The hand-out, testable: where it starts and how it tells a free port.
    final class Allocator: @unchecked Sendable {
        private let lock = NSLock()
        private let range: ClosedRange<UInt16>
        private var cursor: UInt16
        private var given = Set<UInt16>()
        private let isFree: @Sendable (UInt16) -> Bool

        init(range: ClosedRange<UInt16>, start: UInt16, isFree: @escaping @Sendable (UInt16) -> Bool = TestPorts.canBind) {
            self.range = range
            self.cursor = range.contains(start) ? start : range.lowerBound
            self.isFree = isFree
        }

        /// `count` ports in a row, each free on trial and none handed out before.
        func block(_ count: Int) throws -> ClosedRange<UInt16> {
            precondition(count >= 1)
            return try lock.withLock {
                let size = range.count
                var tried = 0
                while tried < size {
                    let first = cursor
                    // Ports in a row may not wrap past the top of the range.
                    if Int(first) + count - 1 > Int(range.upperBound) {
                        tried += Int(range.upperBound) - Int(first) + 1
                        cursor = range.lowerBound
                        continue
                    }
                    let candidates = (0..<count).map { first + UInt16($0) }
                    let next = Int(first) + 1 > Int(range.upperBound) ? range.lowerBound : first + 1
                    if candidates.allSatisfy({ !given.contains($0) && isFree($0) }) {
                        given.formUnion(candidates)
                        let after = Int(first) + count
                        cursor = after > Int(range.upperBound) ? range.lowerBound : UInt16(after)
                        return first...(first + UInt16(count - 1))
                    }
                    cursor = next
                    tried += 1
                }
                throw Failure.exhausted(count)
            }
        }
    }

    static let shared = Allocator(range: range, start: UInt16.random(in: range))

    /// One free port of its own.
    static func next() throws -> UInt16 { try shared.block(1).lowerBound }

    /// `count` free ports in a row of its own.
    static func block(_ count: Int) throws -> ClosedRange<UInt16> { try shared.block(count) }

    /// A listener on 127.0.0.1 at a port of its own, ready. `configure` sets its handlers before it
    /// starts. A port taken in the moment between the trial bind and this one (another process)
    /// fails the listener, and the next port is tried, five at most.
    static func listener(_ parameters: () -> NWParameters = { .tcp }, configure: (NWListener) -> Void) async throws -> (NWListener, UInt16) {
        for _ in 0..<5 {
            let port = try next()
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else { continue }
            let given = parameters()
            given.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpointPort)
            given.allowLocalEndpointReuse = false
            let listener = try NWListener(using: given)
            configure(listener)
            let ready: Bool = await withCheckedContinuation { continuation in
                let once = Once()
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready: if once.claim() { continuation.resume(returning: true) }
                    case .failed, .waiting, .cancelled: if once.claim() { continuation.resume(returning: false) }
                    default: break
                    }
                }
                listener.start(queue: .global())
            }
            if ready { return (listener, port) }
            listener.cancel()
        }
        throw Failure.exhausted(1)
    }

    /// True the first time only (a continuation is resumed once).
    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { defer { done = true }; return !done } }
    }

    /// A port that refuses every connection at once, and that nobody else can bind while it is
    /// held. A socket bound to it and never listening does NOT do it on macOS: the kernel drops
    /// the SYN without a reset, and a connection waits for its time limit (measured, 2026-11-26).
    /// So the port is held by a socket bound to it and connected to a listener of its own on
    /// another port: a connection from anyone else finds no listener on the port and is refused
    /// (a reset, ECONNREFUSED), and the bound socket keeps every other bind off it. A port a server
    /// was started and stopped on could be anyone's the moment after (2026-11-26).
    final class Held: @unchecked Sendable {
        let port: UInt16
        private let lock = NSLock()
        private var fds: [Int32]

        init() throws {
            for _ in 0..<20 {
                let port = try TestPorts.next(), peer = try TestPorts.next()
                let listening = socket(AF_INET, SOCK_STREAM, 0), holder = socket(AF_INET, SOCK_STREAM, 0)
                if listening >= 0, holder >= 0, TestPorts.bind(listening, peer, INADDR_LOOPBACK), listen(listening, 4) == 0,
                   TestPorts.bind(holder, port, INADDR_LOOPBACK), TestPorts.connect(holder, peer) {
                    self.port = port
                    self.fds = [holder, listening]
                    return
                }
                if listening >= 0 { Darwin.close(listening) }
                if holder >= 0 { Darwin.close(holder) }
            }
            throw Failure.exhausted(1)
        }

        func close() { lock.withLock { fds.forEach { Darwin.close($0) }; fds = [] } }
        deinit { close() }
    }

    private static let keptLock = NSLock()
    nonisolated(unsafe) private static var kept: [Held] = []

    /// A closed port held for the rest of the process (for helpers that hand out only the number).
    static func closedForGood() throws -> UInt16 {
        let held = try Held()
        keptLock.withLock { kept.append(held) }
        return held.port
    }

    static func connect(_ fd: Int32, _ port: UInt16) -> Bool {
        var sin = address(port, INADDR_LOOPBACK)
        return withUnsafePointer(to: &sin) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    private static func address(_ port: UInt16, _ address: in_addr_t) -> sockaddr_in {
        var sin = sockaddr_in()
        sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sin.sin_family = sa_family_t(AF_INET)
        sin.sin_port = port.bigEndian
        sin.sin_addr = in_addr(s_addr: address.bigEndian)
        return sin
    }

    static func bind(_ fd: Int32, _ port: UInt16, _ address: in_addr_t) -> Bool {
        var sin = Self.address(port, address)
        return withUnsafePointer(to: &sin) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    /// The port can be bound now: on 127.0.0.1, 0.0.0.0, ::1 and ::, without SO_REUSEADDR, so a
    /// listener on any of them makes it busy. The trial socket is closed at once; one that never
    /// listened or connected leaves nothing behind.
    ///
    /// The IPv6 binds (flake2, H3): a listener only on IPv6 (`[::1]:P`, or `[::]:P` with
    /// IPV6_V6ONLY) leaves both IPv4 binds free, and a client that goes to `localhost` may try ::1
    /// first and reach it. `[::]` is bound as both families (IPV6_V6ONLY off), so it also sees
    /// IPv4. A Mac without IPv6 on loopback (EADDRNOTAVAIL, EAFNOSUPPORT) is not a busy port.
    @Sendable static func canBind(_ port: UInt16) -> Bool {
        for address in [INADDR_LOOPBACK, INADDR_ANY] {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            if !bind(fd, port, address) { return false }
        }
        for address in [in6addr_loopback, in6addr_any] {
            let fd = socket(AF_INET6, SOCK_STREAM, 0)
            guard fd >= 0 else { if errno == EAFNOSUPPORT { continue }; return false }
            defer { Darwin.close(fd) }
            var off: Int32 = 0
            setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
            if !bind6(fd, port, address) {
                if errno == EADDRNOTAVAIL || errno == EAFNOSUPPORT { continue }
                return false
            }
        }
        return true
    }

    static func address6(_ port: UInt16, _ address: in6_addr) -> sockaddr_in6 {
        var sin6 = sockaddr_in6()
        sin6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        sin6.sin6_family = sa_family_t(AF_INET6)
        sin6.sin6_port = port.bigEndian
        sin6.sin6_addr = address
        return sin6
    }

    static func bind6(_ fd: Int32, _ port: UInt16, _ address: in6_addr) -> Bool {
        var sin6 = address6(port, address)
        return withUnsafePointer(to: &sin6) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        } == 0
    }
}
