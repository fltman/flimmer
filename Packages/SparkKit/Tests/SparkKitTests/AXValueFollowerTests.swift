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

    // MARK: The way an assistive app sets it

    /// A field as `FormTextField` builds it (the library's Edit sheet, "Name in the Screenplay"):
    /// a labelled row of a grouped form, the field with its label hidden and a border.
    struct FormRow: View {
        @ObservedObject var box: Box
        let follows: Bool
        var body: some View {
            Form {
                LabeledContent("Namn i manuset") {
                    Group {
                        if follows { TextField("Namn i manuset", text: $box.text).followsAccessibilityValue($box.text) }
                        else { TextField("Namn i manuset", text: $box.text) }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                }
            }
            .formStyle(.grouped)
        }
    }

    static func hostRow(_ box: Box, follows: Bool) throws -> (NSWindow, NSTextField) {
        let host = NSHostingView(rootView: FormRow(box: box, follows: follows))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        // Titled, so that the field can be made first responder (edited) as in a sheet.
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = all(host).compactMap { $0 as? NSTextField }.first { $0.isEditable }
        return (window, try #require(field))
    }

    /// One turn of the main queue: what was queued before it has run (no timer waited for).
    static func oneTurn() async { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } }

    /// What an assistive app talks to is the field's CELL: AppKit answers AXValue and sets it there
    /// (`accessibilitySetValue(_:forAttribute: .value)` comes to `setAccessibilityValue(_:)`).
    static func setAXValue(_ text: String, of field: NSTextField) throws {
        let cell = try #require(field.cell)
        cell.setAccessibilityValue(text)
    }

    @Test func theCellIsTheElementAnAssistiveAppSets() throws {
        let box = Box()
        let (window, field) = try Self.hostRow(box, follows: false)
        defer { window.close() }
        let cell = try #require(field.cell)
        #expect(cell.isAccessibilityElement() && cell.accessibilityRole() == .textField)
        #expect(cell.accessibilityIsAttributeSettable(.value), "AXValue is settable on the cell")
        #expect(!field.isAccessibilityElement(), "the control itself is not an element: an AX client never reaches its setter")
    }

    @Test func withoutTheFollowerAValueSetThroughTheCellNeverReachesTheBinding() async throws {
        let box = Box()
        let (window, field) = try Self.hostRow(box, follows: false)
        defer { window.close() }
        await Self.oneTurn()
        try Self.setAXValue("COBRA", of: field)
        #expect(field.stringValue == "COBRA", "the field shows it")
        try? await Task.sleep(for: .milliseconds(700))
        #expect(box.text == "", "the fault: no field editor, no controlTextDidChange, the binding keeps the old text")
    }

    @Test func withTheFollowerAValueSetThroughTheCellReachesTheBindingAtOnce() async throws {
        let box = Box()
        let (window, field) = try Self.hostRow(box, follows: true)
        defer { window.close() }
        await Self.oneTurn()   // the follower finds its field
        try Self.setAXValue("COBRA", of: field)
        await Self.oneTurn()   // no half-second check waited for: the cell's change is seen at once
        #expect(box.text == "COBRA", "a Save pressed right after the AX set already has it")
        // Cleared through AX: the binding is empty too.
        try Self.setAXValue("", of: field)
        await Self.oneTurn()
        #expect(box.text == "")
        // The app's own text is not undone, and the field shows it.
        box.text = "Otávio"
        try? await Task.sleep(for: .milliseconds(100))
        await Self.oneTurn()
        #expect(box.text == "Otávio")
    }

    /// While the field is edited, AppKit's `-[NSCell stringValue]` brings the cell up to date from
    /// the field editor by calling the cell's own setter. An observer of the cell's `stringValue`
    /// that asks for the new value (`.new`) then reads `stringValue` inside its own change, which
    /// sets it again: endless recursion, and the app crashed on a stack overflow as soon as a
    /// focused field's text was read (the guest in this block's GUI check, the Edit sheet's Name
    /// field, which has the focus). The follower observes the cell without asking for values, and
    /// the binding still follows typing and the end of editing.
    @Test func anEditedFieldWithTheFollowerIsReadWithoutRecursion() async throws {
        let box = Box()
        let (window, field) = try Self.hostRow(box, follows: true)
        defer { window.close() }
        await Self.oneTurn()
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("Otávio", replacementRange: NSRange(location: 0, length: 0))
        // Reads while the field editor is active: each one runs the cell's setter.
        for _ in 0..<3 {
            #expect(field.stringValue == "Otávio")
            #expect(field.cell?.stringValue == "Otávio")
        }
        await Self.oneTurn()
        #expect(box.text == "Otávio", "typing reaches the binding through the field editor, as before")
        #expect(window.makeFirstResponder(nil), "the end of editing")
        await Self.oneTurn()
        #expect(box.text == "Otávio" && field.stringValue == "Otávio")
        // And after editing an AX set still reaches the binding.
        try Self.setAXValue("COBRA", of: field)
        await Self.oneTurn()
        #expect(box.text == "COBRA")
    }

    /// The whole way of the library's Edit sheet: "Name in the Screenplay" set through AX, then
    /// Save, which sends what the field's binding holds (`EditEntitySheet`: `typedScriptName` is
    /// `LibraryEntity.normalizedScriptName(scriptName)`), and the server gets it.
    @Test func saveSendsANameInTheScreenplaySetThroughAX() async throws {
        let box = Box()
        let (window, field) = try Self.hostRow(box, follows: true)
        defer { window.close() }
        await Self.oneTurn()
        try Self.setAXValue(" COBRA ", of: field)
        await Self.oneTurn()
        let server = FakeScriptNameServer()
        StubProtocol.setHandler({ server.handle($0) }, host: "axvalue-scriptname")
        let client = APIClient(baseURL: try #require(URL(string: "http://axvalue-scriptname")),
                               tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let entity = LibraryEntity(id: "c", name: "Otávio \"O Cobra\" Valente")
        let typed = LibraryEntity.normalizedScriptName(box.text)
        #expect(typed != (entity.screenplayName ?? ""), "the sheet sees a change, so Save sends the field")
        let saved = try await client.updateEntity(entity, scriptName: typed)
        #expect(server.written().last?["scriptName"] as? String == "COBRA")
        #expect(saved.scriptName == "COBRA")
    }

    // MARK: The app's fields

    /// Every SwiftUI `TextField` in the app that is bound to a string has the follower in its own
    /// modifier chain (or is built by `FormTextField` / `FormTextArea`, which have it), and so has
    /// every `SecureField` and every `TextField` bound to a number (`value:format:`,
    /// with `.followsAccessibilityValue()`; `FormNumberField` has it for its own).
    nonisolated static func unfollowedTextFields(in text: String, file: String) -> [String] {
        let tokens = SwiftSource(text).tokens.filter(\.isCode)
        func tok(_ k: Int) -> String { k >= 0 && k < tokens.count ? tokens[k].text : "" }
        /// The index of the bracket that closes the one at `open`.
        func closing(_ open: Int) -> Int {
            let pairs = ["(": ")", "{": "}", "[": "]"]
            guard let close = pairs[tok(open)] else { return open }
            var depth = 0, j = open
            while j < tokens.count {
                if tokens[j].text == tok(open) { depth += 1 } else if tokens[j].text == close { depth -= 1; if depth == 0 { return j } }
                j += 1
            }
            return tokens.count - 1
        }
        var found: [String] = []
        for k in tokens.indices where ["TextField", "SecureField"].contains(tok(k)) && tok(k + 1) == "(" && tok(k - 1) != "." {
            let close = closing(k + 1)
            // `text:` (a string) or `value:` (a number) among its own arguments (depth 1).
            var depth = 0, bound = false
            for j in (k + 1)...close {
                if ["(", "[", "{"].contains(tok(j)) { depth += 1 } else if [")", "]", "}"].contains(tok(j)) { depth -= 1 }
                if depth == 1, ["text", "value"].contains(tok(j)), tok(j + 1) == ":" { bound = true }
            }
            guard bound else { continue }
            // Its chain: `.name(…)`, `.name { … }`, `.name`, until the expression ends.
            var j = close + 1, follows = false
            while tok(j) == ".", j + 1 < tokens.count {
                if tok(j + 1) == "followsAccessibilityValue" { follows = true; break }
                j += 2
                while tok(j) == "(" || tok(j) == "{" { j = closing(j) + 1 }
            }
            if !follows { found.append("\(file):\(tokens[k].line)") }
        }
        return found
    }

    @Test @concurrent nonisolated func everyStringTextFieldInTheAppFollowsItsAXValue() async throws {
        var missing: [String] = [], count = 0
        for file in SourceCorpus.files(under: "App/Sources") {
            let text = try SourceCorpus.text(file)
            count += text.components(separatedBy: "followsAccessibilityValue(").count - 1
            missing += Self.unfollowedTextFields(in: text, file: file)
        }
        #expect(missing.isEmpty, "a TextField or SecureField without .followsAccessibilityValue: \(missing)")
        #expect(count > 60, "the reader found the app's fields (\(count))")
    }

    /// The reader sees the app's secure fields and number fields: ten
    /// `SecureField`s (the AI key fields, the change-password sheet, sign-in and the invitation)
    /// and six fields bound to numbers, each with the follower.
    @Test @concurrent nonisolated func theAppsSecureAndNumberFieldsAreRead() async throws {
        var secure = 0, number = 0
        for file in SourceCorpus.files(under: "App/Sources") {
            let tokens = SwiftSource(try SourceCorpus.text(file)).tokens.filter(\.isCode)
            for k in tokens.indices.dropLast(2) where tokens[k + 1].text == "(" && (k == 0 || tokens[k - 1].text != ".") {
                if tokens[k].text == "SecureField" { secure += 1 }
                if tokens[k].text == "TextField" {
                    var depth = 0, j = k + 1
                    repeat {
                        if ["(", "[", "{"].contains(tokens[j].text) { depth += 1 } else if [")", "]", "}"].contains(tokens[j].text) { depth -= 1 }
                        if depth == 1, tokens[j].text == "value", j + 1 < tokens.count, tokens[j + 1].text == ":" { number += 1; break }
                        j += 1
                    } while depth > 0 && j < tokens.count
                }
            }
        }
        #expect(secure >= 10, "SecureFields read: \(secure)")
        #expect(number >= 6, "number fields read: \(number)")
    }

    @Test nonisolated func theReaderFindsAFieldWithoutTheFollowerAndNothingElse() {
        let text = """
        TextField("a", text: $a).followsAccessibilityValue($a)
        TextField("b", text: $b, prompt: Text("b"))
            .labelsHidden()
            .onSubmit { save() }
            .followsAccessibilityValue($b)
        TextField("c", text: Binding(get: { c }, set: { c = $0 }), axis: .vertical)
            .textFieldStyle(.plain)
        TextField("d", value: $d, format: .number)
        FormTextField("e", text: $e)
        // TextField("f", text: $f)
        let g = "TextField(\"g\", text: $g)"
        TextField("h", text: $h).frame(width: 10)
        TextField("i", text: $i).font(.headline).onKeyPress(.tab) { .handled }.followsAccessibilityValue($i)
        SecureField("j", text: $j).followsAccessibilityValue($j)
        SecureField("k", text: $k).textContentType(.password)
        TextField("l", value: $l, format: .number).followsAccessibilityValue()
        SecureField("m", text: Binding(get: { m }, set: { m = $0 }), prompt: Text("m"))
            .followsAccessibilityValue(Binding(get: { m }, set: { m = $0 }))
        """
        #expect(Self.unfollowedTextFields(in: text, file: "x") == ["x:6", "x:8", "x:12", "x:15"])
    }

    /// The two fields where it was seen, and the shared builders: the library's Edit sheet's
    /// "Name in the Screenplay" is a `FormTextField`, whose field follows, and Save sends the
    /// sheet's `scriptName` that the field is bound to; Search Assets' Tag follows `newTag`,
    /// which the Tag button and ⏎ read.
    @Test @concurrent nonisolated func theFieldsWhereItWasSeenFollow() async throws {
        let forms = try SourceCorpus.text("App/Sources/Support/FormFields.swift")
        for builder in ["struct FormTextField: View", "struct FormTextArea: View"] {
            let body = try #require(AppSource.body(of: builder, in: forms))
            #expect(body.contains(".followsAccessibilityValue($text)"), "\(builder) carries the follower for every field it builds")
        }
        let library = try SourceCorpus.text("App/Sources/Library/LibraryViews.swift")
        let sheet = try #require(AppSource.body(of: "struct EditEntitySheet: View", in: library))
        #expect(sheet.contains("FormTextField(L(\"library.field.scriptName\"), text: $scriptName"))
        #expect(sheet.contains("private var typedScriptName: String { LibraryEntity.normalizedScriptName(scriptName) }"))
        #expect(sheet.contains("scriptName: changedScriptName ? typedScriptName : nil"), "Save sends what the field's binding holds")
        let search = try SourceCorpus.text("App/Sources/Creative/SearchSheet.swift")
        let tag = try #require(search.range(of: "TextField(L(\"searchSheet.tag\"), text: $newTag"))
        let end = try #require(search.range(of: ".accessibilityIdentifier(\"search.newTag\")", range: tag.upperBound..<search.endIndex))
        #expect(search[tag.upperBound..<end.lowerBound].contains(".followsAccessibilityValue($newTag)"))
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
