import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct QuietCommitTests {
    // 30
    @Test func enSerieTryckPåSammaSakBlirEnÄndring() {
        var commits: [(String, Int, Int)] = []
        let quiet = QuietCommit<String, Int>(delay: .milliseconds(600)) { key, first, last in commits.append((key, first, last)) }
        quiet.push("grupp-1", before: 1, after: 2)
        quiet.push("grupp-1", before: 2, after: 3)
        quiet.push("grupp-1", before: 3, after: 4)
        #expect(commits.isEmpty, "inget skickas medan tangenten trycks")
        quiet.push("grupp-2", before: 7, after: 8)            // en annan sak: den förra serien går först
        #expect(commits.count == 1 && commits[0] == ("grupp-1", 1, 4))
        quiet.flush()
        #expect(commits.count == 2 && commits[1] == ("grupp-2", 7, 8))
    }

    // 31
    @Test @concurrent nonisolated func flerKlippOchTangentserierGårGenomEttSteg() async throws {
        let ts = try AppSource.read("App/Sources/Timeline/TimelineScreen.swift")
        let split = try #require(AppSource.body(of: "private func splitAtPlayhead", in: ts))
        #expect(!split.contains("forEach"), "⌘B på tre klipp är ett steg: Dela 3 ljudklipp")
        #expect(ts.contains("L(\"timeline.undo.splitAudio\", count:"))
        let step = try #require(AppSource.body(of: "private func stepTake", in: ts))
        #expect(step.contains("takeRun.push("), "fem ⌥↓ i följd är ett steg")
        let continuity = try AppSource.read("App/Sources/ScreenplayTools/ContinuityPane.swift")
        #expect(!continuity.contains("value: Binding(get: { l.quantity ?? 1 }"), "stegaren räknar från det den visar")
    }
}
