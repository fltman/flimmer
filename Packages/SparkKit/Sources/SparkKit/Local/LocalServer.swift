import CryptoKit
import Foundation
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "local-server")

// MARK: - Where things are

/// The helper to run: a Node binary and the server payload's entry point.
public struct LocalHelperLocation: Sendable, Equatable {
    public var node: URL
    /// Arguments to Node, ending with the entry script.
    public var arguments: [String]
    public var workingDirectory: URL

    public init(node: URL, arguments: [String], workingDirectory: URL) {
        self.node = node
        self.arguments = arguments
        self.workingDirectory = workingDirectory
    }
}

/// Finds the helper.
///
/// 1. **In the app bundle** (what a shipped Flimmer uses, and a Debug build staged with
///    `Tools/stage-local-server.sh`): `Contents/Helpers/node` and
///    `Contents/Resources/server/dist/local/main.js`.
/// 2. **A development override**, in debug builds only (and not for a sandboxed app, which
///    cannot read outside its container): the environment variables `FLIMMER_NODE` (a Node binary) and
///    `FLIMMER_SERVER_DIR` (the server folder of a videoproducer checkout, or a built payload),
///    or the launch arguments `-localNodePath` / `-localServerDir`. A folder with
///    `dist/local/main.js` runs that; one with only `src/local/main.ts` runs it through `tsx`.
public enum LocalHelperLocator {
    public static let nodeVariable = "FLIMMER_NODE"
    public static let serverVariable = "FLIMMER_SERVER_DIR"

    public static func locate(bundleURL: URL = Bundle.main.bundleURL,
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              defaults: UserDefaults = .standard,
                              fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> LocalHelperLocation? {
        #if DEBUG
        // Development only: a release build runs nothing but the helper inside its own bundle.
        let overrideNode = environment[nodeVariable] ?? defaults.string(forKey: "localNodePath")
        let overrideServer = environment[serverVariable] ?? defaults.string(forKey: "localServerDir")
        if let overrideNode, let overrideServer, !overrideNode.isEmpty, !overrideServer.isEmpty {
            return location(node: URL(fileURLWithPath: overrideNode), server: URL(fileURLWithPath: overrideServer), fileExists: fileExists)
        }
        #endif
        let node = bundleURL.appendingPathComponent("Contents/Helpers/node")
        let server = bundleURL.appendingPathComponent("Contents/Resources/server")
        return location(node: node, server: server, fileExists: fileExists)
    }

    static func location(node: URL, server: URL, fileExists: (String) -> Bool) -> LocalHelperLocation? {
        guard fileExists(node.path) else { return nil }
        if fileExists(server.appendingPathComponent("dist/local/main.js").path) {
            return LocalHelperLocation(node: node, arguments: ["dist/local/main.js"], workingDirectory: server)
        }
        if fileExists(server.appendingPathComponent("src/local/main.ts").path) {
            return LocalHelperLocation(node: node, arguments: ["--import", "tsx", "src/local/main.ts"], workingDirectory: server)
        }
        return nil
    }
}

/// ffmpeg and ffprobe for the helper: rendering, lip sync's trims, video thumbnails and audio
/// that is not WAV. Without them the helper answers `needs_ffmpeg` for those.
public struct LocalMediaTools: Sendable, Equatable {
    public var ffmpeg: URL
    public var ffprobe: URL

    public init(ffmpeg: URL, ffprobe: URL) {
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
    }

    /// What the helper gets: `FFMPEG_PATH` and `FFPROBE_PATH` (videoproducer `docs/STANDALONE.md`).
    public var environment: [String: String] { ["FFMPEG_PATH": ffmpeg.path, "FFPROBE_PATH": ffprobe.path] }
}

/// Finds the media tools.
///
/// 1. **In the app bundle** (a shipped Flimmer, and a Debug build staged with
///    `Tools/stage-local-server.sh --ffmpeg`): `Contents/Helpers/ffmpeg` and
///    `Contents/Helpers/ffprobe`, the LGPL build from `Tools/build-ffmpeg.sh`. Both or neither.
/// 2. **A development override**, in debug builds only (not for a sandboxed app): the environment
///    variables `FLIMMER_FFMPEG` and `FLIMMER_FFPROBE`, or the launch arguments
///    `-localFfmpegPath` / `-localFfprobePath`.
public enum LocalMediaToolsLocator {
    public static let ffmpegVariable = "FLIMMER_FFMPEG"
    public static let ffprobeVariable = "FLIMMER_FFPROBE"

    public static func locate(bundleURL: URL = Bundle.main.bundleURL,
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              defaults: UserDefaults = .standard,
                              isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> LocalMediaTools? {
        #if DEBUG
        let overrideFfmpeg = environment[ffmpegVariable] ?? defaults.string(forKey: "localFfmpegPath")
        let overrideFfprobe = environment[ffprobeVariable] ?? defaults.string(forKey: "localFfprobePath")
        if let overrideFfmpeg, let overrideFfprobe, !overrideFfmpeg.isEmpty, !overrideFfprobe.isEmpty {
            return tools(ffmpeg: URL(fileURLWithPath: overrideFfmpeg), ffprobe: URL(fileURLWithPath: overrideFfprobe), isExecutable: isExecutable)
        }
        #endif
        let helpers = bundleURL.appendingPathComponent("Contents/Helpers")
        return tools(ffmpeg: helpers.appendingPathComponent("ffmpeg"), ffprobe: helpers.appendingPathComponent("ffprobe"), isExecutable: isExecutable)
    }

    static func tools(ffmpeg: URL, ffprobe: URL, isExecutable: (String) -> Bool) -> LocalMediaTools? {
        guard isExecutable(ffmpeg.path), isExecutable(ffprobe.path) else { return nil }
        return LocalMediaTools(ffmpeg: ffmpeg, ffprobe: ffprobe)
    }
}

/// The folders of local mode, all inside the app's container:
/// `…/Application Support/Flimmer/Local` (database, media, the helper's own secrets) and
/// `…/Application Support/Flimmer/Backups` (the automatic backups of the database).
public struct LocalServerPaths: Sendable, Equatable {
    public var dataDirectory: URL
    public var backupDirectory: URL

