import Foundation
import Testing

/// Every control has one spoken name, said once.
///
/// What the round read in the accessibility tree, and the rule it gives:
/// - A control with `.labelsHidden()` still has its title as its spoken name. Setting
///   `.accessibilityLabel` as well made VoiceOver read both: "Adress, Adress", "Namn, Namn",
///   "Instruktion, Instruktion", "Arbetsyta, Arbetsyta". So a control never has both: with a
///   hidden title, the title IS the spoken name (put the spoken text in the title).
/// - A control whose title stands beside it (a menu or a switch in a grouped form, a menu with
///   its title in a row) had no spoken name at all ("AXPopUpButton" without a description:
///   Omskrivningens scenväljare, Ändringsspridningens väljare, hörspelets scenväxlar). In the
///   files the round named, every control therefore hides its title or says its name.
///
/// This reads the app's source: each `Picker(`, `TextField(`, `SecureField(`, `Toggle(`,
/// `Stepper(` and `Slider(` call with its trailing closures and the chain of modifiers after it.
@Suite struct AccessibilityLabelSourceTests {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // Tests/SparkKitTests → SparkKit
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages → repo

    /// The files whose controls the round could not find by name, and the sheets around them.
    static let named = [
        "App/Sources/ScreenplayTools/DramaturgPanel.swift",
        "App/Sources/ScreenplayTools/ScriptRewritePanel.swift",
        "App/Sources/AudioTools/AnimaticScreen.swift",
        "App/Sources/AudioTools/RadioPlaySheet.swift",
        "App/Sources/AudioTools/VoiceoverSheet.swift",
        "App/Sources/AudioTools/AudioToolsShared.swift",
        "App/Sources/ProductionTools/ChangesSheet.swift",
    ]

    static let controls = ["Picker", "TextField", "SecureField", "Toggle", "Stepper", "Slider"]

    struct Control: CustomStringConvertible {
        let file: String
        let line: Int
        let kind: String
        let modifiers: [String]
        var hidesTitle: Bool { modifiers.contains("labelsHidden") }
        var saysName: Bool { modifiers.contains("accessibilityLabel") }
        var description: String { "\(file):\(line): \(kind) (\(modifiers.joined(separator: ", ")))" }
    }

    // MARK: A small reader of Swift source: enough to step over calls, closures, strings and comments.

