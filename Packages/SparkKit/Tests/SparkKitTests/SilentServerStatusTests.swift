import Foundation
import Network
import Testing
@testable import SparkKit

/// The window's status says "Connecting…" while the server does not answer, and live again when
/// it does. The canvas's and the screenplay's live documents never pinged:
/// a frozen server keeps its connections open, so `receive()` waited forever and the status
/// stayed live. They ping now (`WebSocketKeepAlive.liveDocument`, every 5 s, 5 s to answer); an
/// unanswered ping closes the connection, the status goes to connecting, and the reconnect that
/// follows brings it back when the server answers again.
@Suite(.serialized) struct SilentServerStatusTests {
    /// A web socket server (Network's, so the handshake and the frames are real) that answers
    /// pings while it is awake. Asleep, it answers nothing: no pong, and a new connection is
    /// held unopened, as a frozen server's would be, until it wakes.
    final class SleepyServer: @unchecked Sendable {
        let listener: NWListener
        let port: UInt16
        private let lock = NSLock()
        private var asleep = false
        private var held: [NWConnection] = []
        private var open: [NWConnection] = []
        private var _connections = 0
        private var _pongs = 0
        let hello: String

        var connections: Int { lock.withLock { _connections } }
        var pongs: Int { lock.withLock { _pongs } }

        init(hello: String) async throws {
            self.hello = hello
            let box = Box<SleepyServer>()
            let (listener, port) = try await TestPorts.listener({
                let ws = NWProtocolWebSocket.Options()
                ws.autoReplyPing = false
                let parameters = NWParameters.tcp
                parameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
                return parameters
            }) { listener in
                listener.newConnectionHandler = { connection in box.value?.arrived(connection) }
            }
            self.listener = listener
            self.port = port
            box.value = self
        }
        deinit { listener.cancel(); lock.withLock { open + held }.forEach { $0.cancel() } }

        func sleep() { lock.withLock { asleep = true } }

        func wake() {
            let waiting = lock.withLock { () -> [NWConnection] in asleep = false; defer { held = [] }; return held }
            waiting.forEach(serve)
        }

        private func arrived(_ connection: NWConnection) {
            let hold = lock.withLock { () -> Bool in
                _connections += 1
                if asleep { held.append(connection) }
                return asleep
            }
            if !hold { serve(connection) }
        }

        private func serve(_ connection: NWConnection) {
            lock.withLock { open.append(connection) }
            connection.start(queue: .global())
            let text = NWProtocolWebSocket.Metadata(opcode: .text)
            connection.send(content: Data(hello.utf8), contentContext: NWConnection.ContentContext(identifier: "hello", metadata: [text]),
                            isComplete: true, completion: .contentProcessed { _ in })
            receive(connection)
        }

        private func receive(_ connection: NWConnection) {
            connection.receiveMessage { [weak self] data, context, _, error in
                guard let self, error == nil else { return }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if metadata?.opcode == .ping, !self.lock.withLock({ self.asleep }) {
                    let pong = NWProtocolWebSocket.Metadata(opcode: .pong)
                    connection.send(content: data ?? Data(), contentContext: NWConnection.ContentContext(identifier: "pong", metadata: [pong]),
                                    isComplete: true, completion: .contentProcessed { _ in })
                    self.lock.withLock { self._pongs += 1 }
                }
                self.receive(connection)
            }
        }
    }

    final class Box<T: AnyObject>: @unchecked Sendable {
        private let lock = NSLock()
        private weak var _value: T?
        var value: T? { get { lock.withLock { _value } } set { lock.withLock { _value = newValue } } }
    }

    static func api(_ port: UInt16) -> APIClient {
        APIClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")))
    }

    /// A short ping for the test; the app's is `liveDocument`.
    static let quick = WebSocketKeepAlive.Timing(interval: .milliseconds(150), timeout: .milliseconds(300))

    @Test @MainActor func theCanvasSaysConnectingWhileTheServerIsSilentAndLiveWhenItAnswers() async throws {
        let server = try await SleepyServer(hello: #"{"type":"snapshot","clientId":1,"role":"editor","nodes":[]}"#)
        let sync = BridgeCanvasSync(api: Self.api(server.port), projectId: "p1", user: .init(name: "Anna", colorHex: "#FF0000", avatarURL: nil),
                                    session: URLSession(configuration: .ephemeral), keepAlive: Self.quick)
        let canvas = CanvasModel(nodes: [], sync: sync)
        await canvas.start()
        try #require(await TestWait.until { canvas.isConnected }, "connected")
        // Awake, it stays live: the pings are answered (a long quiet session is not a silent server).
        try await Task.sleep(for: .seconds(1))
        #expect(canvas.isConnected && server.pongs >= 2, "\(server.pongs) pongs")
        // Asleep: connecting, within a ping and its time to answer.
        server.sleep()
        #expect(await TestWait.until(5) { !canvas.isConnected }, "the status says connecting")
        // Awake again: live again.
        server.wake()
        #expect(await TestWait.until(10) { canvas.isConnected }, "live again when the server answers")
        #expect(server.connections >= 2, "it connected again")
        await canvas.stop()
    }

    @Test func theScreenplaysConnectionGoesTheSameWay() async throws {
        let server = try await SleepyServer(hello: #"{"type":"snapshot","blocks":[],"role":"editor"}"#)
        let transport = WebSocketScreenplayTransport(api: Self.api(server.port), scriptId: "s1", session: URLSession(configuration: .ephemeral),
                                                     keepAlive: Self.quick)
        let heard = Heard()
        let listen = Task { for await frame in transport.incoming { heard.add(frame) } }
        defer { listen.cancel() }
        await transport.start()
        try #require(await TestWait.until { heard.frames >= 1 }, "the snapshot came")
        try await Task.sleep(for: .seconds(1))
        #expect(heard.connects == 1, "awake: no reconnect (\(heard.connects))")
        server.sleep()
        // A reconnect (`nil`, which sets the session's isConnected to false until its snapshot).
        #expect(await TestWait.until(5) { heard.connects >= 2 }, "the dropped connection is noticed")
        server.wake()
        let before = heard.frames
        #expect(await TestWait.until(10) { heard.frames > before }, "a snapshot again when the server answers")
        await transport.stop()
    }

    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var _connects = 0, _frames = 0
        func add(_ frame: Data?) { lock.withLock { if frame == nil { _connects += 1 } else { _frames += 1 } } }
        var connects: Int { lock.withLock { _connects } }
        var frames: Int { lock.withLock { _frames } }
    }

    /// The timings: the event socket's are unchanged; the live documents' answer within seconds.
    @Test func theTimings() {
        #expect(WebSocketKeepAlive.Timing.events == .init(interval: .seconds(25), timeout: .seconds(25)))
        #expect(WebSocketKeepAlive.Timing.liveDocument == .init(interval: .seconds(5), timeout: .seconds(5)))
    }
}
