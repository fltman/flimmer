import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

/// A failed upload is said in full, per file, until dismissed or until the next upload starts;
/// and the files of one drop do not land on top of each other.
@Suite struct UploadFailuresTests {
    private let unreadable = "Filen kunde inte läsas som film: den är tom, avbruten eller ingen filmfil. Exportera eller kopiera den igen från källan och lägg till den igen."
    private let soundOnly = "Filen har ljud men ingen bild och är därför ingen film. Lägg till den som ljud i stället, eller exportera den igen med bilden."

    @Test(.swedish) func oneRefusedFileSaysItsWholeTextWithTheFilesName() {
        var list = UploadFailureList()
        #expect(list.isEmpty && list.oneLine == nil && list.spoken.isEmpty)
        list.add(fileName: "truncated.mp4", unreadable)
        #expect(list.headline == "Uppladdningen misslyckades")
        #expect(list.text == "truncated.mp4: \(unreadable)")
        #expect(list.text.count > 120, "nothing is cut off")
        #expect(list.spoken == "Uppladdningen misslyckades. truncated.mp4: \(unreadable)")
        // What the agent API answered before, word for word.
        #expect(list.oneLine == "Uppladdningen misslyckades: \(unreadable)")
    }

    @Test(.swedish) func severalRefusedFilesInOneDropAreListedTogetherEachWithItsName() {
        var list = UploadFailureList()
        list.add(fileName: "truncated.mp4", unreadable)
        list.add(fileName: "audio-only.mp4", soundOnly)
        list.add(fileName: "notes.txt", "Filtypen stöds inte.")
        #expect(list.items.map(\.fileName) == ["truncated.mp4", "audio-only.mp4", "notes.txt"])
        #expect(list.headline == "3 filer kunde inte läggas till")
        #expect(list.text.components(separatedBy: "\n") == ["truncated.mp4: \(unreadable)", "audio-only.mp4: \(soundOnly)", "notes.txt: Filtypen stöds inte."])
        #expect(list.oneLine?.contains("truncated.mp4: ") == true && list.oneLine?.contains("audio-only.mp4: ") == true)
        #expect(Set(list.items.map(\.id)).count == 3)
    }

    @Test func itIsClearedWhenDismissedAndWhenTheNextUploadStarts() {
        var list = UploadFailureList()
        list.add(fileName: "a.mp4", unreadable)
        list.dismiss()
        #expect(list.isEmpty)
        list.add(fileName: "a.mp4", unreadable)
        list.begin()
        #expect(list.isEmpty && list.oneLine == nil)
        // A failure that is not about a file has no name in front.
        list.add(fileName: nil, "Projektbilden kunde inte ändras: servern svarar inte.")
        #expect(list.text == "Projektbilden kunde inte ändras: servern svarar inte.")
    }

    /// The window's subtitle carries progress only: the failure text is nowhere in it, so it
    /// cannot stay there, cut off, through a change of mode. Read from the source, since the
    /// session and the view are in the app target.
    @Test func theFailureIsNotPutInTheSubtitle() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let session = try String(contentsOf: root.appendingPathComponent("App/Sources/Projects/ProjectSession.swift"), encoding: .utf8)
        for line in session.components(separatedBy: "\n") where line.contains("uploadStatus =") {
            #expect(!line.contains("misslyckades") && !line.contains("kunde inte") && !line.contains("stöds inte") && !line.contains("UserFacingError"), "\(line.trimmingCharacters(in: .whitespaces))")
        }
        #expect(session.contains("uploadFailures.begin()"))
        let notice = try String(contentsOf: root.appendingPathComponent("App/Sources/Projects/UploadFailureNotice.swift"), encoding: .utf8)
        // The lines are `NoticeLines` (SparkKit): in full, selectable, scrolling inside a bounded height.
        let lines = try String(contentsOf: root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Projects/NoticeArea.swift"), encoding: .utf8)
        #expect(notice.contains("NoticeLines(failures.items.map(\\.line))") && lines.contains(".textSelection(.enabled)") && !lines.contains("lineLimit"))
        #expect(notice.contains("dismissUploadFailures()") && notice.contains("AccessibilityNotification.Announcement"))
        #expect(!notice.contains("lineLimit"), "the text is never cut off")
        let screen = try String(contentsOf: root.appendingPathComponent("App/Sources/Projects/ProjectScreen.swift"), encoding: .utf8)
        #expect(screen.contains("UploadFailureNotice(session: session)"))
    }

