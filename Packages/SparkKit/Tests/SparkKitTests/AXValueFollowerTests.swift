import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// A text field's binding follows a text an assistive app sets as its AXValue
/// (`AXValueFollower`, part 4, P4b: the prompt bar showed the words, its send
/// button stayed off). Off-screen: a SwiftUI `TextField` in a window that is never shown, its
/// NSTextField given a text the way an AX write leaves it (the field shows it, nobody is told).
@Suite @MainActor struct AXValueFollowerTests {
    final class Box: ObservableObject { @Published var text = "" }

    struct Field: View {
        @ObservedObject var box: Box
        let follows: Bool
        var body: some View {
            VStack {
                Group {
                    if follows { TextField("Prompt", text: $box.text, axis: .vertical).followsAccessibilityValue($box.text) }
                    else { TextField("Prompt", text: $box.text, axis: .vertical) }
                }
                .frame(width: 280)
                // Another field below: the follower must find its own.
                TextField("Annan", text: .constant("annan")).frame(width: 280)
            }
            .padding()
        }
    }

    static func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    /// The window (kept alive by the caller), the field's NSTextField and the follower (if any).
    static func host(_ box: Box, follows: Bool) -> (NSWindow, NSTextField, AXValueFollowerView?) {
        let host = NSHostingView(rootView: Field(box: box, follows: follows))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 160)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let fields = all(host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
            .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        let follower = all(host).compactMap { $0 as? AXValueFollowerView }.first
        return (window, fields.first(where: { $0.stringValue != "annan" }) ?? fields[0], follower)
    }

    @Test func theDecisionTakesOnlyTheFieldsOwnChange() {
        var follow = TextFieldFollow("")
        #expect(follow.adopt(shown: "", bound: "") == nil)
        #expect(follow.adopt(shown: "en katt", bound: "") == "en katt", "set through AX: the field shows it, the binding does not")
        #expect(follow.adopt(shown: "en katt", bound: "en katt") == nil)
        // The app puts a text in the binding; the field shows it a moment later: nothing undone.
        #expect(follow.adopt(shown: "en katt", bound: "en hund") == nil, "the field did not change: the binding's new text stays")
        #expect(follow.adopt(shown: "en hund", bound: "en hund") == nil)
        // Typing: the binding follows the editor itself, the field shows the same.
        #expect(follow.adopt(shown: "en hunds", bound: "en hunds") == nil)
        #expect(follow.adopt(shown: "", bound: "en hunds") == "", "emptied through AX")
    }

    /// The waits below are awaits on the main actor, not nested `RunLoop.main.run(until:)`
    /// spins, which hold the main queue (and every other @MainActor test) for their length.
    @Test func withoutTheFollowerAnAXSetTextDoesNotReachTheBinding() async {
        let box = Box()
        let (window, field, follower) = Self.host(box, follows: false)
        defer { window.close() }
        #expect(follower == nil)
        field.stringValue = "en katt på en kaj"
        try? await Task.sleep(for: .milliseconds(200))
        #expect(box.text == "", "the fault the follower is for: the field shows the text, the binding has none")
    }

    @Test func withTheFollowerTheBindingTakesIt() async throws {
        let box = Box()
        let (window, field, follower) = Self.host(box, follows: true)
        defer { window.close() }
        let view = try #require(follower)
        #expect(AXValueFollowerView.field(under: view) === field, "its own field, not the other one")
        // It has found its field by itself once the window has it (as the timer would, at once).
        try? await Task.sleep(for: .milliseconds(100))
        #expect(view.check() == nil, "nothing changed yet")
        field.stringValue = "en katt på en kaj"
        try? await Task.sleep(for: .milliseconds(100))
        view.check()
        #expect(box.text == "en katt på en kaj")
        // A text the app puts in the binding is not undone by the field's old one.
        box.text = "en hund"
        #expect(view.check() == nil)
        #expect(box.text == "en hund")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(view.check() == nil && box.text == "en hund")
        // Emptied through AX: the binding is empty too.
        field.stringValue = ""
        view.check()
        #expect(box.text == "")
    }

    @Test func itIsNeverInTheWay() throws {
        let box = Box()
        let (window, _, follower) = Self.host(box, follows: true)
        defer { window.close() }
        let view = try #require(follower)
        #expect(view.hitTest(NSPoint(x: 5, y: 5)) == nil, "no clicks")
        #expect(!view.isAccessibilityElement(), "no element of its own")
        #expect(AXValueFollowerView.interval <= 0.5)
    }

    /// The prompt bar's field has it, bound to the prompt that the send button reads.
    @Test @concurrent nonisolated func thePromptBarsFieldFollowsItsAXValue() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bar = try String(contentsOf: repo.appendingPathComponent("App/Sources/Generation/PromptBar.swift"), encoding: .utf8)
        let start = try #require(bar.range(of: "text: $model.prompt, axis: .vertical)"))
        let end = try #require(bar.range(of: ".onKeyPress(.upArrow)", range: start.upperBound..<bar.endIndex))
        #expect(bar[start.upperBound..<end.lowerBound].contains(".followsAccessibilityValue($model.prompt)"))
        let model = try String(contentsOf: repo.appendingPathComponent("App/Sources/Generation/PromptBarModel.swift"), encoding: .utf8)
        #expect(model.contains("var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }"))
        #expect(model.contains("hasPrompt && !isBlocked"), "send reads the prompt the field's binding writes")
    }
}