    public init(root: URL) {
        dataDirectory = root.appendingPathComponent("Local", isDirectory: true)
        backupDirectory = root.appendingPathComponent("Backups", isDirectory: true)
    }

    /// `Application Support/Flimmer` (in a sandboxed app that is inside the container).
    public static func standard(fileManager: FileManager = .default) -> LocalServerPaths {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return LocalServerPaths(root: support.appendingPathComponent("Flimmer", isDirectory: true))
    }
}

// MARK: - State

/// How to reach the running helper. The secret goes in `X-Flimmer-Secret` on every request.
public struct LocalServerEndpoint: Sendable, Equatable, CustomStringConvertible {
    public static let secretHeader = "X-Flimmer-Secret"
    public static let secretCookie = "flimmer_secret"

    public let port: Int
    public let secret: String

    public init(port: Int, secret: String) {
        self.port = port
        self.secret = secret
    }

    public var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }
    public var headers: [String: String] { [Self.secretHeader: secret] }
    /// Never prints the secret.
    public var description: String { "http://127.0.0.1:\(port)" }

    /// The paths the helper accepts the secret cookie on (GET and HEAD only; videoproducer
    /// `server/src/local/security.ts`).
    public static let mediaCookiePaths = ["/uploads", "/api/assets"]

    /// The cookies that let media requests the app cannot add headers to (AVFoundation's players,
    /// image loads) through the helper's guard. Each is limited to the
    /// helper's own port and to a media path: a cookie for `127.0.0.1` alone would go to every
    /// program listening on this Mac that the app happens to load something from. Session
    /// cookies: never stored.
    public var mediaCookies: [HTTPCookie] {
        Self.mediaCookiePaths.compactMap { path in
            HTTPCookie(properties: [.name: Self.secretCookie, .value: secret, .domain: "127.0.0.1", .path: path,
                                    .port: String(port), .version: "1"])
        }
    }

    /// Puts the media cookies in `storage`, replacing those of an earlier helper.
    public func installMediaCookies(in storage: HTTPCookieStorage = .shared) {
        Self.removeMediaCookies(from: storage)
        mediaCookies.forEach(storage.setCookie)
    }

    /// Removes every secret cookie (when the helper stops, or the app turns to a server).
    public static func removeMediaCookies(from storage: HTTPCookieStorage = .shared) {
        for cookie in storage.cookies ?? [] where cookie.name == secretCookie { storage.deleteCookie(cookie) }
    }
}

public struct LocalBackup: Sendable, Equatable, Decodable, Identifiable {
    public var name: String
    public var createdAt: Date
    public var size: Int
    /// False when the helper read the backup and it is not what was written (cut short or
    /// changed on disk); nil from a helper that does not check. A damaged backup is never offered.
    public var intact: Bool?
    /// Why it is damaged: "length", "checksum" or "unreadable" (videoproducer docs/STANDALONE.md).
    public var damage: String?
    public var id: String { name }
    /// Whether the app may offer it for restoring.
    public var isOffered: Bool { intact != false }

    public init(name: String, createdAt: Date, size: Int, intact: Bool? = nil, damage: String? = nil) {
        self.name = name
        self.createdAt = createdAt
        self.size = size
        self.intact = intact
        self.damage = damage
    }
}

/// Why the local database cannot be used as it is, and what there is to restore.
public struct LocalRecoveryInfo: Sendable, Equatable {
    /// `damaged`: the database opened, but a table cannot be read (the helper reads every one at
    /// its start; videoproducer src/db/integrity.ts).
    /// `backupFailed`: the backup before a pending migration could not be taken, so nothing was
    /// migrated (videoproducer src/local/backup.ts `backupBeforeMigration`).
    public enum Reason: String, Sendable { case missing, openFailed = "open_failed", damaged, migrationFailed = "migration_failed", backupFailed = "backup_failed", requested, unknown }
    public var reason: Reason
    public var message: String
    /// Newest first.
    public var backups: [LocalBackup]

    public init(reason: Reason, message: String, backups: [LocalBackup]) {
        self.reason = reason
        self.message = message
        self.backups = backups
    }

    /// The newest backup that may be restored: a damaged one is never offered.
    public var latestBackup: LocalBackup? { backups.first(where: \.isOffered) }

    /// "1 kopia är skadad och erbjuds inte för återställning.", or nil when none is.
    public var damagedNote: String? {
        let damaged = backups.filter { !$0.isOffered }.count
        return damaged == 0 ? nil : L("backup.damaged", count: damaged)
    }

    /// The text for the recovery view.
    public var explanation: String {
        switch reason {
        case .missing: L("recovery.reason.missing")
        case .openFailed: L("recovery.reason.openFailed")
        case .damaged: L("recovery.reason.damaged")
        case .migrationFailed: L("recovery.reason.migrationFailed")
        case .backupFailed: L("recovery.reason.backupFailed")
        case .requested, .unknown: L("recovery.reason.requested")
        }
    }
}

public enum LocalServerFailure: Sendable, Equatable {
    /// No helper in this build (a Debug build that was not staged).
    case helperMissing
    /// Another Flimmer already uses the data folder.
    case locked(pid: Int32?)
    case configuration(String)
    /// The helper kept crashing; `detail` is the end of its output.
    case crashed(detail: String)
    case launch(String)

    public var message: String {
        switch self {
        case .helperMissing:
            L("localServer.failure.helperMissing")
        case .locked:
            L("localServer.failure.locked")
        case .configuration(let detail):
            L("localServer.failure.notStarted", detail)
        case .crashed:
            L("localServer.failure.crashed")
        case .launch(let detail):
            L("localServer.failure.notStarted", detail)
        }
    }
}

public enum LocalServerState: Sendable, Equatable {
    case stopped
    /// Launching, or launching again after a crash (`attempt` > 1).
    case starting(attempt: Int)
    case running(LocalServerEndpoint)
    /// The helper is up, but the database needs a restore.
    case recovery(LocalServerEndpoint, LocalRecoveryInfo)
    case failed(LocalServerFailure)

