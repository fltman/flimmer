import CryptoKit
import Foundation
import Network
import Testing
@testable import SparkKit

/// Block 403→404: the one owner of "the user no longer reaches the open project" (`ProjectAccess`).
/// Every signal alone closes with its reason; a later one refines and never closes again; a 404
/// for a thing asks the server exactly once however many come at the same time; a 200 is "the
/// thing is gone"; an older server's 403 `not_a_member` is the access; the media refusal never is.
/// The probe is held by a gate (`ProbeGate`), never by a time. The channels: the canvas bridge's
/// `removed` and a refused handshake never connect again (a fake bridge and a listener on
/// 127.0.0.1 of the test's own); a token that expired, then 404, is the access, never "signed out".
/// And the source: every place that reads a 404 or a 403 is listed with its reason.
@MainActor
@Suite struct ProjectAccessTests {
    nonisolated static let notFound = APIError.server(status: 404, message: "Not found", answer: ServerAnswer(code: "not_found"))

    /// The server's answer for the project itself, held until `answer` (a gate, not a time).
    @MainActor final class ProbeGate {
        private(set) var asked = 0
        private var waiting: [CheckedContinuation<Error?, Never>] = []
        var next: Error? = ProjectAccessTests.notFound
        var held = true
        func probe() async throws {
            asked += 1
            let error: Error?
            if held {
                error = await withCheckedContinuation { waiting.append($0) }
            } else {
                error = next
            }
            if let error { throw error }
        }
        func answer(_ error: Error?) {
            held = false
            next = error
            let all = waiting
            waiting = []
            for each in all { each.resume(returning: error) }
        }
        var isWaiting: Bool { !waiting.isEmpty }
    }

    /// An access whose probe is `gate`, with what it told.
    static func access(_ gate: ProbeGate, now: @escaping @Sendable () -> Date = { Date() }) -> (ProjectAccess, Told) {
        let told = Told()
        let access = ProjectAccess(now: now) { try await gate.probe() }
        access.onLost = { told.lost.append($0) }
        access.onRefined = { told.refined.append($0) }
        return (access, told)
    }

    @MainActor final class Told {
        var lost: [ProjectAccess.Reason] = []
        var refined: [ProjectAccess.Reason] = []
    }

    @Test func eachSignalAloneClosesWithItsReason() async {
        let cases: [(ProjectAccess.Signal, ProjectAccess.Reason)] = [
            (.accessRemovedEvent(byName: " Anna "), .removed(byName: "Anna")),
            (.removedFrame, .removed(byName: "")),
            (.trashed(byName: "Bo"), .trashed(byName: "Bo")),
            (.projectNotFound, .unknown),
        ]
        for (signal, reason) in cases {
            let gate = ProbeGate()
            let (access, told) = Self.access(gate)
            #expect(await access.report(signal), "\(signal)")
            #expect(access.state == .lost(reason) && told.lost == [reason] && told.refined.isEmpty)
            #expect(gate.asked == 0, "an event, a frame or the project's own 404 is not probed")
        }
        #expect(ProjectAccess.Reason.removed(byName: "").agentReason == "access_removed")
        #expect(ProjectAccess.Reason.trashed(byName: "").agentReason == "project_trashed")
        #expect(ProjectAccess.Reason.unknown.agentReason == "no_access_or_gone")
    }

    @Test func aLaterSignalRefinesAndNeverClosesAgain() async {
        let gate = ProbeGate()
        let (access, told) = Self.access(gate)
        await access.report(.projectNotFound)
        await access.report(.removedFrame)
        await access.report(.accessRemovedEvent(byName: "Anna"))
        // Less than is known: nothing.
        await access.report(.removedFrame)
        await access.report(.projectNotFound)
        await access.report(.trashed(byName: "Bo"))
        #expect(told.lost == [.unknown], "closed once")
        #expect(told.refined == [.removed(byName: ""), .removed(byName: "Anna")])
        #expect(access.state == .lost(.removed(byName: "Anna")))
        // A thing's 404 after the close: no probe, lost.
        #expect(await access.report(.thingNotFound) && gate.asked == 0)
    }

