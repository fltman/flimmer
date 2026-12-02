import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

@Suite struct CanvasMediaTests {
    @Test func audioNodeHasTheWebFormat() {
        var track = AudioTrack(id: "t1", url: "/uploads/audio/a.wav", duration: 65.4, waveform: [0.1, 0.8])
        track.originalName = "Musik.mp3"
        let node = CanvasNode.audio(track: track, at: CGPoint(x: 10, y: 20))
        #expect(node.id == "audio-t1" && node.type == .audio)
        #expect(node.frame == CGRect(x: 10, y: 20, width: 280, height: 72))
        #expect(node.audioTrackId == "t1")
        #expect(node.audioTitle == "Musik.mp3")
        #expect(node.audioDurationLabel == "1:05")
        #expect(node.waveform == [0.1, 0.8])
        // Round-trips through the JSON the shared document stores.
        let decoded = try? JSONDecoder().decode(CanvasNode.self, from: JSONEncoder().encode(node))
        #expect(decoded == node)
    }

    @Test func libraryDropMakesAnImageOrAColouredNote() {
        let withImage = CanvasLibraryDrag(entityId: "c1", kind: .character, name: "Anna", imageURL: "/uploads/anna.png")
        let image = CanvasNode.libraryDrop(withImage, at: CGPoint(x: 500, y: 500), imageSize: CGSize(width: 600, height: 300))
        #expect(image.type == .image && image.url == "/uploads/anna.png")
        #expect(image.frame == CGRect(x: 350, y: 425, width: 300, height: 150))
        let noImage = CanvasLibraryDrag(entityId: "l1", kind: .location, name: "Stugan", imageURL: nil)
        let note = CanvasNode.libraryDrop(noImage, at: CGPoint(x: 5, y: 6))
        #expect(note.type == .stickyNote && note.text == "Stugan" && note.color == "green")
        #expect(CanvasNode.libraryDrop(CanvasLibraryDrag(entityId: "p", kind: .prop, name: "Kniv", imageURL: ""), at: .zero).color == "yellow")
        #expect(CanvasLibraryDrag.decode(withImage.encoded()) == withImage)
    }

    @Test func audioFilesAreToldApartFromVideo() {
        #expect(APIClient.isCanvasAudioFile(URL(fileURLWithPath: "/x/Musik.MP3")))
        #expect(APIClient.isCanvasAudioFile(URL(fileURLWithPath: "/x/a.wav")))
        #expect(!APIClient.isCanvasAudioFile(URL(fileURLWithPath: "/x/a.webm")))
        #expect(!APIClient.isCanvasAudioFile(URL(fileURLWithPath: "/x/a.png")))
    }

    @Test func assetAnalyzedIsDecoded() {
        let json = ##"{"type":"asset:analyzed","payload":{"assetId":"a1","imageUrl":"/uploads/x.png","aiDescription":"En katt","aiKeywords":["katt"]},"timestamp":"2026-01-01T00:00:00Z"}"##
        guard case .assetAnalyzed(let url, let description, let keywords)? = EventSocket.decode(Data(json.utf8)) else {
            Issue.record("not decoded")
            return
        }
        #expect(url == "/uploads/x.png" && description == "En katt" && keywords == ["katt"])
        let noKeywords = ##"{"type":"asset:analyzed","payload":{"assetId":"a1","imageUrl":"/u.png","aiDescription":"X"}}"##
        guard case .assetAnalyzed(_, _, let none)? = EventSocket.decode(Data(noKeywords.utf8)) else {
            Issue.record("not decoded")
            return
        }
        #expect(none.isEmpty)
    }

    @Test func setProjectImagePatchesTheProject() async throws {
        let seen = Recorder()
        StubProtocol.setHandler({ request in
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    body.append(buffer, count: n)
                }
                stream.close()
            }
            seen.set("\(request.httpMethod ?? "") \(request.url?.path() ?? "") \(String(decoding: body, as: UTF8.self))")
            return (200, ##"{"data":{"id":"p1"}}"##)
        }, host: "projectimage")
        let api = APIClient(baseURL: URL(string: "http://projectimage")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), session: StubProtocol.session)
        try await api.setProjectImage(projectId: "p1", url: "/uploads/cover.png")
        #expect(seen.value == ##"PATCH /api/projects/p1 {"thumbnailUrl":"\/uploads\/cover.png"}"## ||
                seen.value == ##"PATCH /api/projects/p1 {"thumbnailUrl":"/uploads/cover.png"}"##)
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""
    var value: String { lock.withLock { stored } }
    func set(_ v: String) { lock.withLock { stored = v } }
}