    /// The index after the bracket that closes the one at `open` (`(` or `{`), stepping over
    /// strings (with their interpolations) and comments.
    static func close(_ s: [Character], _ open: Int) -> Int {
        let opening = s[open], closing: Character = opening == "(" ? ")" : "}"
        var depth = 0, i = open
        while i < s.count {
            let c = s[i]
            if c == "\"" { i = endOfString(s, i); continue }
            if c == "/", i + 1 < s.count, s[i + 1] == "/" { while i < s.count, s[i] != "\n" { i += 1 }; continue }
            if c == "/", i + 1 < s.count, s[i + 1] == "*" {
                i += 2
                while i + 1 < s.count, !(s[i] == "*" && s[i + 1] == "/") { i += 1 }
                i += 2; continue
            }
            if c == opening {
                depth += 1
            } else if c == "(" || c == "{" {
                i = close(s, i); continue   // the other kind, nested
            } else if c == closing {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return s.count
    }

    /// The index after the string literal that starts at `start` (`"` or `"""`), interpolations included.
    static func endOfString(_ s: [Character], _ start: Int) -> Int {
        let triple = start + 2 < s.count && s[start + 1] == "\"" && s[start + 2] == "\""
        var i = start + (triple ? 3 : 1)
        while i < s.count {
            let c = s[i]
            if c == "\\" {
                if i + 1 < s.count, s[i + 1] == "(" { i = close(s, i + 1); continue }
                i += 2; continue
            }
            if c == "\"" {
                if !triple { return i + 1 }
                if i + 2 < s.count, s[i + 1] == "\"", s[i + 2] == "\"" { return i + 3 }
            }
            if c == "\n", !triple { return i }
            i += 1
        }
        return s.count
    }

    static func skipSpace(_ s: [Character], _ from: Int) -> Int {
        var i = from
        while i < s.count {
            if s[i].isWhitespace { i += 1; continue }
            if s[i] == "/", i + 1 < s.count, s[i + 1] == "/" { while i < s.count, s[i] != "\n" { i += 1 }; continue }
            break
        }
        return i
    }

    static func identifier(_ s: [Character], _ from: Int) -> (String, Int) {
        var i = from, name = ""
        while i < s.count, s[i].isLetter || s[i].isNumber || s[i] == "_" { name.append(s[i]); i += 1 }
        return (name, i)
    }

    /// Every control call in `file`, with the names of the modifiers in its chain.
    static func controls(in file: String) throws -> [Control] {
        controls(text: try SourceCorpus.text(file), file: file)
    }

    static func controls(text: String, file: String) -> [Control] {
        let s = Array(text)
        var found: [Control] = []
        var i = 0
        while i < s.count {
            let c = s[i]
            if c == "\"" { i = endOfString(s, i); continue }
            if c == "/", i + 1 < s.count, s[i + 1] == "/" { while i < s.count, s[i] != "\n" { i += 1 }; continue }
            guard c.isUppercase, i == 0 || !(s[i - 1].isLetter || s[i - 1].isNumber || s[i - 1] == "_" || s[i - 1] == ".") else { i += 1; continue }
            let (name, after) = identifier(s, i)
            guard controls.contains(name), after < s.count, s[after] == "(" else { i = max(after, i + 1); continue }
            let line = s[..<i].filter { $0 == "\n" }.count + 1
            // The call, its trailing closures (`{ … } label: { … }`), then `.modifier(…) { … }` as long as they come.
            var j = close(s, after)
            while true {
                let k = skipSpace(s, j)
                if k < s.count, s[k] == "{" { j = close(s, k); continue }
                let (label, afterLabel) = identifier(s, k)
                if !label.isEmpty, afterLabel < s.count, s[afterLabel] == ":" {
                    let m = skipSpace(s, afterLabel + 1)
                    if m < s.count, s[m] == "{" { j = close(s, m); continue }
                }
                break
            }
            var modifiers: [String] = []
            while true {
                let k = skipSpace(s, j)
                guard k + 1 < s.count, s[k] == ".", s[k + 1].isLetter else { break }
                let (modifier, afterName) = identifier(s, k + 1)
                modifiers.append(modifier)
                j = afterName
                if j < s.count, s[j] == "(" { j = close(s, j) }
                while true {
                    let m = skipSpace(s, j)
                    if m < s.count, s[m] == "{" { j = close(s, m) } else { break }
                }
            }
            found.append(Control(file: file, line: line, kind: name, modifiers: modifiers))
            i = after
        }
        return found
    }

    static func appFiles() -> [String] { SourceCorpus.files(under: "App/Sources") }

    // MARK: The rules

    /// Anywhere in the app: a hidden title is the spoken name, so no control sets a second one.
    @Test func noControlIsNamedTwice() throws {
        var twice: [Control] = []
        for file in Self.appFiles() {
            twice += try Self.controls(in: file).filter { $0.hidesTitle && $0.saysName }
        }
        #expect(twice.isEmpty, "a control with a hidden title and an accessibility label is read twice: \(twice)")
    }

    /// The shared fields hide their titles and set no second name ("Adress, Adress", "Namn, Namn").
    @Test func theSharedFormFieldsAreNamedOnce() throws {
        let fields = try Self.controls(in: "App/Sources/Support/FormFields.swift")
        #expect(fields.count == 3, "FormTextField, FormNumberField and FormTextArea: \(fields)")
        #expect(fields.allSatisfy { $0.hidesTitle && !$0.saysName }, "\(fields)")
    }

    /// In the files the round named, every control has a spoken name: a hidden title or a label.
    @Test func everyControlInTheNamedFilesHasASpokenName() throws {
        var unnamed: [Control] = []
        var seen = 0
        for file in Self.named {
            let found = try Self.controls(in: file)
            seen += found.count
            unnamed += found.filter { !$0.hidesTitle && !$0.saysName && !$0.modifiers.contains("accessibilityHidden") }
        }
        #expect(seen >= 20, "the reader found only \(seen) controls in the named files")
        #expect(unnamed.isEmpty, "a control without a spoken name (its title stands beside it): \(unnamed)")
    }

    /// The dramaturg's chooser has a real id and name, not its choice's symbol (`chart.bar.doc.horizontal`).
    @Test func theDramaturgChooserHasARealIdAndName() throws {
        let text = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/ScreenplayTools/DramaturgPanel.swift"), encoding: .utf8)
        #expect(text.contains(#".accessibilityIdentifier("dramaturg.kind")"#))
        #expect(text.contains(#".accessibilityIdentifier("dramaturg.kind.\($0.rawValue)")"#))
    }

    /// The dramaturg's chooser is a pull-down menu with an inline picker, never a pop-up: a pop-up
    /// puts the chosen item over its button, so with the last choice chosen near the top of the
    /// screen the first ones lay above the screen and the menu stayed open (R1.2).
    @Test func theDramaturgChooserOpensBelowItsButton() throws {
        let text = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/ScreenplayTools/DramaturgPanel.swift"), encoding: .utf8)
        let menu = try #require(text.range(of: "                Menu {\n                    // action: script.dramaturgensAttaAnalyser\n                    Picker(L(\"dramaturg.picker\"), selection: $kind) {")).lowerBound
        let inline = try #require(text.range(of: ".pickerStyle(.inline)")).lowerBound
        let label = try #require(text.range(of: "Label(kind.title, systemImage: kind.icon)")).lowerBound
        let id = try #require(text.range(of: #".accessibilityIdentifier("dramaturg.kind")"#)).lowerBound
        #expect(menu < inline && inline < label && label < id)
        #expect(text.components(separatedBy: "Picker(L(\"dramaturg.picker\")").count == 2, "one chooser, inside the menu")
        #expect(text.contains(".accessibilityValue(kind.title)"))
    }

    /// The reader itself: a call with closures and comments, and a string with a bracket in it.
    @Test func theReaderFindsTheChain() {
        let sample = """
        Picker("a (b", selection: $x) { Text("\\(y))") } // ) comment
            .labelsHidden()
            // a comment between
            .accessibilityLabel(L("x"))
        Toggle(isOn: $on) { VStack { Text("t") } }
            .accessibilityIdentifier("t")
        FormTextField("not a control", text: $t)
        """
        let s = Array(sample)
        #expect(Self.endOfString(s, 7) == 13)
        let found = Self.controls(text: sample, file: "sample")
        #expect(found.map(\.kind) == ["Picker", "Toggle"])
        #expect(found.first?.modifiers == ["labelsHidden", "accessibilityLabel"])
        #expect(found.last?.modifiers == ["accessibilityIdentifier"])
    }
}
