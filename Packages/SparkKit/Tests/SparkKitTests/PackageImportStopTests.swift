import Foundation
import Testing
@testable import SparkKit

/// An import stopped after the server answered 202 and
/// before the app had read that answer. The app now names the job's id itself
/// (`X-Flimmer-Package-Job`), so the stop sends `DELETE /api/project-packages/<that id>` at once.
/// Against main nothing was sent (`serverJob` was nil until the answer was read), the import went
/// on, and the project appeared although the user had stopped it. The server's side is
/// videoproducer test/project-package-db.test.ts ("stopped by its own id").
@MainActor
@Suite(.serialized) struct PackageImportStopTests {
    func packageFile() throws -> URL {
        let dir = TestTemp.folder("fix2-import-stop")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("p.flimmerproject")
        try Data("PK not really a package".utf8).write(to: file)
        return file
    }

    @Test func aStopBeforeThe202IsReadCancelsTheJobByTheAppsOwnId() async throws {
        let file = try packageFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let server = HeldStubProtocol.serve("fix2-import-stop") { request, _ in
            let path = request.url?.path() ?? ""
            let own = request.value(forHTTPHeaderField: "X-Flimmer-Package-Job") ?? "pkg_server"
            if request.httpMethod == "POST", path == "/api/projects/import-package" {
                // The server has the package and has answered; the answer is held on its way.
                return .init(202, #"{"data":{"job":{"id":"\#(own)","kind":"package_import","status":"running","phase":"saving","progress":0.1}}}"#, hold: "answer")
            }
            if request.httpMethod == "DELETE", path.hasPrefix("/api/project-packages/") {
                let id = String(path.dropFirst("/api/project-packages/".count))
                return .init(200, #"{"data":{"job":{"id":"\#(id)","kind":"package_import","status":"canceled","phase":"saving","progress":0.1}}}"#)
            }
            return .init(404, #"{"error":"no","code":"not_found"}"#)
        }
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        transfer.importPackage(api: server.api, file: file, workspaceId: "w1", summary: nil, local: false)
        for _ in 0..<400 where !server.calls.contains("POST /api/projects/import-package") { try? await Task.sleep(for: .milliseconds(5)) }
        let post = try #require(server.requests.first { $0.request.httpMethod == "POST" }?.request)
        let own = try #require(post.value(forHTTPHeaderField: "X-Flimmer-Package-Job"))
        #expect(own.wholeMatch(of: #/pkg_[0-9a-f]{32}/#) != nil, "the server's form of a job id: \(own)")

        transfer.cancel()
        #expect(transfer.state == .canceled(.import))
        for _ in 0..<400 where !server.calls.contains("DELETE /api/project-packages/\(own)") { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(server.calls.contains("DELETE /api/project-packages/\(own)"), "the stop names the app's own id: \(server.calls)")
        server.release("answer")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!server.calls.contains { $0.hasPrefix("GET /api/project-packages/") }, "nothing is followed after the stop")
        #expect(transfer.state == .canceled(.import))
    }

    @Test func eachImportHasAnIdOfItsOwn() {
        let a = APIClient.newPackageJobId(), b = APIClient.newPackageJobId()
        #expect(a != b && a.count == 36 && a.hasPrefix("pkg_"))
    }
}