    public var endpoint: LocalServerEndpoint? {
        switch self {
        case .running(let e), .recovery(let e, _): e
        default: nil
        }
    }
}

// MARK: - The process and the probe (replaceable in tests)

public struct LocalHelperExit: Sendable, Equatable {
    public var code: Int32
    public var signaled: Bool

    public init(code: Int32, signaled: Bool) {
        self.code = code
        self.signaled = signaled
    }

    /// The helper's own exit codes (videoproducer `server/src/local/protocol.ts`).
    public static let restart: Int32 = 75
    public static let locked: Int32 = 73
    public static let configuration: Int32 = 78
}

public protocol LocalHelperProcess: Sendable {
    var pid: Int32 { get }
    /// Sends a signal (SIGTERM, SIGKILL).
    func signal(_ signal: Int32)
}

public struct LocalHelperLaunch: Sendable {
    public var location: LocalHelperLocation
    /// The complete environment of the helper. Holds the one-time secret and the user's AI keys:
    /// it exists in memory only and must never be logged or written anywhere.
    public var environment: [String: String]
}

public protocol LocalHelperLauncher: Sendable {
    /// Starts the helper. `onLine` gets each line of its output, `onExit` is called once.
    func launch(_ launch: LocalHelperLaunch,
                onLine: @escaping @Sendable (String) -> Void,
                onExit: @escaping @Sendable (LocalHelperExit) -> Void) throws -> any LocalHelperProcess
}

public enum LocalHealth: Sendable, Equatable {
    case ready
    case recovery(LocalRecoveryInfo)
}

public protocol LocalHelperProbe: Sendable {
    /// `GET /health` with the secret. Nil while nothing (or something else) answers.
    func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth?
    /// `POST /local/shutdown`. False when the helper did not take it.
    func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool
    /// `POST /local/restore`. Returns the name of the restored backup.
    func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String
    /// `POST /local/reset`: the database is moved aside and the next start is an empty library.
    func reset(_ endpoint: LocalServerEndpoint) async throws
    /// `PUT /local/keys`: hands the running helper keys (a nil value takes one away). Returns
    /// what the helper now holds (names and ids), or nil when it did not take them (an older
    /// helper, or it is not answering).
    func handKeys(_ endpoint: LocalServerEndpoint, _ keys: LocalKeyHandover) async -> LocalHeldKeys?
    /// `GET /local/keys/stored`: the custom-model keys an older version left in the helper's
    /// database, and the ids of all custom models. Nil when the helper does not answer it.
    func storedKeys(_ endpoint: LocalServerEndpoint) async -> LocalStoredKeys?
    /// `POST /local/keys/stored/clear`: the keys of these models are safely in the Keychain;
    /// the helper keeps them in memory and empties them from its database. Returns the ids it emptied.
    func clearStoredKeys(_ endpoint: LocalServerEndpoint, ids: [String]) async -> [String]
    /// `GET /local/status` `paidJobs`: the paid jobs in flight and their kinds, waiting at most
    /// `timeout` seconds. Nil when it did not answer in time (or an older helper).
    func paidJobs(_ endpoint: LocalServerEndpoint, timeout: TimeInterval) async -> LocalPaidJobs?
}

public extension LocalHelperProbe {
    func handKeys(_ endpoint: LocalServerEndpoint, _ keys: LocalKeyHandover) async -> LocalHeldKeys? { nil }
    func storedKeys(_ endpoint: LocalServerEndpoint) async -> LocalStoredKeys? { nil }
    func clearStoredKeys(_ endpoint: LocalServerEndpoint, ids: [String]) async -> [String] { [] }
    func paidJobs(_ endpoint: LocalServerEndpoint, timeout: TimeInterval) async -> LocalPaidJobs? { nil }
}

/// The paid work in flight in the helper (videoproducer `services/paid-jobs.ts`): how many jobs,
/// and how many of each kind (`image`, `video`, `lipsync`, `portrait`, `upscale`, `workflow`,
/// `voice`, `radio-play`, `text`, `vision`). Numbers and kinds only, never content.
public struct LocalPaidJobs: Sendable, Equatable, Decodable {
    public var running: Int
    public var kinds: [String: Int]

    public init(running: Int, kinds: [String: Int] = [:]) {
        self.running = running
        self.kinds = kinds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = try c.decodeIfPresent(Int.self, forKey: .running) ?? 0
        kinds = (try? c.decodeIfPresent([String: Int].self, forKey: .kinds)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case running, kinds }
}

/// What the running helper is handed: each provider's key by the server's name for it, and
/// each custom model's key by the model's id; nil takes a key away. In memory only: never
/// logged (it has no description), never written anywhere.
public struct LocalKeyHandover: Sendable, Equatable {
    public var providers: [String: String?]
    public var customModels: [String: String?]

    public init(providers: [String: String?] = [:], customModels: [String: String?] = [:]) {
        self.providers = providers
        self.customModels = customModels
    }

    public var isEmpty: Bool { providers.isEmpty && customModels.isEmpty }

    /// The request body: `{"providers": {name: key | null}, "customModels": {id: key | null}}`.
    func body() throws -> Data {
        func object(_ values: [String: String?]) -> [String: Any] { values.mapValues { $0.map { $0 as Any } ?? NSNull() } }
        return try JSONSerialization.data(withJSONObject: ["providers": object(providers), "customModels": object(customModels)])
    }

