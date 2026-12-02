import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// The notice area above a project, laid out off-screen at a fixed window size (an
/// `NSHostingView` that is never put in a window): the refusal notice was at y −1425 and pushed
/// the window's content out of the window, and nobody could see it.
///
/// The app target has no unit tests, so this hosts the smallest view with the REAL container
/// (`noticeArea`, `NoticeLines`: the code the project screen uses) around a stand-in for the
/// notice's chrome and for the project's content, not `ProjectScreen` itself.
@MainActor
@Suite struct NoticeAreaLayoutTests {
    final class Frames { var notice = CGRect.null; var content = CGRect.null }

    static let longRefusal = [
        "truncated.mp4: Filen kunde inte läsas som film: den är tom, avbruten eller ingen filmfil. Exportera eller kopiera den igen från källan och försök en gång till. Om filen kommer från en kamera, kontrollera att kopieringen blev klar innan kortet togs ut.",
        "tone-with-a-very-long-file-name-from-a-field-recorder-2026-11-16-take-17.mp3: Ljudet kunde inte laddas upp: servern svarade inte i tid. Kontrollera anslutningen och försök igen; filen ligger kvar där den låg och inget har ändrats i projektet.",
    ]

    struct Screen: View {
        let lines: [String]
        let frames: Frames
        /// The fault as it was: every line in full with no bound (for the test of the test).
        var unbounded = false

        var body: some View {
            let content = Color.clear
                .frame(minWidth: 200, minHeight: 300)
                .background(GeometryReader { proxy in
                    let _ = frames.content = proxy.frame(in: .global)
                    Color.clear
                })
            if unbounded {
                // The container as it was before `noticeArea`.
                content
                    .frame(minHeight: lines.isEmpty ? nil : 0, maxHeight: .infinity, alignment: .top)
                    .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { notice } }
            } else {
                content.noticeArea(active: !lines.isEmpty) { notice }
            }
        }

        @ViewBuilder var notice: some View {
            if !lines.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(lines.count) filer kunde inte läggas till").lineLimit(2)
                        if unbounded {
                            ForEach(lines, id: \.self) {
                                Text($0).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        } else {
                            NoticeLines(lines)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Stäng") {}
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GeometryReader { proxy in
                    let _ = frames.notice = proxy.frame(in: .global)
                    Color.clear
                })
            }
        }
    }

    /// Lays the screen out at `size` and returns the frames and the smallest height the
    /// hosting view asks its window for.
    func layout(_ lines: [String], size: CGSize, unbounded: Bool = false) -> (Frames, minHeight: CGFloat) {
        let frames = Frames()
        let host = NSHostingView(rootView: Screen(lines: lines, frames: frames, unbounded: unbounded))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        return (frames, host.fittingSize.height)
    }

    @Test func aLongTwoFileRefusalStaysInsideTheWindow() {
        let size = CGSize(width: 1100, height: 700)
        let (frames, minHeight) = layout(Self.longRefusal, size: size)
        let bounds = CGRect(origin: .zero, size: size)
        #expect(!frames.notice.isNull)
        #expect(bounds.contains(frames.notice), "the notice is outside the window: \(frames.notice)")
        #expect(frames.notice.height > 20)
        #expect(frames.notice.height <= NoticeAreaMetrics.maxHeight)
        #expect(frames.content.height > 0)
        #expect(bounds.contains(frames.content), "the content is outside the window: \(frames.content)")
        #expect(abs(frames.notice.height + frames.content.height - size.height) < 1)
        // What put the window's content above the window: the smallest size asked for.
        #expect(minHeight <= 300 + NoticeAreaMetrics.maxHeight, "the smallest height is \(minHeight)")
    }

    @Test func manyFilesScrollInsideTheNotice() {
        let many = (1...40).map { "fil-\($0).mov: \(Self.longRefusal[0])" }
        for size in [CGSize(width: 1100, height: 700), CGSize(width: 520, height: 420)] {
            let (frames, minHeight) = layout(many, size: size)
            let bounds = CGRect(origin: .zero, size: size)
            #expect(bounds.contains(frames.notice), "\(size): \(frames.notice)")
            #expect(frames.notice.height <= NoticeAreaMetrics.maxHeight)
            #expect(frames.content.height > 0)
            #expect(minHeight <= 300 + NoticeAreaMetrics.maxHeight)
        }
    }

    @Test func noNoticeLeavesTheContentTheWholeWindow() {
        let size = CGSize(width: 1100, height: 700)
        let (frames, _) = layout([], size: size)
        #expect(frames.notice.isNull)
        #expect(frames.content.size == size)
    }

    /// Asks its one subview what it needs for a series of proposals, as a window does when it
    /// works out its smallest size, and records the heights.
    struct Probe: Layout {
        static let proposals: [ProposedViewSize] = [
            .zero, .unspecified, .infinity,
            ProposedViewSize(width: 0, height: nil), ProposedViewSize(width: 1, height: nil),
            ProposedViewSize(width: 40, height: nil), ProposedViewSize(width: 120, height: 10_000),
            ProposedViewSize(width: 1100, height: nil),
        ]
        let record: ([CGFloat]) -> Void
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            record(Self.proposals.map { subviews[0].sizeThatFits($0).height })
            return subviews[0].sizeThatFits(proposal)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    func heights(unbounded: Bool) -> [CGFloat] {
        final class Box { var heights: [CGFloat] = [] }
        let box = Box()
        let screen = Screen(lines: Self.longRefusal, frames: Frames(), unbounded: unbounded)
        let host = NSHostingView(rootView: Probe(record: { box.heights = $0 }) {
            if unbounded { VStack(spacing: 0) { screen.notice } } else { NoticeStack { screen.notice } }
        })
        host.frame = CGRect(x: 0, y: 0, width: 1100, height: 700)
        host.layoutSubtreeIfNeeded()
        return box.heights
    }

    /// The rule itself: whatever size is proposed (none, zero, one point wide), the notice
    /// area asks for no more than its limit.
    @Test func theNoticeAreaIsBoundedForEveryProposal() {
        let heights = heights(unbounded: false)
        #expect(heights.count == Probe.proposals.count)
        #expect(heights.allSatisfy { $0 <= NoticeAreaMetrics.maxHeight }, "\(heights)")
    }

    /// The test would have caught the fault: the notice as it was (every line in full, in a
    /// plain stack) asks for thousands of points when it is proposed a narrow width.
    @Test func theUnboundedNoticeIsWhatTheTestCatches() {
        let heights = heights(unbounded: true)
        #expect((heights.max() ?? 0) > 900, "\(heights)")
    }
}

