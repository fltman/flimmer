import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// A `SecureField`'s binding follows a text an assistive app sets as its AXValue, as a string
/// `TextField`'s does (the sibling apps' tests saw the fault too), and so does a
/// field bound to a number (`TextField(value:format:)`), without its format being changed.
/// Every text here is made up ("test-secret-123"); no test prints one or compares one inside
/// `#expect` (a failing expectation prints its operands): only a Bool is expected.
@Suite @MainActor struct AXValueFollowerSecureTests {
    static let secret = "test-secret-123"
    static let otherSecret = "test-secret-456"

    final class Box: ObservableObject { @Published var text = "" }

    enum Shape { case plain, follows, followsWithItsOwnAccessibilityValue }

    /// A secure field as the app builds them: a labelled row of a grouped form, label hidden, a
    /// border; `followsWithItsOwnAccessibilityValue` like the AI key rows (ModeSettingsPane), which
    /// tell VoiceOver whether a key is typed instead of the field's own value.
    struct SecureRow: View {
        @ObservedObject var box: Box
        let shape: Shape
        var body: some View {
            Form {
                LabeledContent("Lösenord") {
                    Group {
                        switch shape {
                        case .plain: SecureField("Lösenord", text: $box.text)
                        case .follows: SecureField("Lösenord", text: $box.text).followsAccessibilityValue($box.text)
                        case .followsWithItsOwnAccessibilityValue:
                            SecureField("Nyckel", text: $box.text)
                                .followsAccessibilityValue($box.text)
                                .textContentType(.none)
                                .accessibilityValue(box.text.isEmpty ? "ingen nyckel" : "nyckel inskriven")
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                }
            }
            .formStyle(.grouped)
        }
    }

    static func host<V: View>(_ view: V, height: CGFloat = 120) throws -> (NSWindow, [NSTextField]) {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 420, height: height)
        // Titled, so that a field can be made first responder (edited) as in a sheet.
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let fields = AXValueFollowerTests.all(host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
            .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        try #require(!fields.isEmpty)
        return (window, fields)
    }

    static func hostSecure(_ box: Box, _ shape: Shape) throws -> (NSWindow, NSTextField) {
        let (window, fields) = try host(SecureRow(box: box, shape: shape))
        return (window, fields[0])
    }

    static func oneTurn() async { await AXValueFollowerTests.oneTurn() }

    // MARK: The fault, and what is different about a secure field

    @Test func aSecureFieldsCellIsTheElementAndNeverAnswersWithTheText() async throws {
        let box = Box()
        let (window, field) = try Self.hostSecure(box, .plain)
        defer { window.close() }
        #expect(field is NSSecureTextField, "SwiftUI's SecureField is an NSSecureTextField")
        let cell = try #require(field.cell)
        #expect(cell is NSSecureTextFieldCell)
        #expect(cell.isAccessibilityElement() && cell.accessibilityRole() == .textField)
        #expect(cell.accessibilitySubrole() == .secureTextField)
        #expect(cell.accessibilityIsAttributeSettable(.value), "AXValue is settable on the cell, as on a TextField's")
        #expect(!field.isAccessibilityElement(), "the control itself is not an element: an AX client never reaches its setter")
        try AXValueFollowerTests.setAXValue(Self.secret, of: field)
        let shows = field.stringValue == Self.secret
        let answers = (cell.accessibilityValue() as? String) == Self.secret
        #expect(shows, "the field has the text in the process")
        #expect(!answers, "its AXValue is never the text (bullets): the follower reads the field, never accessibility")
    }

    @Test func withoutTheFollowerASecureFieldsAXValueNeverReachesTheBinding() async throws {
        let box = Box()
        let (window, field) = try Self.hostSecure(box, .plain)
        defer { window.close() }
        await Self.oneTurn()
        try AXValueFollowerTests.setAXValue(Self.secret, of: field)
        let shows = field.stringValue == Self.secret
        #expect(shows, "the field shows it (as bullets)")
        try? await Task.sleep(for: .milliseconds(700))
        #expect(box.text.isEmpty, "the fault: no field editor, no controlTextDidChange, the binding keeps the old text")
    }

    @Test(arguments: [Shape.follows, .followsWithItsOwnAccessibilityValue])
    func withTheFollowerASecureFieldsAXValueReachesTheBindingAtOnce(_ shape: Shape) async throws {
        let box = Box()
        let (window, field) = try Self.hostSecure(box, shape)
        defer { window.close() }
        await Self.oneTurn()   // the follower finds its field
        try AXValueFollowerTests.setAXValue(Self.secret, of: field)
        await Self.oneTurn()   // no half-second check waited for
        let taken = box.text == Self.secret
        #expect(taken, "a Change or Save pressed right after the AX set already has it")
        try AXValueFollowerTests.setAXValue(Self.otherSecret, of: field)
        await Self.oneTurn()
        let takenAgain = box.text == Self.otherSecret
        #expect(takenAgain, "a second AX set too (the fingerprint tells the change)")
        // Cleared through AX: the binding is empty too.
        try AXValueFollowerTests.setAXValue("", of: field)
        await Self.oneTurn()
        #expect(box.text.isEmpty)
        // The app's own text (a sheet that empties its field) is not undone.
        box.text = Self.secret
        try? await Task.sleep(for: .milliseconds(100))
        await Self.oneTurn()
        box.text = ""
        try? await Task.sleep(for: .milliseconds(700))
        await Self.oneTurn()
        #expect(box.text.isEmpty && field.stringValue.isEmpty, "the app emptied it, and nothing brought the old text back")
    }

    /// While a secure field is edited its field editor is an `NSSecureTextView`, and AppKit's
    /// `-[NSCell stringValue]` brings the cell up to date from it by its own setter, as for a
    /// TextField: the follower observes the cell without values, so reading a focused secure
    /// field does not recurse (the crash a GUI check found on a TextField).
    @Test func aFocusedSecureFieldWithTheFollowerIsReadWithoutRecursion() async throws {
        let box = Box()
        let (window, field) = try Self.hostSecure(box, .follows)
        defer { window.close() }
        await Self.oneTurn()
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(NSStringFromClass(type(of: editor)) == "NSSecureTextView", "the secure field editor (a private class)")
        editor.insertText(Self.secret, replacementRange: NSRange(location: 0, length: 0))
        for _ in 0..<3 {
            let control = field.stringValue == Self.secret
            let cell = field.cell?.stringValue == Self.secret
            #expect(control && cell)
        }
        await Self.oneTurn()
        let typed = box.text == Self.secret
        #expect(typed, "typing reaches the binding through the field editor, as before")
        // An AX set while it is edited goes to the field editor, which tells the binding itself.
        try AXValueFollowerTests.setAXValue(Self.otherSecret, of: field)
        await Self.oneTurn()
        let whileEdited = box.text == Self.otherSecret
        #expect(whileEdited)
        #expect(window.makeFirstResponder(nil), "the end of editing")
        await Self.oneTurn()
        let ended = box.text == Self.otherSecret && field.stringValue == Self.otherSecret
        #expect(ended)
        // And after editing an AX set still reaches the binding.
        try AXValueFollowerTests.setAXValue(Self.secret, of: field)
        await Self.oneTurn()
        let after = box.text == Self.secret
        #expect(after)
    }

    // MARK: No copy of the text

    @Test func theDecisionForASecureFieldKeepsOnlyAFingerprint() {
        var follow = TextFieldFollow("", secure: true)
        #expect(follow.secure && follow.lastSeen == nil)
        let taken = follow.adopt(shown: Self.secret, bound: "") == Self.secret
        #expect(taken, "set through AX: the field shows it, the binding does not")
        #expect(follow.lastSeen == nil, "nothing of the text is kept")
        #expect(follow.adopt(shown: Self.secret, bound: Self.secret) == nil)
        #expect(follow.adopt(shown: Self.secret, bound: "") == nil, "no change of the field's own: the binding's new text stays")
        let second = follow.adopt(shown: Self.otherSecret, bound: "") == Self.otherSecret
        #expect(second)
        #expect(follow.adopt(shown: "", bound: Self.otherSecret) == "", "emptied through AX")
        // Two follows of the same text agree, so a fingerprint tells "no change" from "change".
        #expect(TextFieldFollow(Self.secret, secure: true) == TextFieldFollow(Self.secret, secure: true))
        #expect(TextFieldFollow(Self.secret, secure: true) != TextFieldFollow(Self.otherSecret, secure: true))
        // A plain field's follow is as before.
        #expect(TextFieldFollow("en katt").lastSeen == "en katt")
    }

    /// Every String the follower beside a secure field holds in what is its own (its stored
    /// properties, deeply; not into AppKit objects it only points at: the field itself, and its
    /// SwiftUI coordinator, hold the text as they must): none is the text.
    static func strings(in value: Any, depth: Int = 0) -> [String] {
        if let text = value as? String { return [text] }
        guard depth < 8, depth == 0 || !(value is NSObject) else { return [] }
        return Mirror(reflecting: value).children.flatMap { strings(in: $0.value, depth: depth + 1) }
    }

    @Test func theFollowerBesideASecureFieldHoldsNoCopyOfTheText() async throws {
        let box = Box()
        let (window, field) = try Self.hostSecure(box, .follows)
        defer { window.close() }
        await Self.oneTurn()
        try AXValueFollowerTests.setAXValue(Self.secret, of: field)
        await Self.oneTurn()
        let taken = box.text == Self.secret
        #expect(taken)
        let follower = try #require(AXValueFollowerTests.all(window.contentView ?? NSView()).compactMap { $0 as? AXValueFollowerView }.first)
        let follow = try #require(Mirror(reflecting: follower).children.first { $0.label == "follow" }?.value as? TextFieldFollow)
        #expect(follow.secure && follow.lastSeen == nil, "it found that its field is secure by itself")
        let holds = Self.strings(in: follower).contains { $0.contains(Self.secret) }
        #expect(!holds, "no String in the follower is the secure text")
        #expect(follower.check() == nil, "nothing more to take")
    }

    // MARK: The change-password sheet's way

    /// `ChangePasswordSheet` (App/Sources/Settings/AppSettingsView.swift): three secure fields,
    /// Change enabled only when the current password is there and the new one passes the rules
    /// with its repetition, and Change sends what the bindings hold.
    struct PasswordSheet: View {
        @ObservedObject var current: Box
        @ObservedObject var new: Box
        @ObservedObject var confirmation: Box
        var body: some View {
            Form {
                LabeledContent("Nuvarande") {
                    SecureField("Nuvarande", text: $current.text).followsAccessibilityValue($current.text).labelsHidden().textFieldStyle(.roundedBorder)
                }
                LabeledContent("Nytt") {
                    SecureField("Nytt", text: $new.text).followsAccessibilityValue($new.text).labelsHidden().textFieldStyle(.roundedBorder)
                }
                LabeledContent("Igen") {
                    SecureField("Igen", text: $confirmation.text).followsAccessibilityValue($confirmation.text).labelsHidden().textFieldStyle(.roundedBorder)
                }
            }
            .formStyle(.grouped)
        }
    }

    /// A server for `PUT /api/auth/password` that keeps only whether the texts it got were the
    /// expected made-up ones, never the texts.
    final class FakePasswordServer: @unchecked Sendable {
        let lock = NSLock()
        let expectedCurrent: String, expectedNew: String
        private var answers: [(current: Bool, new: Bool)] = []
        init(current: String, new: String) { expectedCurrent = current; expectedNew = new }
        func got() -> [(current: Bool, new: Bool)] { lock.withLock { answers } }
        func handle(_ r: URLRequest) -> (Int, String) {
            lock.lock(); defer { lock.unlock() }
            guard r.httpMethod == "PUT", r.url?.path == "/api/auth/password" else { return (404, #"{"error":"not here"}"#) }
            let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            answers.append((body["currentPassword"] as? String == expectedCurrent, body["newPassword"] as? String == expectedNew))
            return (200, #"{"data":{"ok":true}}"#)
        }
    }

    @Test func changePasswordSendsTheTextsSetThroughAX() async throws {
        let current = Box(), new = Box(), confirmation = Box()
        let (window, fields) = try Self.host(PasswordSheet(current: current, new: new, confirmation: confirmation), height: 200)
        defer { window.close() }
        try #require(fields.count == 3)
        await Self.oneTurn()
        try AXValueFollowerTests.setAXValue(Self.otherSecret, of: fields[0])
        try AXValueFollowerTests.setAXValue(Self.secret, of: fields[1])
        try AXValueFollowerTests.setAXValue(Self.secret, of: fields[2])
        await Self.oneTurn()
        // The sheet's own condition for Change (`isDisabled:` in ChangePasswordSheet).
        let disabled = current.text.isEmpty || AccountRules.passwordProblem(new.text, confirmation: confirmation.text) != nil
        #expect(!disabled, "Change is enabled by the AX sets alone")
        let server = FakePasswordServer(current: Self.otherSecret, new: Self.secret)
        StubProtocol.setHandler({ server.handle($0) }, host: "axsecure-password")
        let client = APIClient(baseURL: try #require(URL(string: "http://axsecure-password")),
                               tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        try await client.changePassword(current: current.text, new: new.text)
        let got = server.got()
        #expect(got.count == 1 && got.allSatisfy { $0.current && $0.new }, "the server got the current and the new text set through AX")
    }

    @Test @concurrent nonisolated func theChangePasswordSheetSendsWhatItsFollowingFieldsHold() async throws {
        let settings = try SourceCorpus.text("App/Sources/Settings/AppSettingsView.swift")
        let sheet = try #require(AppSource.body(of: "private struct ChangePasswordSheet: View", in: settings))
        for binding in ["$current", "$new", "$confirmation"] {
            #expect(sheet.contains("text: \(binding))") && sheet.contains(".followsAccessibilityValue(\(binding))"), "\(binding)")
        }
        #expect(sheet.contains("isDisabled: current.isEmpty || AccountRules.passwordProblem(new, confirmation: confirmation) != nil"))
        #expect(sheet.contains("try await session.api.changePassword(current: current, new: new)"))
    }

    // MARK: A field bound to a number

    final class NumberBox: ObservableObject { @Published var number: Double = 1.5 }

    /// The format of the tests' number fields, in one language so that the texts are the same everywhere.
    static let locale = Locale(identifier: "en_US")
    static let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2)).locale(locale)

    /// Two fields bound to numbers, like `FormNumberField`: the first with the follower or not,
    /// the second never (to compare with what typing does without it).
    struct NumberRows: View {
        @ObservedObject var box: NumberBox
        @ObservedObject var bare: NumberBox
        let follows: Bool
        var body: some View {
            Form {
                LabeledContent("Tal") {
                    Group {
                        if follows { TextField("Tal", value: $box.number, format: AXValueFollowerSecureTests.format).followsAccessibilityValue() }
                        else { TextField("Tal", value: $box.number, format: AXValueFollowerSecureTests.format) }
                    }
                    .labelsHidden().textFieldStyle(.roundedBorder)
                }
                LabeledContent("Utan") {
                    TextField("Utan", value: $bare.number, format: AXValueFollowerSecureTests.format).labelsHidden().textFieldStyle(.roundedBorder)
                }
            }
            .formStyle(.grouped)
            .environment(\.locale, AXValueFollowerSecureTests.locale)
        }
    }

    static func hostNumbers(_ box: NumberBox, _ bare: NumberBox, follows: Bool) throws -> (NSWindow, NSTextField, NSTextField) {
        let (window, fields) = try host(NumberRows(box: box, bare: bare, follows: follows), height: 160)
        try #require(fields.count == 2)
        return (window, fields[0], fields[1])
    }

    /// The text typed into `field` and the field left, as a person does it.
    static func typeAndLeave(_ text: String, into field: NSTextField, in window: NSWindow) async throws {
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        await oneTurn()
        #expect(window.makeFirstResponder(nil))
        await oneTurn()
    }

    @Test func withoutTheFollowerANumberFieldsAXValueNeverReachesTheNumber() async throws {
        let box = NumberBox(), bare = NumberBox()
        let (window, field, _) = try Self.hostNumbers(box, bare, follows: false)
        defer { window.close() }
        await Self.oneTurn()
        try AXValueFollowerTests.setAXValue("42", of: field)
        #expect(field.stringValue == "42")
        try? await Task.sleep(for: .milliseconds(700))
        #expect(box.number == 1.5, "the same fault: the field shows 42, the number is the old one")
    }

    /// An AX set is a whole edit: the number and the text afterwards are what typing the same text
    /// and leaving the field gives in a field without the follower (the format, and an unparsable
    /// text back to the number's).
    @Test(arguments: ["42", "3.14159", "abc", "1,234.5"])
    func withTheFollowerANumberFieldsAXValueIsAsTypingItAndLeavingTheField(_ text: String) async throws {
        let box = NumberBox(), bare = NumberBox()
        let (window, field, plain) = try Self.hostNumbers(box, bare, follows: true)
        defer { window.close() }
        await Self.oneTurn()
        #expect(field.stringValue == "1.50" && plain.stringValue == "1.50")
        try AXValueFollowerTests.setAXValue(text, of: field)
        await Self.oneTurn()
        try await Self.typeAndLeave(text, into: plain, in: window)
        try? await Task.sleep(for: .milliseconds(700))   // past a half-second check
        await Self.oneTurn()
        #expect(box.number == bare.number, "AX set: \(box.number), typed: \(bare.number)")
        #expect(field.stringValue == plain.stringValue, "AX set: '\(field.stringValue)', typed: '\(plain.stringValue)'")
        if text != "abc" { #expect(box.number != 1.5, "the number changed") }
    }

    /// The app's own number, more precise than the format shows, is never rounded by a look, and
    /// the app's later numbers are shown after an AX set (also one that did not parse).
    @Test func theAppsOwnNumbersAreNeverRoundedOrHeldBack() async throws {
        let box = NumberBox(), bare = NumberBox()
        let (window, field, plain) = try Self.hostNumbers(box, bare, follows: true)
        defer { window.close() }
        await Self.oneTurn()
        for set in ["42", "abc"] {
            try AXValueFollowerTests.setAXValue(set, of: field)
            await Self.oneTurn()
            box.number = 3.14159
            bare.number = 3.14159
            try? await Task.sleep(for: .milliseconds(100))
            await Self.oneTurn()
            try? await Task.sleep(for: .milliseconds(700))   // past a half-second check
            await Self.oneTurn()
            #expect(box.number == 3.14159, "after '\(set)': the field shows it rounded, the number stays the app's (\(box.number))")
            #expect(field.stringValue == "3.14" && plain.stringValue == "3.14", "after '\(set)': '\(field.stringValue)'")
        }
    }

    /// Typing, the end of editing and the format applied then: the same with and without the follower.
    @Test func typingInANumberFieldWithTheFollowerIsAsWithout() async throws {
        let box = NumberBox(), bare = NumberBox()
        let (window, field, plain) = try Self.hostNumbers(box, bare, follows: true)
        defer { window.close() }
        await Self.oneTurn()
        for text in ["3", "2.71828", "abc"] {
            try await Self.typeAndLeave(text, into: field, in: window)
            try await Self.typeAndLeave(text, into: plain, in: window)
            try? await Task.sleep(for: .milliseconds(700))   // past a half-second check
            await Self.oneTurn()
            #expect(box.number == bare.number && field.stringValue == plain.stringValue,
                    "'\(text)' with the follower: \(box.number) '\(field.stringValue)', without: \(bare.number) '\(plain.stringValue)'")
        }
        // And an AX set after editing still reaches the number.
        try AXValueFollowerTests.setAXValue("7", of: field)
        await Self.oneTurn()
        #expect(box.number == 7)
    }

    /// `FormNumberField` carries it for its fields, and the five other number fields have it.
    @Test @concurrent nonisolated func formNumberFieldCarriesTheFollower() async throws {
        let forms = try SourceCorpus.text("App/Sources/Support/FormFields.swift")
        let body = try #require(AppSource.body(of: "struct FormNumberField", in: forms))
        #expect(body.contains("TextField(label, value: $value, format: format)\n                    .followsAccessibilityValue()"))
    }
}