    @Test func theFilesOfOneDropDoNotCoverEachOther() {
        var cursor = CanvasDropCursor(at: CGPoint(x: 80, y: 80))
        // Two pictures and a 3D model in a row, then two sounds under the row.
        func rect(_ origin: CGPoint, _ width: Double, _ height: Double) -> CGRect { CGRect(x: origin.x, y: origin.y, width: width, height: height) }
        var rects: [CGRect] = []
        rects.append(rect(cursor.nextInRow(width: 300, height: 200), 300, 200))
        rects.append(rect(cursor.nextInRow(width: 300, height: 533), 300, 533))
        rects.append(rect(cursor.nextInRow(width: 300, height: 300), 300, 300))
        rects.append(rect(cursor.nextInStack(height: 72), 280, 72))
        rects.append(rect(cursor.nextInStack(height: 72), 280, 72))
        #expect(rects[0].origin == CGPoint(x: 80, y: 80), "the first lands on the drop point")
        let xs: [CGFloat] = [80, 400, 720, 80, 80]
        #expect(rects.map(\.minX) == xs)
        let ys: [CGFloat] = [80, 80, 80, 633, 723]
        #expect(rects.map(\.minY) == ys)
        for (i, a) in rects.enumerated() { for b in rects[(i + 1)...] { #expect(!a.intersects(b), "\(a) \(b)") } }

        // Sound alone starts at the drop point, as before.
        var sound = CanvasDropCursor(at: CGPoint(x: 10, y: 20))
        #expect(sound.nextInStack(height: 72) == CGPoint(x: 10, y: 20))
        #expect(sound.nextInStack(height: 72) == CGPoint(x: 10, y: 110))
    }

    /// `debug.dropFiles` without a point: a free spot, so several calls never stack their files.
    @Test func aDropWithoutAPointLandsOnAFreeSpot() throws {
        let origin = CGPoint(x: 80, y: 80)
        func free(_ occupied: [CGRect]) -> CGPoint { CanvasDropCursor.freeOrigin(near: origin, occupied: occupied) }
        // An empty canvas: the point itself.
        #expect(free([]) == origin)
        // Three calls in a row, each dropping two pictures and a sound: none covers another.
        var canvas: [CGRect] = []
        var origins: [CGPoint] = []
        for _ in 0..<3 {
            let at = free(canvas)
            origins.append(at)
            var cursor = CanvasDropCursor(at: at)
            var dropped: [CGRect] = []
            for size in [CGSize(width: 300, height: 200), CGSize(width: 300, height: 533)] {
                dropped.append(CGRect(origin: cursor.nextInRow(width: size.width, height: size.height), size: size))
            }
            dropped.append(CGRect(origin: cursor.nextInStack(height: 72), size: CGSize(width: 280, height: 72)))
            for new in dropped { for old in canvas { #expect(!new.intersects(old), "\(new) covers \(old)") } }
            canvas += dropped
        }
        let ys: [CGFloat] = [80, 725, 1370]   // each below the lowest thing of the one before, a gap under it
        #expect(origins.map(\.y) == ys)
        #expect(origins.allSatisfy { $0.x == 80 })
        // What is wholly to the left is not in the way; what is far below leaves the spot alone;
        // something that reaches into the band from above or from the right moves the drop under it.
        #expect(free([CGRect(x: -500, y: 0, width: 400, height: 900)]) == origin)
        #expect(free([CGRect(x: 80, y: 2000, width: 300, height: 200)]) == origin)
        #expect(free([CGRect(x: 2000, y: 100, width: 300, height: 200)]) == CGPoint(x: 80, y: 320))
        #expect(free([CGRect(x: 0, y: -100, width: 300, height: 150)]) == origin, "it ends more than a gap above the spot")
        #expect(free([CGRect(x: 0, y: -100, width: 300, height: 175)]) == CGPoint(x: 80, y: 95), "closer than a gap: under it")
        // A gap too low for the drop is skipped: the drop goes under both.
        #expect(free([CGRect(x: 80, y: 80, width: 300, height: 100), CGRect(x: 80, y: 400, width: 300, height: 100)]) == CGPoint(x: 80, y: 520))
        // Degenerate frames are nothing.
        #expect(free([CGRect(x: 80, y: 80, width: 0, height: 100)]) == origin)

        // The operation uses it, takes a point, and says where the files went.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let agent = try String(contentsOf: root.appendingPathComponent("App/Sources/Agent/AgentController.swift"), encoding: .utf8)
        #expect(agent.contains("CanvasDropCursor.freeOrigin(near: Self.debugDropOrigin"))
        #expect(!agent.contains("uploadFiles(files, at: CGPoint(x: 80, y: 80)"), "no call drops at a fixed corner")
        #expect(agent.contains(#"AgentParam("x", .number"#) && agent.contains(#""at": .object(["x": .number(point.x), "y": .number(point.y)])"#))
    }
}