    /// A fingerprint of the keys, to tell whether the helper holds what is stored. A SHA-256,
    /// kept in memory only: a key cannot be read back from it.
    var fingerprint: String {
        var hash = SHA256()
        for (kind, values) in [("p", providers), ("m", customModels)] {
            for name in values.keys.sorted() {
                for part in [kind, name, (values[name] ?? nil) ?? ""] { hash.update(data: Data(part.utf8)); hash.update(data: Data([0])) }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// What one hand-over of the stored keys to the running helper did (`LocalServer.handOverKeys`).
public enum LocalKeyHandoverOutcome: Sendable, Equatable {
    /// The helper took keys that differ from the ones it held.
    case handed
    /// It already held the stored keys: nothing was sent.
    case unchanged
    /// No helper is running: the next launch reads the keys from the Keychain.
    case notRunning
    /// The helper did not take them (an older helper, or it did not answer): it keeps the keys it had.
    case refused

    /// Whether the helper now holds the keys as they are stored.
    public var helperHoldsStoredKeys: Bool { self == .handed || self == .unchanged }
}

/// What the helper says it holds: names and ids, never a key.
public struct LocalHeldKeys: Sendable, Equatable, Decodable {
    public var providerKeys: [String: Bool]
    public var customModels: [String]

    public init(providerKeys: [String: Bool] = [:], customModels: [String] = []) {
        self.providerKeys = providerKeys
        self.customModels = customModels
    }
}

/// The helper's answer to `GET /local/keys/stored`.
public struct LocalStoredKeys: Sendable, Equatable, Decodable {
    /// Keys an older version left in the database, by model id: to be moved to the Keychain.
    public var customModels: [String: String]
    /// The ids of every custom model.
    public var modelIds: [String]

    public init(customModels: [String: String] = [:], modelIds: [String] = []) {
        self.customModels = customModels
        self.modelIds = modelIds
    }
}

/// Runs `action` the first time `fire` is called, never again (the helper's exit, reported by
/// whichever comes first: the drained pipe or its time limit).
final class ReportOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (@Sendable () -> Void)?
    init(_ action: @escaping @Sendable () -> Void) { self.action = action }
    func fire() {
        let run = lock.withLock { () -> (@Sendable () -> Void)? in defer { action = nil }; return action }
        run?()
    }
}

/// Runs the helper with `Foundation.Process`.
public struct ProcessHelperLauncher: LocalHelperLauncher {
    public init() {}

    public func launch(_ launch: LocalHelperLaunch,
                       onLine: @escaping @Sendable (String) -> Void,
                       onExit: @escaping @Sendable (LocalHelperExit) -> Void) throws -> any LocalHelperProcess {
        let process = Process()
        process.executableURL = launch.location.node
        process.arguments = launch.location.arguments
        process.currentDirectoryURL = launch.location.workingDirectory
        process.environment = launch.environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let lines = LineBuffer(onLine)
        // The reading end is read to its end on a queue of its own, and the exit is reported
        // only after that: the last lines (a fatal event) always arrive before the exit code.
        let reader = pipe.fileHandleForReading
        let drained = DispatchGroup()
        drained.enter()
        DispatchQueue.global(qos: .utility).async {
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                lines.append(data)
            }
            lines.finish()
            drained.leave()
        }
        process.terminationHandler = { finished in
            let exit = LocalHelperExit(code: finished.terminationStatus, signaled: finished.terminationReason == .uncaughtSignal)
            // When the reader has drained the pipe, or after 2 s, whichever comes first: a
            // grandchild that keeps the pipe open must not hold the exit back for long. Nothing
            // waits for it (it used to be `drained.wait(timeout:)`, a thread blocked for up to
            // 2 s; block fixes-b, I11): the first of the two reports the exit, once.
            let report = ReportOnce { onExit(exit) }
            drained.notify(queue: .global(qos: .utility)) { report.fire() }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { report.fire() }
        }
        do { try process.run() } catch {
            try? pipe.fileHandleForWriting.close()
            throw error
        }
        // The parent's copy of the writing end: closed, so the reader sees the end when the helper exits.
        try? pipe.fileHandleForWriting.close()
        return Running(pid: process.processIdentifier)
    }

    private struct Running: LocalHelperProcess {
        let pid: Int32
        func signal(_ signal: Int32) { _ = kill(pid, signal) }
    }

    /// Splits a byte stream into lines.
    private final class LineBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var pending = Data()
        private let emit: @Sendable (String) -> Void
        init(_ emit: @escaping @Sendable (String) -> Void) { self.emit = emit }

        func append(_ data: Data) {
            var complete: [String] = []
            lock.withLock {
                pending.append(data)
                while let newline = pending.firstIndex(of: 0x0A) {
                    complete.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                    pending.removeSubrange(pending.startIndex...newline)
                }
            }
            complete.forEach(emit)
        }

        func finish() {
            let rest = lock.withLock { () -> String? in
                defer { pending.removeAll() }
                return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
            }
            if let rest { emit(rest) }
        }
    }
}

/// Talks to the helper's own endpoints over loopback.
public struct HTTPHelperProbe: LocalHelperProbe {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session { self.session = session } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 3
            config.httpCookieStorage = nil
            config.urlCache = nil
            self.session = SecretSession.make(config, policy: .never)   // the helper redirects nothing
        }
    }

