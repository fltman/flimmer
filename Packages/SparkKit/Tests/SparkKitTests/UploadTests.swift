import Foundation
import Testing
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import SparkKit

func makePNG(width: Int = 40, height: Int = 20) throws -> URL {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let url = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return url
}

@Suite struct UploadTests {
    @Test func encodesMultipartWithFieldsAndFiles() async throws {
        let png = try makePNG()
        defer { try? FileManager.default.removeItem(at: png) }
        StubProtocol.setHandler({ r in
            let body = FakeShotServer.bodyData(r) ?? Data()
            let text = String(decoding: body, as: UTF8.self)
            let ok = r.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true
                && text.contains(#"name="workspaceId""#) && text.contains("ws-1")
                && text.contains(#"name="projectId""#) && text.contains("p-1")
                && text.contains(#"name="files"; filename="\#(png.lastPathComponent)""#)
                && text.contains("Content-Type: image/png")
                && r.value(forHTTPHeaderField: "Authorization") == "Bearer t"
            return ok ? (200, #"{"data":[{"url":"/uploads/user/x.png","filename":"a.png","mimeType":"image/png","size":10}]}"#)
                      : (400, #"{"error":"bad multipart"}"#)
        }, host: "upload")
        let api = APIClient(baseURL: URL(string: "http://upload")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let result = try await api.upload(files: [png], workspaceId: "ws-1", projectId: "p-1")
        #expect(result.map(\.url) == ["/uploads/user/x.png"])
    }

    @Test func rejectsUnsupportedTypesBeforeSending() async {
        let api = APIClient(baseURL: URL(string: "http://upload-reject")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        await #expect(throws: UploadError.unsupportedType("clip.mkv")) {
            _ = try await api.upload(files: [URL(fileURLWithPath: "/tmp/clip.mkv")], workspaceId: "w", projectId: nil)
        }
        #expect(APIClient.uploadMimeType(for: URL(fileURLWithPath: "/x/A.JPG")) == "image/jpeg")
    }
}

/// Runs against a real server when SPARK_LIVE_URL (and SPARK_LIVE_EMAIL/PASSWORD) are set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveServerTests {
    @Test func uploadAndLookupAgainstRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let png = try makePNG(width: 64, height: 36)
        defer { try? FileManager.default.removeItem(at: png) }
        let uploaded = try await api.upload(files: [png], workspaceId: workspace.id, projectId: nil)
        #expect(uploaded.count == 1 && uploaded[0].mimeType == "image/png")
        let asset = try await api.lookupAsset(url: uploaded[0].url)
        #expect(asset.url == uploaded[0].url)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveCollaborationTests {
    @Test func commentsAndPresenceAgainstRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        let me = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live collab test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")
        let shot = try await api.createShot(sceneId: scene.id, name: "Shot 1")

        let root = try await api.addComment(targetType: "shot", targetId: shot.id, content: "Ljuset är för hårt", workspaceId: workspace.id)
        _ = try await api.addComment(targetType: "shot", targetId: shot.id, content: "Fixar", parentId: root.id, workspaceId: workspace.id)
        try await api.resolveComment(root.id)
        let threads = CommentThread.build(try await api.comments(targetType: "shot", targetId: shot.id))
        #expect(threads.count == 1)
        #expect(threads[0].root.resolved && threads[0].replies.map(\.content) == ["Fixar"])
        #expect(threads[0].root.user?.name == me.name)

        let online = try await api.presenceHeartbeat(workspaceId: workspace.id, page: "project:\(project.id)", label: "Live collab test", userName: me.name)
        #expect(online.contains { $0.userId == me.id && $0.currentPageLabel == "Live collab test" })
    }
}

func makeWAV(seconds: Double = 2, hz: Double = 440) throws -> URL {
    let rate = 22050, n = Int(Double(rate) * seconds)
    var pcm = Data()
    for i in 0..<n {
        let v = Int16(sin(2 * .pi * hz * Double(i) / Double(rate)) * 12000 * (i < n / 2 ? 1 : 0.3))
        withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
    }
    var d = Data("RIFF".utf8)
    func u32(_ x: Int) { withUnsafeBytes(of: UInt32(x).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ x: Int) { withUnsafeBytes(of: UInt16(x).littleEndian) { d.append(contentsOf: $0) } }
    u32(36 + pcm.count); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
    d.append(Data("data".utf8)); u32(pcm.count); d.append(pcm)
    let url = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).wav")
    try d.write(to: url)
    return url
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveTimelineTests {
    @Test func audioUploadMoveAndExport() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live timeline test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")
        var a = try await api.createShot(sceneId: scene.id, name: "Etablering", sortOrder: 0)
        let b = try await api.createShot(sceneId: scene.id, name: "Närbild Pip", sortOrder: 1)
        a = try await api.updateShot(a.id, ShotPatch(duration: 2.5))

        let wav = try makeWAV()
        defer { try? FileManager.default.removeItem(at: wav) }
        let track = try await api.uploadAudio(wav, projectId: project.id, sceneId: scene.id)
        #expect(abs(track.duration - 2) < 0.2)
        #expect(!track.waveform.isEmpty)
        try await api.moveAudio(track.id, projectId: project.id, timelineOffset: 1.25)
        let tracks = try await api.audioTracks(projectId: project.id)
        let layout = TimelineLayout(shots: [a, b], tracks: tracks)
        #expect(layout.audio.first?.start == 1.25)
        #expect(layout.shots.map(\.start) == [0, 2.5])

        let xml = String(decoding: try await api.exportTimeline(.fcpxml, projectId: project.id, sceneIds: [scene.id]).data, as: UTF8.self)
        #expect(xml.contains("<fcpxml") && xml.contains("Närbild Pip"))
        let edl = String(decoding: try await api.exportTimeline(.edl, projectId: project.id, sceneIds: nil).data, as: UTF8.self)
        #expect(edl.contains("TITLE"))
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveProductionTests {
    @Test func crewScheduleCallSheetFlow() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live production test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let s1 = try await api.createScene(storyId: story.id, name: "Torget")
        let s2 = try await api.createScene(storyId: story.id, name: "Köket")

        let dp = try await api.addCrew(projectId: project.id, CrewDraft(name: "Bo Foto", department: .camera, role: .dp, email: "", dailyRate: 5200))
        var ad = try await api.addCrew(projectId: project.id, CrewDraft(name: "Ada", department: .production, role: .ad1st))
        ad = try await api.updateCrew(ad.id, CrewDraft(name: "Ada Ek", department: .direction, role: .ad1st, phone: "070-123"))
        #expect(ad.name == "Ada Ek" && ad.department == .direction && ad.phone == "070-123")
        #expect(try await api.crew(projectId: project.id).count == 2)

        var day = try await api.addShootDay(projectId: project.id, ShootDayDraft(dayNumber: 1, date: Date(timeIntervalSince1970: 1_796_000_000), callTime: "06:30"))
        day = try await api.updateShootDay(day.id, ShootDayDraft(locationAddress: "Stortorget 1", status: .confirmed))
        #expect(day.status == .confirmed && day.locationAddress == "Stortorget 1" && day.callTime == "06:30")
        try await api.scheduleScenes([s2.id, s1.id], on: day.id)
        let days = try await api.shootDays(projectId: project.id)
        #expect(days.first?.scenes.map(\.sceneId) == [s2.id, s1.id])
        try await api.unscheduleScene(s2.id, from: day.id)
        #expect(try await api.shootDays(projectId: project.id).first?.scenes.map(\.sceneId) == [s1.id])

        #expect(try await api.callSheet(dayId: day.id) == nil)
        let sheet = try await api.generateCallSheet(dayId: day.id)
        #expect(sheet.crewCall == "06:30")
        #expect(Set(sheet.entries?.compactMap(\.crewMember?.name) ?? []) == ["Bo Foto", "Ada Ek"])
        let entry = try #require(sheet.entries?.first { $0.crewMemberId == dp.id })
        let updated = try await api.updateCallEntry(entry.id, CallSheetEntryPatch(callTime: "05:45", status: .in))
        #expect(updated.callTime == "05:45" && updated.status == .in)
        try await api.updateCallSheet(sheet.id, generalNotes: "Regn väntas", crewCall: "06:00")
        try await api.publishCallSheet(sheet.id)
        let reloaded = try #require(try await api.callSheet(dayId: day.id))
        #expect(reloaded.isPublished && reloaded.generalNotes == "Regn väntas" && reloaded.crewCall == "06:00")

        #expect(try await api.dayOutOfDays(projectId: project.id).characters.isEmpty)
        try await api.deleteCrew(dp.id)
        try await api.deleteShootDay(day.id)
        #expect(try await api.shootDays(projectId: project.id).isEmpty)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveShareAnalyticsTests {
    @Test func shareFeedbackAndAnalytics() async throws {
        let env = ProcessInfo.processInfo.environment
        let base = env["SPARK_LIVE_URL"]!
        let api = APIClient(baseURL: URL(string: base)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live share test")
        let link = try await api.createShareLink(projectId: project.id, expiresInDays: 7, password: "hemligt")
        #expect(link.url == "/shared/\(link.token)" && link.hasPassword && link.expiresAt != nil)

        // A client (no login) posts feedback with the password.
        var req = URLRequest(url: URL(string: "\(base)/api/share/\(link.token)/feedback")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"authorName":"Kund","content":"Fin känsla!","password":"hemligt"}"#.utf8)
        let (_, resp) = try await URLSession.shared.data(for: req)
        #expect((resp as? HTTPURLResponse)?.statusCode == 201, "public share routes reachable without login")

        let feedback = try await api.clientFeedback(projectId: project.id)
        #expect(feedback.map(\.content) == ["Fin känsla!"])

        let overview = try await api.analyticsOverview(workspaceId: workspace.id)
        #expect(overview.totalGenerations >= 0)
        _ = try await api.modelUsage(workspaceId: workspace.id)
        _ = try await api.userUsage(workspaceId: workspace.id)
        let page = try await api.activity(workspaceId: workspace.id)
        #expect(page.pagination.page == 1)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveWorld3DTests {
    @Test func plyUploadAndImageToPointCloud() async throws {
        let env = ProcessInfo.processInfo.environment
        let base = env["SPARK_LIVE_URL"]!
        let api = APIClient(baseURL: URL(string: base)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)

        let ply = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).ply")
        try """
        ply
        format ascii 1.0
        element vertex 3
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        end_header
        0 0 0 255 0 0
        1 0 0 0 255 0
        0 1 1 0 0 255
        """.write(to: ply, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: ply) }
        let model = try await api.uploadWorld3D(ply, workspaceId: workspace.id)
        print("TESTFILE", model.url)
        #expect(model.format == "ply" && model.sceneData?.pointCount == 3)
        #expect(model.sceneData?.colors.prefix(3) == [1, 0, 0])
        #expect(try await api.world3dModels(workspaceId: workspace.id).contains { $0.id == model.id && $0.pointCount == 3 })

        let png = try makePNG(width: 120, height: 80)
        defer { try? FileManager.default.removeItem(at: png) }
        let uploaded = try await api.upload(files: [png], workspaceId: workspace.id, projectId: nil)
        print("TESTFILE", uploaded[0].url)
        let jobId = try await api.generateWorld3D(imageURL: base + uploaded[0].url, workspaceId: workspace.id, projectId: nil)
        let cloud = try await api.waitForWorld3D(jobId)
        #expect(cloud.pointCount > 1000 && cloud.positions.count == cloud.pointCount * 3)
        #expect(cloud.extent > 0)
    }
}
