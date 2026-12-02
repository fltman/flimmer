import Foundation
import Testing
import Compression
@testable import SparkKit

/// A folder of its own for one test, removed afterwards (in the temporary directory, which a
/// test run points at the work volume).
private func scratch(_ name: String) throws -> URL {
    let url = TestTemp.root.appendingPathComponent("flimmer-pkg-\(name)-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A stored (or deflated) zip of these entries, as the server writes one (CRC left 0: the app
/// reads only the manifest and does not check it).
private func zip(_ entries: [(String, Data)], deflate: Bool = false) -> Data {
    var out = Data(), central = Data()
    func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
    func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
    for (name, raw) in entries {
        var data = raw
        if deflate {
            var buffer = [UInt8](repeating: 0, count: raw.count + 1024)
            let n = raw.withUnsafeBytes { src in
                compression_encode_buffer(&buffer, buffer.count, src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
            data = Data(buffer.prefix(n))
        }
        let nameData = Data(name.utf8), offset = out.count
        let method = deflate ? 8 : 0
        for part in [u32(0x04034b50), u16(20), u16(0x0800), u16(method), u16(0), u16(0), u32(0),
                     u32(data.count), u32(raw.count), u16(nameData.count), u16(0), nameData, data] { out.append(part) }
        for part in [u32(0x02014b50), u16(20), u16(20), u16(0x0800), u16(method), u16(0), u16(0), u32(0),
                     u32(data.count), u32(raw.count), u16(nameData.count), u16(0), u16(0), u16(0), u16(0), u32(0), u32(offset), nameData] {
            central.append(part)
        }
    }
    let cdOffset = out.count
    out.append(central)
    for part in [u32(0x06054b50), u16(0), u16(0), u16(entries.count), u16(entries.count), u32(central.count), u32(cdOffset), u16(0)] { out.append(part) }
    return out
}

private func manifest(version: Int = 1, name: String = "Sjön i dimma") -> Data {
    Data(#"""
    {"format":"flimmer.project","formatVersion":\#(version),"versions":{"server":"1.0.0","schema":"6:0006_secret_hashes"},
     "projectSha256":"\#(String(repeating: "a", count: 64))","project":{"name":"\#(name)"},
     "counts":{"stories":1,"scenes":2,"shots":3,"takes":0,"canvasNodes":5,"scripts":1,"audioClips":2,"mediaFiles":4},
     "omitted":{"members":3,"comments":1},
     "media":[{"file":"media/\#(String(repeating: "b", count: 64)).png","size":1200000,"sha256":"\#(String(repeating: "b", count: 64))","contentType":"image/png"},
              {"file":"media/\#(String(repeating: "c", count: 64)).wav","size":300000,"sha256":"\#(String(repeating: "c", count: 64))","contentType":"audio/wav"}]}
    """#.utf8)
}

// MARK: - Reading a package before an import

@Suite(.swedish) struct ProjectPackageSummaryTests {
    @Test func readsTheManifestStoredOrDeflated() throws {
        let dir = try scratch("summary")
        defer { try? FileManager.default.removeItem(at: dir) }
        for deflate in [false, true] {
            let file = dir.appendingPathComponent("p\(deflate).flimmerproject")
            try zip([("manifest.json", manifest()), ("project.json", Data("{}".utf8))], deflate: deflate).write(to: file)
            let summary = try ProjectPackageSummary.read(file)
            #expect(summary.name == "Sjön i dimma")
            #expect(summary.formatVersion == 1)
            #expect(summary.counts["shots"] == 3 && summary.omitted["members"] == 3)
            #expect(summary.mediaBytes == 1_500_000)
            #expect(summary.fileSize > 0)
            #expect(ProjectPackageText.contents(summary.counts)
                    == "1 berättelse, 2 scener, 3 shots, 5 canvasnoder, 1 manus, 2 ljudklipp och 4 mediefiler")
        }
    }

    @Test func refusesWhatIsNoPackageAndANewerFormat() throws {
        let dir = try scratch("refuse")
        defer { try? FileManager.default.removeItem(at: dir) }
        let words = dir.appendingPathComponent("words.flimmerproject")
        try Data("this is no zip at all, just some words in a file".utf8).write(to: words)
        #expect(throws: ProjectPackageSummary.ReadError.notAPackage) { try ProjectPackageSummary.read(words) }
        let other = dir.appendingPathComponent("other.flimmerproject")
        try zip([("readme.txt", Data("hi".utf8))]).write(to: other)
        #expect(throws: ProjectPackageSummary.ReadError.notAPackage) { try ProjectPackageSummary.read(other) }
        let newer = dir.appendingPathComponent("newer.flimmerproject")
        try zip([("manifest.json", manifest(version: 2))]).write(to: newer)
        #expect(throws: ProjectPackageSummary.ReadError.newerFormat(2)) { try ProjectPackageSummary.read(newer) }
        #expect(ProjectPackageText.readFailure(.newerFormat(2)) == L("serverError.packageNewerFormat"))
    }

    @Test func fileNamesAndSizes() {
        #expect(ProjectPackage.fileName(project: "Sjön: i/dimma") == "Sjön- i-dimma.flimmerproject")
        #expect(ProjectPackage.fileName(project: "  ") == "\(L("packageExport.fileName.project")).flimmerproject")
        #expect(ProjectPackageText.size(1_234_567) == "1,2 MB")
        #expect(ProjectPackageText.size(45_600_000) == "46 MB")
        #expect(ProjectPackageText.size(2_345_000_000) == "2,3 GB")
        #expect(ProjectPackage.isPackage(URL(fileURLWithPath: "/x/A.FlimmerProject")))
    }
}

// MARK: - Where an agent may read and write

@Suite struct AgentFolderAccessTests {
    func reason(_ body: () throws -> URL) -> (AgentAPIError.Code, String?)? {
        do { _ = try body(); return nil } catch let error as AgentAPIError { return (error.code, error.reason) } catch { return (.internal, "\(error)") }
    }

    @Test func onlyInsideApprovedFoldersAndNeverThroughALink() throws {
        let root = try scratch("folders")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let approved = root.appendingPathComponent("Approved"), outside = root.appendingPathComponent("Outside")
        try fm.createDirectory(at: approved.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let access = AgentFolderAccess(folders: [approved])
        let ext = ProjectPackage.fileExtension

        // Inside, and inside a folder in it.
        #expect(try access.file(approved.path + "/a.flimmerproject", for: .write(overwrite: false), fileExtension: ext).lastPathComponent == "a.flimmerproject")
        #expect(try access.file(approved.path + "/Sub/b.flimmerproject", for: .write(overwrite: false), fileExtension: ext).path.hasSuffix("/Sub/b.flimmerproject"))
        // An absolute path outside.
        #expect(reason { try access.file(outside.path + "/x.flimmerproject", for: .write(overwrite: false), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        #expect(reason { try access.file("/Users/x.flimmerproject", for: .write(overwrite: false), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        // `..` that climbs out, and one that would stay inside: both refused, never resolved.
        #expect(reason { try access.file(approved.path + "/../Outside/x.flimmerproject", for: .write(overwrite: false), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        #expect(reason { try access.file(approved.path + "/Sub/../x.flimmerproject", for: .write(overwrite: false), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        // A link inside the approved folder that points out: a folder link, and a file link.
        try fm.createSymbolicLink(at: approved.appendingPathComponent("Escape"), withDestinationURL: outside)
        #expect(reason { try access.file(approved.path + "/Escape/x.flimmerproject", for: .write(overwrite: false), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        let target = outside.appendingPathComponent("real.flimmerproject")
        try Data("x".utf8).write(to: target)
        try fm.createSymbolicLink(at: approved.appendingPathComponent("link.flimmerproject"), withDestinationURL: target)
        #expect(reason { try access.file(approved.path + "/link.flimmerproject", for: .read, fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        #expect(reason { try access.file(approved.path + "/link.flimmerproject", for: .write(overwrite: true), fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
        // Malformed: relative, ~, the wrong extension.
        #expect(reason { try access.file("Approved/x.flimmerproject", for: .read, fileExtension: ext) }! == (.badRequest, nil))
        #expect(reason { try access.file("~/x.flimmerproject", for: .read, fileExtension: ext) }! == (.badRequest, nil))
        #expect(reason { try access.file(approved.path + "/x.zip", for: .read, fileExtension: ext) }! == (.badRequest, nil))
        // No approved folder at all.
        #expect(reason { try AgentFolderAccess(folders: []).file(approved.path + "/a.flimmerproject", for: .read, fileExtension: ext) }! == (.unprocessable, "folder_not_allowed"))
    }

    @Test func neverWritesOverWithoutOverwriteAndReadsOnlyWhatIsThere() throws {
        let root = try scratch("overwrite")
        defer { try? FileManager.default.removeItem(at: root) }
        let access = AgentFolderAccess(folders: [root])
        let file = root.appendingPathComponent("p.flimmerproject")
        #expect(reason { try access.file(file.path, for: .read, fileExtension: "flimmerproject") }! == (.notFound, nil))
        try Data("x".utf8).write(to: file)
        #expect(reason { try access.file(file.path, for: .write(overwrite: false), fileExtension: "flimmerproject") }! == (.unprocessable, "file_exists"))
        #expect(try access.file(file.path, for: .write(overwrite: true), fileExtension: "flimmerproject").lastPathComponent == "p.flimmerproject")
        #expect(try access.file(file.path, for: .read, fileExtension: "flimmerproject").lastPathComponent == "p.flimmerproject")
        #expect(reason { try access.file(root.path + "/nowhere/p.flimmerproject", for: .write(overwrite: false), fileExtension: "flimmerproject") }! == (.unprocessable, "no_such_folder"))
    }
}

// MARK: - The two operations

@Suite struct ProjectPackageOperationTests {
    @Test func theOperationsAreDeclaredAsJobsWithClosedSchemas() throws {
        let export = try #require(AgentOperations.named("project.exportPackage"))
        let importing = try #require(AgentOperations.named("project.importPackage"))
        #expect(export.method == .POST && export.path == "/api/v1/projects/{id}/package" && export.startsJob && !export.paid)
        #expect(importing.method == .POST && importing.path == "/api/v1/projects/import-package" && importing.startsJob && !importing.paid)
        guard case .object(let schema) = export.paramsSchema, case .object(let props)? = schema["properties"] else { Issue.record("no schema"); return }
        #expect(schema["additionalProperties"] == .bool(false))
        #expect(Set(props.keys) == ["id", "path", "overwrite", "rationale"])
        #expect(schema["required"] == .array(["id", "path"]))
        guard case .object(let importSchema) = importing.paramsSchema, case .object(let importProps)? = importSchema["properties"] else { return }
        #expect(Set(importProps.keys) == ["path", "rationale"])
        // The tool names the assistants get (the series' shared rules).
        #expect(AgentRouter.match(method: "POST", path: "/api/v1/projects/6f1c/package") == .operation(export, pathParams: ["id": "6f1c"]))
        #expect(AgentRouter.match(method: "POST", path: "/api/v1/projects/import-package") == .operation(importing, pathParams: [:]))
        #expect(AgentOperations.projectRemovals().isEmpty, "neither removes or restores a project")
        #expect(AgentOperation.shownForEveryCaller.isSuperset(of: ["project.exportPackage", "project.importPackage"]))
    }

    @Test func aTransferAsAJob() {
        let done = AgentJobRegistry.update(for: .exported(URL(fileURLWithPath: "/V/p.flimmerproject"), bytes: 42), overall: nil)
        #expect(done.status == .done && done.result?["path"] == .string("/V/p.flimmerproject") && done.result?["size"] == .number(42))
        let imported = AgentJobRegistry.update(for: .imported(projectId: "p2", name: "Sjön", ignoredFields: ["shots.*.lens"]), overall: nil)
        #expect(imported.result?["projectId"] == .string("p2") && imported.result?["ignoredFields"] == .array(["shots.*.lens"]))
        #expect(AgentJobRegistry.update(for: .running(.import, .uploading, fraction: 0.5), overall: 0.25) == AgentJobUpdate(.running, progress: 0.25))
        #expect(AgentJobRegistry.update(for: .canceled(.export), overall: nil).status == .cancelled)
        let failed = AgentJobRegistry.update(for: .failed(.import, .init(message: "x", agentCode: .unprocessable, agentMessage: "No room.", reason: "not_enough_space")), overall: nil)
        #expect(failed.status == .failed && failed.error == .init(.unprocessable, "No room. (not_enough_space)"))
    }
}

// MARK: - An export and an import against a stub server

/// Records what the stub server was asked, by host.
private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.withLock { list.append(s) } }
    var all: [String] { lock.withLock { list } }
}

@MainActor
@Suite(.swedish, .serialized) struct ProjectPackageTransferTests {
    func api(_ host: String) -> APIClient {
        APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                  session: StubProtocol.session)
    }

    /// Waits for `the transfer to end`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func until(_ transfer: ProjectPackageTransfer, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while transfer.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        if transfer.isRunning { Issue.record("until: the transfer still ran after 10 s", sourceLocation: sourceLocation) }
    }

    nonisolated static func job(_ status: String, progress: Double = 0.5, result: String = "null", error: String = "null") -> String {
        #"{"data":{"job":{"id":"pkg_1","kind":"package_export","status":"\#(status)","phase":"writing","progress":\#(progress),"result":\#(result),"error":\#(error)}}}"#
    }

    @Test func exportsToTheFileAndDiscardsTheServersCopy() async throws {
        let dir = try scratch("export")
        defer { try? FileManager.default.removeItem(at: dir) }
        let calls = Calls()
        StubProtocol.setHandler({ request in
            let what = "\(request.httpMethod ?? "") \(request.url!.path)"
            calls.add(what)
            switch what {
            case "POST /api/projects/p1/package": return (202, Self.job("running", progress: 0))
            case "GET /api/project-packages/pkg_1":
                let n = calls.all.filter { $0 == "GET /api/project-packages/pkg_1" }.count
                return (200, n < 2 ? Self.job("running") : Self.job("done", progress: 1, result: #"{"fileName":"Sjön.flimmerproject","size":11,"download":"/api/project-packages/pkg_1/file","skippedMedia":2}"#))
            case "GET /api/project-packages/pkg_1/file": return (200, "PACKAGE-BYTES")
            case "DELETE /api/project-packages/pkg_1": return (200, Self.job("done", progress: 1))
            default: return (404, #"{"error":"no","code":"not_found"}"#)
            }
        }, host: "pkg-export")
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        var ended: ProjectPackageTransfer.State?
        transfer.onFinish = { ended = $0 }
        let destination = dir.appendingPathComponent("Sjön.flimmerproject")
        transfer.export(api: api("pkg-export"), projectId: "p1", to: destination, overwrite: false)
        await until(transfer)
        #expect(transfer.state == .exported(destination, bytes: 11))
        #expect(transfer.skippedMedia == 2, "what the server left out of the package (SkippedMediaTests)")
        #expect(ended == transfer.state)
        #expect(try String(contentsOf: destination, encoding: .utf8) == "PACKAGE-BYTES")
        #expect(calls.all.last == "DELETE /api/project-packages/pkg_1", "the server's copy is discarded")

        // A file there is never written over without overwrite: refused before anything is asked.
        let before = calls.all.count
        transfer.dismiss()
        transfer.export(api: api("pkg-export"), projectId: "p1", to: destination, overwrite: false)
        await until(transfer)
        guard case .failed(.export, let failure) = transfer.state else { Issue.record("\(transfer.state)"); return }
        #expect(failure.reason == "file_exists" && failure.agentCode == .unprocessable)
        #expect(failure.message == L("projectPackage.fileExists", "Sjön.flimmerproject"))
        #expect(calls.all.count == before)
    }

    @Test func checksTheFreeSpaceBeforeItDownloads() async throws {
        let dir = try scratch("space")
        defer { try? FileManager.default.removeItem(at: dir); FreeSpace.testOverride = nil }
        let calls = Calls()
        StubProtocol.setHandler({ request in
            let what = "\(request.httpMethod ?? "") \(request.url!.path)"
            calls.add(what)
            if what == "POST /api/projects/p1/package" { return (202, Self.job("running")) }
            if what.hasPrefix("GET /api/project-packages/pkg_1") && !what.hasSuffix("/file") { return (200, Self.job("done", progress: 1, result: #"{"size":5000000000}"#)) }
            return (200, Self.job("canceled"))
        }, host: "pkg-space")
        FreeSpace.testOverride = 1_000_000
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        transfer.export(api: api("pkg-space"), projectId: "p1", to: dir.appendingPathComponent("p.flimmerproject"), overwrite: false)
        await until(transfer)
        guard case .failed(_, let failure) = transfer.state else { Issue.record("\(transfer.state)"); return }
        #expect(failure.reason == "not_enough_space")
        #expect(!calls.all.contains("GET /api/project-packages/pkg_1/file"), "nothing is downloaded")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("p.flimmerproject").path))
    }

    @Test func importsAndSaysWhatANewerFlimmerWroteThatWasLeftOut() async throws {
        let dir = try scratch("import")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("p.flimmerproject")
        try zip([("manifest.json", manifest())]).write(to: file)
        let calls = Calls()
        StubProtocol.setHandler({ request in
            let what = "\(request.httpMethod ?? "") \(request.url!.path)"
            calls.add(what + "?" + (request.url!.query ?? "") + " " + (request.value(forHTTPHeaderField: "Content-Type") ?? ""))
            if what == "POST /api/projects/import-package" { return (202, Self.job("running")) }
            return (200, Self.job("done", progress: 1, result: #"{"projectId":"p9","name":"Sjön i dimma","ignoredFields":["shots.*.lens"]}"#))
        }, host: "pkg-import")
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        transfer.importPackage(api: api("pkg-import"), file: file, workspaceId: "w1", summary: try ProjectPackageSummary.read(file), local: false)
        await until(transfer)
        #expect(transfer.state == .imported(projectId: "p9", name: "Sjön i dimma", ignoredFields: ["shots.*.lens"]))
        #expect(calls.all.first == "POST /api/projects/import-package?workspaceId=w1 application/zip")
        #expect(ProjectPackageText.ignored(["shots.*.lens"]) == L("projectPackage.ignoredFields", "shots.*.lens"))
    }

    @Test func aRefusedPackageIsTheAppsOwnSentence() async throws {
        let dir = try scratch("refused")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("p.flimmerproject")
        try zip([("manifest.json", manifest())]).write(to: file)
        StubProtocol.setHandler({ _ in (400, #"{"error":"A package has no entry named ../evil.png","code":"package_invalid","reason":"entry_name"}"#) }, host: "pkg-refused")
        let transfer = ProjectPackageTransfer()
        transfer.importPackage(api: api("pkg-refused"), file: file, workspaceId: "w1", summary: nil, local: false)
        await until(transfer)
        guard case .failed(.import, let failure) = transfer.state else { Issue.record("\(transfer.state)"); return }
        #expect(failure.message == L("serverError.packageInvalid"))
        #expect(failure.agentCode == .badRequest && failure.reason == "package_invalid")
        #expect(failure.agentMessage == "A package has no entry named ../evil.png", "an agent gets the server's own words")
    }

    @Test func cancelingStopsTheServersJobToo() async throws {
        let dir = try scratch("cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let calls = Calls()
        StubProtocol.setHandler({ request in
            let what = "\(request.httpMethod ?? "") \(request.url!.path)"
            calls.add(what)
            if what == "DELETE /api/project-packages/pkg_1" { return (200, Self.job("canceled")) }
            return (what.hasPrefix("POST") ? 202 : 200, Self.job("running"))
        }, host: "pkg-cancel")
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        let jobs = AgentJobRegistry()
        transfer.export(api: api("pkg-cancel"), projectId: "p1", to: dir.appendingPathComponent("p.flimmerproject"), overwrite: false)
        let agentJob = jobs.startPackageTransfer(transfer, kind: "projectExport")
        for _ in 0..<400 where !calls.all.contains("GET /api/project-packages/pkg_1") { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(jobs.job(agentJob.id)?.status == .running)
        let canceled = try jobs.cancel(agentJob.id)
        #expect(canceled.status == .cancelled)
        #expect(transfer.state == .canceled(.export))
        for _ in 0..<400 where !calls.all.contains("DELETE /api/project-packages/pkg_1") { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(calls.all.contains("DELETE /api/project-packages/pkg_1"), "the server's job is canceled")
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("p.flimmerproject").path))
    }
}
