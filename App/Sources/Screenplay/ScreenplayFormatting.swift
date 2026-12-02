import AppKit
import SparkKit

// Bold, italic and underline in the script editor (TextKit 1, plain attributes).
//
// The formatting itself lives in three attributes of our own; the font and underline you see
// are derived from them and the paragraph's element by `ScreenplayInlineStyler` after every
// edit. So changing a paragraph's element (which resets its font) keeps the bold, and the
// blocks read back from the text carry exactly what the user set.

extension NSAttributedString.Key {
    static let screenplayBold = NSAttributedString.Key("com.brattoo.flimmer.screenplayBold")
    static let screenplayItalic = NSAttributedString.Key("com.brattoo.flimmer.screenplayItalic")
    static let screenplayUnderline = NSAttributedString.Key("com.brattoo.flimmer.screenplayUnderline")
}

extension ScreenplayMark.Kind {
    var attributeKey: NSAttributedString.Key {
        switch self {
        case .bold: .screenplayBold
        case .italic: .screenplayItalic
        case .underline: .screenplayUnderline
        }
    }
}

extension NSMutableAttributedString {
    /// Sets a block's marks on its paragraph, which starts at `location` in the receiver.
    func addScreenplayMarks(_ marks: [ScreenplayMark], at location: Int) {
        for mark in marks {
            let range = NSRange(location: location + mark.from, length: mark.to - mark.from)
            guard NSMaxRange(range) <= length else { continue }
            addAttribute(mark.kind.attributeKey, value: true, range: range)
        }
    }
}

/// Keeps fonts and underlines in step with the formatting attributes (the text storage's delegate).
final class ScreenplayInlineStyler: NSObject, NSTextStorageDelegate {
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard textStorage.length > 0 else { return }
        let paragraphs = (textStorage.string as NSString).paragraphRange(for: editedRange)
        Self.restyle(textStorage, in: paragraphs)
    }

    static func restyle(_ storage: NSMutableAttributedString, in range: NSRange) {
        var baseFonts: [String: NSFont] = [:]
        storage.enumerateAttributes(in: range) { attrs, run, _ in
            let element = (attrs[.screenplayElement] as? String).flatMap(ScreenplayElement.init) ?? .action
            let base = baseFonts[element.rawValue] ?? {
                let f = ScreenplayStyle.attributes(for: element)[.font] as? NSFont ?? ScreenplayStyle.font
                baseFonts[element.rawValue] = f
                return f
            }()
            var font = base
            if attrs[.screenplayBold] != nil { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if attrs[.screenplayItalic] != nil { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            if (attrs[.font] as? NSFont) != font { storage.addAttribute(.font, value: font, range: run) }
            let underline = attrs[.screenplayUnderline] != nil
            let shown = (attrs[.underlineStyle] as? Int ?? 0) != 0
            if underline != shown {
                if underline { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run) }
                else { storage.removeAttribute(.underlineStyle, range: run) }
            }
        }
    }
}

extension ScreenplayTextView {
    /// Installs the styler once; called when the editor loads its text.
    func installInlineFormatting() {
        guard let storage = textStorage, !(storage.delegate is ScreenplayInlineStyler) else { return }
        storage.delegate = inlineStyler
    }

    /// The marks of a paragraph's content (`range` without its line ending).
    func inlineMarks(in range: NSRange) -> [ScreenplayMark] {
        guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
        var marks: [ScreenplayMark] = []
        for kind in ScreenplayMark.Kind.allCases {
            storage.enumerateAttribute(kind.attributeKey, in: range) { value, run, _ in
                if value != nil { marks.append(ScreenplayMark(kind, from: run.location - range.location, to: NSMaxRange(run) - range.location)) }
            }
        }
        return marks
    }

    /// Whether the selection (or, for a caret, what will be typed) has the formatting.
    func hasInlineFormat(_ kind: ScreenplayMark.Kind) -> Bool {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage else { return typingAttributes[kind.attributeKey] != nil }
        var all = true
        storage.enumerateAttribute(kind.attributeKey, in: range) { value, run, stop in
            // Line endings between paragraphs do not count.
            let text = (storage.string as NSString).substring(with: run)
            if value == nil, text.contains(where: { $0 != "\n" }) { all = false; stop.pointee = true }
        }
        return all
    }