/// A close cross takes a pointer click: at least 24×24 pt (it was 9×9, and a click at its
/// centre did not land).
@MainActor
@Suite struct NoticeCloseButtonTests {
    @Test func theCloseButtonIsAtLeast24PointsEachWayAtEveryControlSize() {
        #expect(NoticeAreaMetrics.minimumHitSide >= 24)
        for size in [ControlSize.mini, .small, .regular, .large] {
            let host = NSHostingView(rootView: NoticeCloseButton(help: "Stäng meddelandet", identifier: "test.dismiss") {}.controlSize(size))
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize
            #expect(fitting.width >= 24 && fitting.height >= 24, "\(size): \(fitting)")
        }
        // Inside a notice's row that asks for small controls, as the upload notice does.
        let row = NSHostingView(rootView: HStack { Text("Rad"); NoticeCloseButton(help: "x", identifier: "test.dismiss") {} }.controlSize(.small))
        row.layoutSubtreeIfNeeded()
        #expect(row.fittingSize.height >= 24)
    }

    /// Every close cross of the notices above a project, and the small buttons of the new
    /// sheets, by the source (the app target has no unit tests): the shared button, never a
    /// borderless icon at the small control size; and each has an identifier.
    @Test @concurrent nonisolated func theNoticesUseTheSharedCloseButtonAndEveryControlHasAnIdentifier() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let upload = source("Projects/UploadFailureNotice.swift"), let edits = source("ProductionTools/UnreturnedEdits.swift"), let app = source("SparkApp.swift"),
              let trash = source("Shots/ProjectTrashSheet.swift"), let shots = source("Shots/ShotBoardView.swift"), let tool = source("Support/ToolSheet.swift") else { return }
        for (text, id) in [(upload, "project.uploadFailures.dismiss"), (edits, "unreturnedEdit.hide"), (app, "root.serverVersion.dismiss")] {
            #expect(text.contains("NoticeCloseButton(") && text.contains("identifier: \"\(id)\""), "\(id)")
            #expect(!text.contains("systemImage: \"xmark\""), "\(id): no icon-only borderless cross is left")
        }
        #expect(trash.contains(#".accessibilityIdentifier("projectTrash.restore.\(Self.identifier(item))")"#) && trash.contains(#".accessibilityIdentifier("projectTrash.row.\(Self.identifier(item))")"#))
        #expect(shots.contains(#".accessibilityIdentifier("structureDelete.confirm")"#) && shots.contains(#".accessibilityIdentifier("structureDelete.cancel")"#))
        for id in ["toolSheet.done", "toolSheet.cancel", "toolSheet.confirm"] { #expect(tool.contains("\"\(id)\""), "\(id)") }
    }
}