    private func request(_ endpoint: LocalServerEndpoint, _ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 3) -> URLRequest {
        var request = URLRequest(url: endpoint.baseURL.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(endpoint.secret, forHTTPHeaderField: LocalServerEndpoint.secretHeader)
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth? {
        guard let (data, response) = try? await session.data(for: request(endpoint, "GET", "health")),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.parseHealth(data)
    }

    /// The helper's `GET /health`: `{status:"ok", mode:"local"}`, or `status:"recovery"` with
    /// `recovery: {reason, message, backups:[{name, createdAt, size, intact, damage}]}`. Anything else is nil.
    public static func parseHealth(_ data: Data) -> LocalHealth? {
        struct Body: Decodable {
            struct Recovery: Decodable { var reason: String?; var message: String?; var backups: [LocalBackup]? }
            var status: String
            var mode: String?
            var recovery: Recovery?
        }
        guard let body = try? APIClient.decoder.decode(Body.self, from: data), body.mode == AppMode.local.wireName else { return nil }
        switch body.status {
        case "ok": return .ready
        case "recovery":
            let recovery = body.recovery
            return .recovery(LocalRecoveryInfo(reason: LocalRecoveryInfo.Reason(rawValue: recovery?.reason ?? "") ?? .unknown,
                                               message: recovery?.message ?? "",
                                               backups: (recovery?.backups ?? []).sorted { $0.createdAt > $1.createdAt }))
        default: return nil
        }
    }

    public func paidJobs(_ endpoint: LocalServerEndpoint, timeout: TimeInterval) async -> LocalPaidJobs? {
        struct Status: Decodable { var paidJobs: LocalPaidJobs? }
        guard let (data, response) = try? await session.data(for: request(endpoint, "GET", "local/status", timeout: timeout)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Status.self, from: data))?.paidJobs
    }

    public func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool {
        guard let (_, response) = try? await session.data(for: request(endpoint, "POST", "local/shutdown")) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 202
    }

    public func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String {
        struct Answer: Decodable { var restored: String?; var error: String? }
        let body = try JSONSerialization.data(withJSONObject: name.map { ["name": $0] } ?? [:])
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request(endpoint, "POST", "local/restore", body: body, timeout: 300)) } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        guard status == 200, let restored = answer?.restored else {
            throw APIError.server(status: status, message: answer?.error ?? L("localServer.restoreFailed"))
        }
        return restored
    }