    // action: script.fetKursivUnderstrukenPaMarkeringen
    /// ⌘B / ⌘I / ⌘U: formats the selection (or what is typed next at the caret) as one undoable
    /// edit that reaches the live session like typing. Removes it when all of the selection has it.
    func toggleInlineFormat(_ kind: ScreenplayMark.Kind) {
        guard isEditable else { PlaybackMute.alert(); return }
        let range = selectedRange()
        let remove = hasInlineFormat(kind)
        defer { ScreenplayFormatState.shared.update(from: self) }
        if range.length == 0 {
            var typing = typingAttributes
            typing[kind.attributeKey] = remove ? nil : true
            typingAttributes = typing
            return
        }
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: nil) else { return }
        breakUndoCoalescing()
        if remove { storage.removeAttribute(kind.attributeKey, range: range) } else { storage.addAttribute(kind.attributeKey, value: true, range: range) }
        didChangeText()
        undoManager?.setActionName(kind.stepName)
        breakUndoCoalescing()
    }

    @objc func toggleScreenplayBold(_ sender: Any?) { toggleInlineFormat(.bold) }
    @objc func toggleScreenplayItalic(_ sender: Any?) { toggleInlineFormat(.italic) }
    @objc func toggleScreenplayUnderline(_ sender: Any?) { toggleInlineFormat(.underline) }

    /// The standard Format menu's Understruken (and ⌘U in other apps) maps to the same toggle.
    override func underline(_ sender: Any?) { toggleInlineFormat(.underline) }
}

/// The formatting at the script editor's selection, so the Format menu can tick what is applied.
@MainActor @Observable
final class ScreenplayFormatState {
    static let shared = ScreenplayFormatState()
    private(set) var active: Set<ScreenplayMark.Kind> = []

    func update(from textView: ScreenplayTextView) {
        let now = Set([ScreenplayMark.Kind.bold, .italic, .underline].filter { textView.hasInlineFormat($0) })
        if now != active { active = now }
    }
}

/// Sends an element to the editor that has the keyboard focus (Format › Element, the palette;
/// ⌘1–⌘6 in the text itself go through `performKeyEquivalent`).
@MainActor
enum ScreenplayElementAction {
    final class Sender: NSObject {
        let element: ScreenplayElement
        init(_ element: ScreenplayElement) { self.element = element }
    }

    static func send(_ element: ScreenplayElement) {
        NSApp.sendAction(#selector(ScreenplayTextView.setElementFromMenu(_:)), to: nil, from: Sender(element))
    }
}

/// Sends a formatting toggle to the editor that has the keyboard focus (menu bar, palette).
@MainActor
enum ScreenplayFormatAction {
    static func send(_ kind: ScreenplayMark.Kind) {
        let selector: Selector = switch kind {
        case .bold: #selector(ScreenplayTextView.toggleScreenplayBold(_:))
        case .italic: #selector(ScreenplayTextView.toggleScreenplayItalic(_:))
        case .underline: #selector(ScreenplayTextView.toggleScreenplayUnderline(_:))
        }
        NSApp.sendAction(selector, to: nil, from: nil)
    }
}

/// Bold, italic and underline in the printed script.
enum ScreenplayPDFMarks {
    /// `text` is the block as printed: a parenthetical may be trimmed and get brackets, and
    /// upper-casing may change its length (then the marks are left out rather than misplaced).
    static func apply(_ block: ScreenplayBlock, writtenAs text: String, to out: NSMutableAttributedString, at start: Int) {
        guard !block.marks.isEmpty else { return }
        var shift = 0
        if block.element == .parenthetical {
            let trimmed = block.text.trimmingCharacters(in: .whitespaces)
            shift = (trimmed.hasPrefix("(") && trimmed.hasSuffix(")") ? 0 : 1) - block.text.prefix { $0 == " " || $0 == "\t" }.utf16.count
        } else if text.utf16.count != block.text.utf16.count {
            return
        }
        let length = text.utf16.count
        for mark in block.marks {
            let a = max(0, min(length, mark.from + shift)), b = max(a, min(length, mark.to + shift))
            guard b > a else { continue }
            let range = NSRange(location: start + a, length: b - a)
            if mark.kind == .underline {
                out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                continue
            }
            out.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? NSFont else { return }
                let trait: NSFontTraitMask = mark.kind == .bold ? .boldFontMask : .italicFontMask
                out.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: run)
            }
        }
    }
}

extension ScreenplayMark.Kind {
    /// The undo step's name: "Fetstil", "Kursiv", "Understrykning".
    var stepName: String {
        switch self {
        case .bold: L("screenplay.step.bold")
        case .italic: L("screenplay.step.italic")
        case .underline: L("screenplay.step.underline")
        }
    }
}