    @Test func threeThingsNotFoundAtOnceAskTheServerExactlyOnce() async throws {
        let gate = ProbeGate()
        let (access, told) = Self.access(gate)
        let a = Task { await access.report(error: Self.notFound, projectRoute: false) }
        let b = Task { await access.report(.thingNotFound) }
        let c = Task { await access.report(.mediaNotFound) }
        try #require(await TestWait.until { gate.isWaiting && access.probes == 1 })
        gate.answer(Self.notFound)
        let (ra, rb, rc) = (await a.value, await b.value, await c.value)
        #expect(ra && rb && rc, "every one hears the one answer")
        #expect(gate.asked == 1 && access.probes == 1, "exactly one probe")
        #expect(told.lost == [.unknown])
    }

    @Test func aProbeThatFindsTheProjectSaysTheThingIsGone() async {
        let gate = ProbeGate()
        gate.held = false
        gate.next = nil  // 200
        let now = Clock()
        let (access, told) = Self.access(gate, now: { now.value })
        #expect(!(await access.report(.thingNotFound)), "the shot is gone, the project is not")
        #expect(access.state == .open && told.lost.isEmpty && gate.asked == 1)
        // A missing file after the 200 does not ask again for 30 s.
        #expect(!(await access.report(.mediaNotFound)) && gate.asked == 1)
        now.value = now.value.addingTimeInterval(ProjectAccess.mediaQuietSeconds + 1)
        #expect(!(await access.report(.mediaNotFound)) && gate.asked == 2)
        // A thing's 404 asks every time; no network decides nothing.
        gate.next = URLError(.notConnectedToInternet)
        #expect(!(await access.report(.thingNotFound)) && access.state == .open && gate.asked == 3)
        // 401 that could not be refreshed: not lost (never "signed out" here either).
        gate.next = APIError.unauthorized
        #expect(!(await access.report(.handshakeRefused)) && access.state == .open)
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_800_000_000)
        var value: Date {
            get { lock.withLock { date } }
            set { lock.withLock { date = newValue } }
        }
    }

    @Test func anOlderServersNotAMemberIsTheAccessAndF1bsMediaRefusalNeverIs() async {
        let old = APIError.server(status: 403, message: "Not a project member", answer: ServerAnswer(code: "not_a_member"))
        #expect(ProjectAccess.classify(old) == .noAccess)
        #expect(ProjectAccess.classify(APIError.server(status: 403, message: "Not a project member")) == .noAccess, "the words of an older server")
        #expect(ProjectAccess.classify(APIError.server(status: 403, message: "Read-only access", answer: ServerAnswer(code: "read_only"))) == .other,
                "a role that is not enough is not the access")
        let gate = ProbeGate()
        let (access, told) = Self.access(gate)
        #expect(await access.report(error: old, projectRoute: false))
        #expect(told.lost == [.unknown] && gate.asked == 0)

        let refused = APIError.server(status: 404, message: "data.url: no such media file", answer: ServerAnswer(code: "not_found", what: "media", field: "data.url", nodeId: "n1"))
        #expect(CanvasMediaRefusal(refused) != nil)
        #expect(ProjectAccess.classify(refused) == .other)
        let (other, otherTold) = Self.access(ProbeGate())
        #expect(!(await other.report(error: refused, projectRoute: true)), "the media refusal's 404 with nodeId never closes")
        #expect(other.state == .open && otherTold.lost.isEmpty)
        #expect(ProjectAccess.classify(URLError(.timedOut)) == .other && ProjectAccess.classify(APIError.unauthorized) == .other)
    }

    @Test func theEventIsReadFromTheSocket() {
        let frame = Data(#"{"type":"project:access-removed","payload":{"projectId":"p1","workspaceId":"w1","name":"Filmen","by":{"userId":"u2","name":"Anna"}},"timestamp":"2026-11-28T10:00:00.000Z"}"#.utf8)
        guard case .projectAccessRemoved(let removed)? = EventSocket.decode(frame) else { Issue.record("project:access-removed"); return }
        #expect(removed == ProjectAccessRemoved(projectId: "p1", workspaceId: "w1", name: "Filmen", byUserId: "u2", byName: "Anna"))
        guard case .projectAccessRemoved(let bare)? = EventSocket.decode(Data(#"{"type":"project:access-removed","payload":{"projectId":"p1"}}"#.utf8)) else {
            Issue.record("bare"); return
        }
        #expect(bare.byName.isEmpty && bare.name.isEmpty)
        #expect(EventSocket.decode(Data(#"{"type":"project:access-removed","payload":{"name":"x"}}"#.utf8)) == nil, "no project, no event")
    }

    // MARK: 7. The channels never connect again

    /// A bridge that answers like the server's: the snapshot, then `removed`, then the close.
    /// A bridge that answers like the server's, on a plain TCP listener of its own (the WebSocket
    /// handshake and frames written by hand, RFC 6455): the snapshot, then `removed`, then the
    /// close with 4403. It counts the connections opened to it.
    final class FakeBridge: @unchecked Sendable {
        let listener: NWListener
        let port: UInt16
        private let counter: Counter
        var opened: Int { counter.value }

        init(frames: [String]) async throws {
            let counter = Counter()
            let (listener, port) = try await TestPorts.listener { listener in
                listener.newConnectionHandler = { connection in
                    counter.add()
                    connection.start(queue: .global())
                    Self.handshake(connection, Data(), frames: frames)
                }
            }
            self.listener = listener
            self.port = port
            self.counter = counter
        }
        deinit { listener.cancel() }

        private static func handshake(_ connection: NWConnection, _ buffer: Data, frames: [String]) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                var buffer = buffer
                if let data { buffer.append(data) }
                guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if complete || error != nil { connection.cancel() } else { handshake(connection, buffer, frames: frames) }
                    return
                }
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let key = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("sec-websocket-key:") }
                    .map { String($0.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces) } ?? ""
                let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                var out = Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8)
                // The first frame (the snapshot) at once; the rest when the client has answered it
                // (its presence), as the server's bridge would have it: a socket that is closed
                // under a client's first send is not what is tested here.
                out.append(text(frames.first ?? ""))
                connection.send(content: out, completion: .contentProcessed { _ in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { _, _, _, _ in
                        var rest = Data()
                        for frame in frames.dropFirst() { rest.append(text(frame)) }
                        rest.append(contentsOf: [0x88, 0x02, 0x11, 0x33])   // close, 4403
                        connection.send(content: rest, completion: .contentProcessed { _ in connection.cancel() })
                    }
                })
            }
        }

        /// One unmasked text frame (the server's side never masks).
        private static func text(_ string: String) -> Data {
            let payload = Data(string.utf8)
            var frame = Data([0x81])
            if payload.count < 126 {
                frame.append(UInt8(payload.count))
            } else {
                frame.append(126)
                frame.append(contentsOf: [UInt8(payload.count >> 8), UInt8(payload.count & 0xff)])
            }
            return frame + payload
        }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var n = 0
            func add() { lock.withLock { n += 1 } }
            var value: Int { lock.withLock { n } }
        }
    }

    static func api(port: Int) -> APIClient {
        APIClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")))
    }

    @Test func theBridgesRemovedFrameIsNeverFollowedByAnotherConnection() async throws {
        let bridge = try await FakeBridge(frames: [#"{"type":"snapshot","clientId":1,"role":"editor","nodes":[]}"#, #"{"type":"removed"}"#])
        let sync = BridgeCanvasSync(api: Self.api(port: Int(bridge.port)), projectId: "p1",
                                    user: .init(name: "Anna", colorHex: "#FF0000", avatarURL: nil), session: URLSession(configuration: .ephemeral))
        let canvas = CanvasModel(nodes: [], sync: sync)
        var signals: [ProjectAccess.Signal] = []
        canvas.onAccess = { signals.append($0) }
        await canvas.start()
        try #require(await TestWait.until { signals == [.removedFrame] }, "the frame is heard")
        #expect(canvas.isReadOnly)
        // The server closed with 4403: the loop has ended, so nothing connects again (a loop that
        // went on would be waiting for its backoff now, and would never end).
        #expect(await TestWait.until { await sync.connectionLoopEnded }, "the connection loop has ended")
        let attempts = await sync.connectionAttempts
        #expect(attempts == 1 && bridge.opened == 1, "never opened again (\(attempts))")
        await canvas.stop()
    }

    @Test func aRefusedHandshakeStopsAndProbesOnce() async throws {
        let server = try await LoopbackListener { seen in
            seen.path.hasPrefix("/api/projects/p1") ? (404, ["Content-Type": "application/json"], #"{"error":"Not found","code":"not_found"}"#)
                : (404, [:], "")
        }
        let api = Self.api(port: server.port)
        let sync = BridgeCanvasSync(api: api, projectId: "p1", user: .init(name: "Anna", colorHex: "#FF0000", avatarURL: nil),
                                    session: URLSession(configuration: .ephemeral))
        let canvas = CanvasModel(nodes: [], sync: sync)
        let access = ProjectAccess(probe: ProjectAccess.probe(api: api, projectId: "p1"))
        var lost: [ProjectAccess.Reason] = []
        access.onLost = { lost.append($0) }
        canvas.onAccess = { signal in Task { await access.report(signal) } }
        await canvas.start()
        try #require(await TestWait.until { lost == [.unknown] }, "the probe found the project gone")
        #expect(access.probes == 1)
        #expect(await TestWait.until { await sync.connectionLoopEnded }, "the connection loop has ended")
        #expect(server.seen.filter { $0.path.hasPrefix("/native/canvas") }.count == 1, "the handshake was not tried again")
        #expect(await sync.connectionAttempts == 1)
        await canvas.stop()
    }

    // MARK: 9. 401, then 404: never signed out

    @Test func anExpiredTokenThenNotFoundIsTheAccessNeverSignedOut() async throws {
        let state = Box()
        let server = try await LoopbackListener { seen in
            if seen.path.hasPrefix("/api/auth/refresh") {
                return (200, ["Content-Type": "application/json"], #"{"tokens":{"accessToken":"t2","refreshToken":"r2"}}"#)
            }
            if seen.path.hasPrefix("/api/projects/p1") {
                return state.first() ? (401, ["Content-Type": "application/json"], #"{"error":"expired","code":"unauthenticated"}"#)
                    : (404, ["Content-Type": "application/json"], #"{"error":"Not found","code":"not_found"}"#)
            }
            return (404, [:], "")
        }
        let api = Self.api(port: server.port)
        let expired = FakeBridge.Counter()
        await api.setSessionExpiredHandler { expired.add() }
        let access = ProjectAccess(probe: ProjectAccess.probe(api: api, projectId: "p1"))
        #expect(await access.report(.thingNotFound))
        #expect(access.state == .lost(.unknown) && expired.value == 0, "a refresh, then 404: lost, never \"Sessionen har gått ut\"")
        let signedIn = await api.isAuthenticated
        #expect(signedIn)
        #expect(server.seen.map(\.path).filter { $0.hasPrefix("/api/projects/p1") }.count == 2)
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var asked = false
        func first() -> Bool { lock.withLock { defer { asked = true }; return !asked } }
    }

    // MARK: The source

    /// Every place that reads a 404 or a 403 from the server, with why it does not go through
    /// `ProjectAccess` (a new one fails here until it is listed or goes through it).
    nonisolated static let readers: [String: String] = [
        "App/Sources/Agent/AgentController.swift": "the track error's 404 in the agent's words",
        "App/Sources/Canvas/NodeHistoryPanel.swift": "a node's history that the server does not have: nothing to show",
        "App/Sources/Canvas/PromptInfoPanel.swift": "a generation that is not there: nothing to show",
        "App/Sources/ProductionTools/ComfyUIPanel.swift": "the server's ComfyUI bridge (server administrators), not the project",
        "App/Sources/ProductionTools/TemplateGallerySheet.swift": "a workspace viewer applying a template: the role",
        "App/Sources/ScreenplayTools/ScriptBreakdownPane.swift": "a breakdown that is gone; the window closes from the other signals",
        "App/Sources/Shots/ProjectTrashSheet.swift": "a server without the project trash",
        "App/Sources/Support/UserFacingError.swift": "the words for an error, not a decision",
        "App/Sources/Timeline/TimelineAudioModel.swift": "a server without timeline tracks",
        "App/Sources/Workspace/WorkspaceAssetsView.swift": "a server without the asset trash",
        "Packages/SparkKit/Sources/SparkKit/Agent/AgentAssetOperations.swift": "its own words; refined by AgentProjectAccess after it",
        "Packages/SparkKit/Sources/SparkKit/Agent/AgentTrashOperations.swift": "its own words; refined by AgentProjectAccess after it",
        "Packages/SparkKit/Sources/SparkKit/Models/ExportPreflight.swift": "a server without the preflight",
        "Packages/SparkKit/Sources/SparkKit/Models/MissingMedia.swift": "a server without the missing-media report; a missing file's words",
        "Packages/SparkKit/Sources/SparkKit/Models/SoundFailureWatch.swift": "goes through ProjectAccess (mediaNotFound) first",
        "Packages/SparkKit/Sources/SparkKit/Networking/ServerCheck.swift": "whether an address is a Flimmer server at all",
        "Packages/SparkKit/Sources/SparkKit/Production/Production.swift": "a shoot day without a call sheet",
        "Packages/SparkKit/Sources/SparkKit/Production/ShareLinks.swift": "a share link that is not there",
        "Packages/SparkKit/Sources/SparkKit/ProductionTools/JammerEdit.swift": "a linked copy already gone",
        "Packages/SparkKit/Sources/SparkKit/ProductionTools/LinkedEditCopies.swift": "a linked copy already gone",
        "Packages/SparkKit/Sources/SparkKit/ProductionTools/LinkedImageVersions.swift": "a version already gone",
        "Packages/SparkKit/Sources/SparkKit/Projects/LibraryStore.swift": "a library item already gone; the window closes from the other signals",
        "Packages/SparkKit/Sources/SparkKit/Projects/ProjectPackage.swift": "the package job's own status words",
        "Packages/SparkKit/Sources/SparkKit/Projects/ProjectStore.swift": "the app's own 404 for a shot or story it does not have",
        "Packages/SparkKit/Sources/SparkKit/Projects/StructureTrashEditor.swift": "a comment",
        "Packages/SparkKit/Sources/SparkKit/Screenplay/WebSocketScreenplayTransport.swift": "the handshake's refusal: stops, and the session reports it to ProjectAccess",
        "Packages/SparkKit/Sources/SparkKit/ScreenplayTools/ScreenplayAnalysis.swift": "a server without the analysis",
        "Packages/SparkKit/Sources/SparkKit/ScreenplayTools/ScriptBranches.swift": "the app's own 404 for a branch it does not have",
        "Packages/SparkKit/Sources/SparkKit/Siblings/CoverImport.swift": "the app's own refusal",
        "Packages/SparkKit/Sources/SparkKit/Siblings/SiblingPlan.swift": "a plan's item already gone",
        "Packages/SparkKit/Sources/SparkKit/Support/PermissionText.swift": "the words for a refusal, not a decision",
        "Packages/SparkKit/Sources/SparkKit/Sync/BridgeCanvasSync.swift": "the handshake's refusal: stops, and the canvas reports it to ProjectAccess",
        "Packages/SparkKit/Sources/SparkKit/Sync/CanvasJournalReplay.swift": "projectGone, which the session reports to ProjectAccess",
        "Packages/SparkKit/Sources/SparkKit/Sync/CanvasMediaRefusal.swift": "the media refusal, which ProjectAccess.classify keeps out",
        "Packages/SparkKit/Sources/SparkKit/Timeline/AudioTranscript.swift": "a transcript that is not there",
        "Packages/SparkKit/Sources/SparkKit/Timeline/FilmTranscript.swift": "a transcript that is not there",
        "Packages/SparkKit/Sources/SparkKit/Timeline/PackageExport.swift": "the export's own words",
        "Packages/SparkKit/Sources/SparkKit/Workspace/AssetTrash.swift": "a server without the asset trash",
    ]

    @Test @concurrent nonisolated func everyPlaceThatReadsA404Or403IsListedOrGoesThroughProjectAccess() async throws {
        let root = HitTargetTests.root
        let pattern = try Regex(#"server\((status: )?40[34]|status == 40[34]|== 404|== 403"#)
        var found: Set<String> = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for file in SourceCorpus.urls(under: folder) {
                let text = try SourceCorpus.text(at: file)
                guard text.contains(pattern) else { continue }
                let relative = String(file.path.dropFirst(root.path.count + 1))
                // The owners themselves.
                if relative.hasSuffix("Projects/ProjectAccess.swift") || relative.hasSuffix("Agent/AgentProjectAccess.swift") { continue }
                found.insert(relative)
            }
        }
        for file in found.sorted() { #expect(Self.readers[file] != nil, "\(file) reads a 404 or 403: list it with its reason, or report it to ProjectAccess") }
        for file in Self.readers.keys.sorted() { #expect(found.contains(file), "\(file) is listed but no longer reads one") }
        // And the channels never connect again after `removed`.
        let bridge = try SourceCorpus.text("Packages/SparkKit/Sources/SparkKit/Sync/BridgeCanvasSync.swift")
        let removed = try HitTargetTests.part(of: bridge, from: "case \"removed\":", to: "default:")
        #expect(removed.contains("stopped = true"))
        let transport = try SourceCorpus.text("Packages/SparkKit/Sources/SparkKit/Screenplay/WebSocketScreenplayTransport.swift")
        #expect(transport.contains(#"return type == "removed" || type == "trashed""#))
    }
}