    public func handKeys(_ endpoint: LocalServerEndpoint, _ keys: LocalKeyHandover) async -> LocalHeldKeys? {
        // The keys are in the request's body, over loopback, behind the helper's secret; the
        // body is never logged here or there.
        guard let body = try? keys.body(),
              let (data, response) = try? await session.data(for: request(endpoint, "PUT", "local/keys", body: body, timeout: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(LocalHeldKeys.self, from: data)
    }

    public func storedKeys(_ endpoint: LocalServerEndpoint) async -> LocalStoredKeys? {
        guard let (data, response) = try? await session.data(for: request(endpoint, "GET", "local/keys/stored", timeout: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(LocalStoredKeys.self, from: data)
    }

    public func clearStoredKeys(_ endpoint: LocalServerEndpoint, ids: [String]) async -> [String] {
        struct Answer: Decodable { var cleared: [String] }
        guard !ids.isEmpty, let body = try? JSONSerialization.data(withJSONObject: ["ids": ids]),
              let (data, response) = try? await session.data(for: request(endpoint, "POST", "local/keys/stored/clear", body: body, timeout: 30)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode(Answer.self, from: data))?.cleared ?? []
    }

    public func reset(_ endpoint: LocalServerEndpoint) async throws {
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request(endpoint, "POST", "local/reset", timeout: 60)) } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw APIClient.serverError(data, status: status, isLocal: true)
        }
    }
}

// MARK: - The controller

/// Runs Flimmer's local helper: the same server code as a child process on 127.0.0.1, with an
/// embedded database in the app's container.
///
/// - `start()` launches it with the data folder, a free loopback port and a one-time secret,
///   and waits for `GET /health`.
/// - A helper that dies is started again, with a growing delay; after `maxRestarts` failures in
///   a row the state is `.failed`. A helper that asks for a restart (after a restore) gets one
///   at once. One that cannot open its database reports `.recovery`.
/// - `stop()` asks it to shut down (`POST /local/shutdown`), then SIGTERM, then SIGKILL.
/// - Only one helper may use a data folder: the helper's own folder lock decides, and a second
///   Flimmer gets `.failed(.locked)`.
///
/// The port and the secret stay the same for the life of this object, so the app's API client
/// and media URLs survive a restart of the helper.
public actor LocalServer {
    public struct Timing: Sendable {
        /// How long a launch may take before `/health` answers (the first start builds the database).
        public var healthTimeout: Double = 90
        /// Whether a launch has waited `healthTimeout` for `/health`: made when the wait begins,
        /// asked after each probe that got no answer, and the helper is killed only when it says
        /// so. By default on the suspending clock (`clockDeadline`): time the Mac slept, or a
        /// change of the clock, is not taken as time the helper had.
        ///
        /// Tests make it an event: their 2 s on the clock ran out while a loaded test process
        /// stood still for about 4 s, and the poller, the first time it ran again, killed a helper
        /// it had never given a chance to answer (or one that was exiting by itself with
        /// `locked` or `configuration`), so the test saw a restart nobody had caused.
        public var healthDeadline: @Sendable (_ seconds: Double) -> @Sendable () -> Bool = Timing.clockDeadline
        public var pollInterval: Double = 0.1
        /// After `POST /local/shutdown`: how long to wait for the exit before SIGTERM.
        public var shutdownGrace: Double = 12
        /// After SIGTERM: how long before SIGKILL.
        public var terminateGrace: Double = 4
        /// After SIGKILL: how long to wait for the exit before it is taken as gone.
        public var killGrace: Double = 5
        /// The longest `stop()` can take: the shutdown request's grace, then SIGTERM's, then SIGKILL's.
        public var longestStop: Double { shutdownGrace + terminateGrace + killGrace }
        /// Crashes in a row before giving up.
        public var maxRestarts = 5
        /// A helper that was healthy this long starts the count over when it next dies.
        public var healthyReset: Double = 30
        /// Seconds before restart attempt `n` (1 = first).
        public var restartDelay: @Sendable (Int) -> Double = { ReconnectBackoff.delay(attempt: $0 - 1, base: 0.5, cap: 10, jitter: 0) }

        public init() {}

        /// `seconds` from now on the suspending clock: true once they have passed.
        public static func clockDeadline(_ seconds: Double) -> @Sendable () -> Bool {
            let end = SuspendingClock.now.advanced(by: .seconds(seconds))
            return { SuspendingClock.now >= end }
        }
    }

    public struct Configuration: Sendable {
        public var location: LocalHelperLocation?
        /// ffmpeg and ffprobe, when the app has them; nil and the helper answers `needs_ffmpeg`.
        public var mediaTools: LocalMediaTools?
        public var paths: LocalServerPaths
        /// Name of the local owner on first start, and the language of the first workspace's name.
        public var ownerName: String
        public var language: String
        /// The user's AI keys (and the cleared provider variables), read at every launch.
        public var keys: @Sendable () -> [String: String]
        /// The same keys by provider, for the RUNNING helper (`handKeys`): nil takes one away.
        public var providerKeys: @Sendable () -> [String: String?]
        /// The custom models' keys, in the app's Keychain (`LocalCustomModelKeys`).
        public var customModelKeys: LocalCustomModelKeys
        public var timing: Timing

        public init(location: LocalHelperLocation?, mediaTools: LocalMediaTools? = nil, paths: LocalServerPaths, ownerName: String = NSFullUserName(),
                    language: String = Localization.language, keys: @escaping @Sendable () -> [String: String] = { [:] },
                    providerKeys: @escaping @Sendable () -> [String: String?] = { [:] },
                    customModelKeys: LocalCustomModelKeys = .none, timing: Timing = Timing()) {
            self.location = location
            self.mediaTools = mediaTools
            self.paths = paths
            self.ownerName = ownerName
            self.language = language
            self.keys = keys
            self.providerKeys = providerKeys
            self.customModelKeys = customModelKeys
            self.timing = timing
        }
    }

    private let configuration: Configuration
    private let launcher: any LocalHelperLauncher
    private let probe: any LocalHelperProbe
    private let secret: String
    private var port: Int?

    public private(set) var state: LocalServerState = .stopped
    private var observers: [UUID: AsyncStream<LocalServerState>.Continuation] = [:]
    /// How many paid jobs the running helper has in flight (its `paid-jobs` event, which it sends
    /// at every change: `FLIMMER {"event":"paid-jobs","running":N}`). 0 while no helper runs: a
    /// helper that starts again, or ends, has none.
    public private(set) var paidJobsRunning = 0
    private var paidJobObservers: [UUID: AsyncStream<Int>.Continuation] = [:]

    private var process: (any LocalHelperProcess)?
    /// Counts launches; callbacks from an older launch are ignored.
    private var generation = 0
    private var stopping = false
    private var failures = 0
    private var everHealthy = false
    private var healthySince: Date?
    private var forceRecovery = false
    private var fatal: (code: String, message: String, pid: Int32?)?
    private var recentOutput: [String] = []
    private var restartTask: Task<Void, Never>?
    /// A fingerprint of the keys the running helper holds (never the keys): what it was
    /// launched with, then what it was last handed.
    private var heldKeys: String?
    /// The custom models the helper has said exist (`syncKeys`).
    private var knownModelIds: [String] = []
    private var keyHandover: Task<LocalKeyHandoverOutcome, Never>?

    public init(configuration: Configuration,
                launcher: any LocalHelperLauncher = ProcessHelperLauncher(),
                probe: any LocalHelperProbe = HTTPHelperProbe(),
                secret: String = LocalServer.makeSecret()) {
        self.configuration = configuration
        self.launcher = launcher
        self.probe = probe
        self.secret = secret
    }

    /// 32 random bytes as hex, from the system generator.
    public static func makeSecret() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(UInt64.random(in: .min ... .max, using: &generator), radix: 16).leftPadded(to: 16) }.joined()
    }

    /// The current state, then every change.
    public func states() -> AsyncStream<LocalServerState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: LocalServerState.self, bufferingPolicy: .bufferingNewest(16))
        observers[id] = continuation
        continuation.yield(state)
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        return stream
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    /// The number of paid jobs in flight now, then every change (`paidJobsRunning`).
    public func paidJobs() -> AsyncStream<Int> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(16))
        paidJobObservers[id] = continuation
        continuation.yield(paidJobsRunning)
        continuation.onTermination = { [weak self] _ in Task { await self?.removePaidJobObserver(id) } }
        return stream
    }

    private func removePaidJobObserver(_ id: UUID) { paidJobObservers[id] = nil }

    private func setPaidJobs(_ running: Int) {
        let running = max(0, running)
        guard running != paidJobsRunning else { return }
        paidJobsRunning = running
        for observer in paidJobObservers.values { observer.yield(running) }
    }

    /// What the paid jobs in flight are (`GET /local/status`), for the quit question: waits at most
    /// `timeout` seconds. Nil when no helper runs or it did not answer in time.
    public func paidJobKinds(timeout: TimeInterval = 1) async -> LocalPaidJobs? {
        guard paidJobsRunning > 0, let endpoint = state.endpoint else { return nil }
        return await probe.paidJobs(endpoint, timeout: timeout)
    }

    private func set(_ new: LocalServerState) {
        guard new != state else { return }
        state = new
        for observer in observers.values { observer.yield(new) }
    }

    /// The process id of the running helper (for diagnostics and tests).
    public var helperPID: Int32? { process?.pid }

    // MARK: Start

    /// Starts the helper unless it is already starting or running. Returns at once; follow
    /// `states()` (or `waitUntilSettled()`) for the outcome.
    public func start() {
        switch state {
        case .starting, .running, .recovery: return
        case .stopped, .failed: break
        }
        guard process == nil else { return }
        stopping = false
        failures = 0
        everHealthy = false
        forceRecovery = false
        launch(attempt: 1)
    }

    /// Waits until the helper is running, needs recovery, or has failed.
    @discardableResult
    public func waitUntilSettled() async -> LocalServerState {
        for await state in states() {
            switch state {
            case .running, .recovery, .failed: return state
            case .stopped where process == nil && restartTask == nil: return state
            default: continue
            }
        }
        return state
    }

    private func launch(attempt: Int) {
        guard let location = configuration.location else { set(.failed(.helperMissing)); return }
        generation += 1
        let generation = generation
        fatal = nil
        // A helper that starts has no paid jobs (the one before, if any, has ended).
        setPaidJobs(0)
        recentOutput.removeAll()
        healthySince = nil
        set(.starting(attempt: attempt))

        if port == nil { port = LocalPort.free() }
        guard let port else { set(.failed(.launch(L("localServer.detail.noPort")))); return }
        let endpoint = LocalServerEndpoint(port: port, secret: secret)

        let paths = configuration.paths
        do {
            try FileManager.default.createDirectory(at: paths.dataDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: paths.backupDirectory, withIntermediateDirectories: true)
        } catch {
            set(.failed(.launch(error.localizedDescription)))
            return
        }
        // The helper's whole environment. Nothing is inherited from the app's own.
        var environment = configuration.keys()
        // What the helper holds from its launch: the provider keys (the custom models' keys
        // are handed over when it answers: `syncKeys`).
        heldKeys = nil
        environment.merge([
            "PATH": "/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "TMPDIR": NSTemporaryDirectory(),
            "NODE_ENV": "production",
            "FLIMMER_MODE": "local",
            "DATA_DIR": paths.dataDirectory.path,
            "BACKUP_DIR": paths.backupDirectory.path,
            "FLIMMER_LOCAL_SECRET": secret,
            "PORT": String(port),
            "FLIMMER_LOCAL_NAME": configuration.ownerName,
            "FLIMMER_LANG": configuration.language,
            "AUTO_ANALYZE_UPLOADS": "false",
        ]) { _, fixed in fixed }
        // The media tools' paths, or neither variable: nothing the user set reaches the helper.
        environment["FFMPEG_PATH"] = nil
        environment["FFPROBE_PATH"] = nil
        if let tools = configuration.mediaTools { environment.merge(tools.environment) { _, fixed in fixed } }
        if forceRecovery { environment["FLIMMER_RECOVERY"] = "1" }

        do {
            process = try launcher.launch(
                LocalHelperLaunch(location: location, environment: environment),
                onLine: { [weak self] line in Task { await self?.received(line, generation: generation) } },
                onExit: { [weak self] exit in Task { await self?.exited(exit, generation: generation) } })
        } catch {
            log.error("helper launch failed: \(error.localizedDescription, privacy: .public)")
            set(.failed(.launch(error.localizedDescription)))
            return
        }
        log.info("helper launched, pid \(self.process?.pid ?? 0), port \(port), attempt \(attempt)")
        Task { await self.waitForHealth(endpoint, generation: generation) }
    }

    private func waitForHealth(_ endpoint: LocalServerEndpoint, generation: Int) async {
        let limitPassed = configuration.timing.healthDeadline(configuration.timing.healthTimeout)
        while generation == self.generation, process != nil, !stopping {
            if let health = await probe.health(endpoint) {
                guard generation == self.generation, process != nil, !stopping else { return }
                everHealthy = true
                healthySince = Date()
                switch health {
                case .ready:
                    // Before anything is asked of it: the scrub, and the keys from the Keychain.
                    await syncKeys(endpoint)
                    guard generation == self.generation, process != nil, !stopping else { return }
                    set(.running(endpoint))
                case .recovery(let info): set(.recovery(endpoint, info))
                }
                return
            }
            if limitPassed() {
                log.error("helper did not answer /health in time; killing it")
                process?.signal(SIGKILL)
                return
            }
            try? await Task.sleep(for: .seconds(configuration.timing.pollInterval))
        }
    }

    private func received(_ line: String, generation: Int) {
        guard generation == self.generation else { return }
        // Kept for a crash report. The helper never prints secrets; strip ours anyway.
        let safe = line.replacingOccurrences(of: secret, with: "<secret>")
        recentOutput.append(safe)
        if recentOutput.count > 30 { recentOutput.removeFirst(recentOutput.count - 30) }
        // The helper's own event lines hold no user content (ports, pids, backup names); the
        // rest of its output may, so it is logged as private.
        if line.hasPrefix("FLIMMER ") { log.info("helper: \(safe, privacy: .public)") } else { log.debug("helper: \(safe, privacy: .private)") }
        guard line.hasPrefix("FLIMMER "), let data = line.dropFirst(8).data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        switch event["event"] as? String {
        case "fatal":
            fatal = (event["code"] as? String ?? "", event["message"] as? String ?? "", (event["pid"] as? Int).map(Int32.init))
        case "paid-jobs":
            // The helper's count of paid work in flight (videoproducer `local/app.ts`, at every change).
            if let running = event["running"] as? Int { setPaidJobs(running) }
        default:
            break
        }
    }

    private func exited(_ exit: LocalHelperExit, generation: Int) {
        guard generation == self.generation else { return }
        process = nil
        // Whatever it was doing has ended with it.
        setPaidJobs(0)
        log.info("helper exited: code \(exit.code), signal \(exit.signaled)")
        if stopping { set(.stopped); return }

        if !exit.signaled {
            switch exit.code {
            case LocalHelperExit.restart:
                // After a restore: start again at once, without counting it as a failure.
                forceRecovery = false
                launch(attempt: 1)
                return
            case LocalHelperExit.locked:
                set(.failed(.locked(pid: fatal?.pid)))
                return
            case LocalHelperExit.configuration:
                set(.failed(.configuration(fatal?.message ?? L("localServer.detail.configuration"))))
                return
            default: break
            }
        }

        // A crash (or an exit nobody asked for): start it again, with a growing delay.
        if let healthySince, Date().timeIntervalSince(healthySince) >= configuration.timing.healthyReset { failures = 0 }
        failures += 1
        guard failures <= configuration.timing.maxRestarts else {
            set(.failed(.crashed(detail: recentOutput.suffix(12).joined(separator: "\n"))))
            return
        }
        // Never came up at all, three times: let it start in recovery mode instead of opening the database.
        if !everHealthy, failures >= 3 { forceRecovery = true }
        let attempt = failures + 1
        set(.starting(attempt: attempt))
        let delay = configuration.timing.restartDelay(failures)
        restartTask?.cancel()
        restartTask = Task { [generation] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self.relaunch(attempt: attempt, after: generation)
        }
    }

    private func relaunch(attempt: Int, after generation: Int) {
        restartTask = nil
        guard generation == self.generation, !stopping, process == nil else { return }
        launch(attempt: attempt)
    }

    // MARK: Stop

    /// Shuts the helper down: a shutdown request, then SIGTERM, then SIGKILL. Returns when the
    /// process is gone.
    public func stop() async {
        stopping = true
        restartTask?.cancel()
        restartTask = nil
        guard let process else { set(.stopped); return }
        let timing = configuration.timing
        if let endpoint = state.endpoint, await probe.shutdown(endpoint) {
            if await waitForExit(timing.shutdownGrace) { return }
            log.error("helper did not exit after a shutdown request; sending SIGTERM")
        }
        guard self.process != nil else { set(.stopped); return }
        process.signal(SIGTERM)
        if await waitForExit(timing.terminateGrace) { return }
        log.error("helper did not exit after SIGTERM; killing it")
        self.process?.signal(SIGKILL)
        _ = await waitForExit(timing.killGrace)
        if self.process != nil { self.process = nil; generation += 1; setPaidJobs(0) }
        set(.stopped)
    }

    private func waitForExit(_ seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while process != nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return process == nil
    }

    /// Stops and starts the helper.
    public func restart() async {
        await stop()
        start()
    }

    // MARK: Keys

    /// The keys as they are stored now, for the helper: every provider's (nil where there is
    /// none) and the key of each custom model that has one in the Keychain.
    private func storedHandover() -> LocalKeyHandover {
        LocalKeyHandover(providers: configuration.providerKeys(), customModels: configuration.customModelKeys.handover(for: knownModelIds))
    }

    /// When the helper has just answered: THE SCRUB (a custom model's key that an older
    /// version left in the local database goes into the Keychain, and only then is the column
    /// emptied), and then the keys from the Keychain go to the helper. A helper that does not
    /// know these endpoints (an older one) is left as it is: it has the keys of its launch.
    private func syncKeys(_ endpoint: LocalServerEndpoint) async {
        if let stored = await probe.storedKeys(endpoint) {
            knownModelIds = stored.modelIds
            if !stored.customModels.isEmpty {
                // Into the Keychain first; the helper empties only what is safely there.
                let safe = configuration.customModelKeys.adopt(stored.customModels)
                if !safe.isEmpty {
                    let cleared = await probe.clearStoredKeys(endpoint, ids: safe)
                    log.info("custom model keys moved from the local database to the Keychain: \(cleared.count) of \(stored.customModels.count)")
                }
            }
        }
        let handover = storedHandover()
        if await probe.handKeys(endpoint, handover) != nil { heldKeys = handover.fingerprint }
    }

    /// After a key was added, changed or removed in the app: the RUNNING helper is handed the
    /// keys as they are stored now. Nothing is restarted, and a job that runs keeps the key it
    /// started with, so nothing in flight is disturbed. However many keys were changed and
    /// however many times this is called, the helper is asked only when what it holds differs
    /// from what is stored. Returns whether the helper now holds the stored keys (false: it is
    /// not running, or did not take them; the next launch reads them from the Keychain).
    @discardableResult
    public func handKeys() async -> Bool {
        await handOverKeys().helperHoldsStoredKeys
    }

    /// The same, saying what happened (`LocalKeyHandoverOutcome`): `.handed` only when the helper
    /// took keys that differ from the ones it held, so that what it offers (its model lists) may
    /// have changed; `.unchanged` when it already held them and nothing was sent. Of calls made
    /// together for one change, one is `.handed` and the others `.unchanged`.
    public func handOverKeys() async -> LocalKeyHandoverOutcome {
        while let running = keyHandover { _ = await running.value }
        guard process != nil, !stopping, let endpoint = state.endpoint else { return .notRunning }
        let task = Task { () -> LocalKeyHandoverOutcome in
            defer { self.keyHandover = nil }
            // A model added since the helper started is known by now.
            if let stored = await self.probe.storedKeys(endpoint) { self.knownModelIds = stored.modelIds }
            let handover = self.storedHandover()
            guard handover.fingerprint != self.heldKeys else { return .unchanged }
            guard await self.probe.handKeys(endpoint, handover) != nil else { return .refused }
            self.heldKeys = handover.fingerprint
            return .handed
        }
        keyHandover = task
        return await task.value
    }

    // MARK: Recovery

    /// Restores a backup (default: the newest that opens). The helper then restarts by itself;
    /// follow `states()` for `.running`. Returns the restored backup's name.
    @discardableResult
    public func restore(name: String? = nil) async throws -> String {
        guard case .recovery(let endpoint, _) = state else {
            throw APIError.server(status: 409, message: L("localServer.nothingToRestore"))
        }
        return try await probe.restore(endpoint, name: name)
    }

    /// Starts over with an empty database (when there is nothing to restore). The old data
    /// folder is moved aside, not deleted. The helper then restarts by itself.
    public func reset() async throws {
        guard case .recovery(let endpoint, _) = state else {
            throw APIError.server(status: 409, message: L("localServer.nothingToRestore"))
        }
        try await probe.reset(endpoint)
    }
}

/// A free loopback port, found by binding to port 0.
public enum LocalPort {
    public static func free() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { return nil }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else { return nil }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}

/// A secret store that keeps nothing (the default of a `LocalServer.Configuration` made
/// without one, as in tests that are not about keys).
struct NoSecrets: LocalSecretStore {
    func get(_ account: String) -> String? { nil }
    func set(_ value: String, for account: String) throws {}
    func remove(_ account: String) {}
}
