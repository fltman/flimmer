import AppKit
import SwiftUI
import SparkKit

extension NSAttributedString.Key {
    /// Screenplay element (raw value) of the paragraph a character belongs to.
    static let screenplayElement = NSAttributedString.Key("com.brattoo.flimmer.screenplayElement")
    /// The block a paragraph was when it was loaded (`ScreenplayLoadedBlock`); travels with the text.
    static let screenplayLoaded = NSAttributedString.Key("com.brattoo.flimmer.screenplayLoaded")
}

/// A paragraph's block as the server sent it. It rides on the text as an attribute, so the
/// block's own attributes (a heading's `intExt`, a cue's `characterName`, anything a newer web
/// client adds) follow the paragraph through every edit instead of being tracked by index.
nonisolated final class ScreenplayLoadedBlock: NSObject, Sendable {
    let block: ScreenplayBlock
    init(_ block: ScreenplayBlock) { self.block = block }
    override func isEqual(_ object: Any?) -> Bool { (object as? ScreenplayLoadedBlock)?.block == block }
    override var hash: Int { block.hashValue }
}

/// Industry-style formatting on a 6" text column (Courier 12 pt, 72 pt per inch).
enum ScreenplayStyle {
    static let columnWidth: CGFloat = 432
    static let font = NSFont(name: "Courier Prime", size: 12) ?? NSFont(name: "Courier", size: 12)!

    static func attributes(for element: ScreenplayElement) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.0
        var font = font
        switch element {
        case .sceneHeading:
            p.paragraphSpacingBefore = 24
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        case .action:
            p.paragraphSpacingBefore = 12
        case .character:
            p.firstLineHeadIndent = 158; p.headIndent = 158
            p.paragraphSpacingBefore = 12
        case .parenthetical:
            p.firstLineHeadIndent = 115; p.headIndent = 122
            p.tailIndent = -(columnWidth - 288)
        case .dialogue:
            p.firstLineHeadIndent = 72; p.headIndent = 72
            p.tailIndent = -(columnWidth - 360)
        case .transition:
            p.alignment = .right
            p.paragraphSpacingBefore = 12
        }
        return [.font: font, .paragraphStyle: p, .foregroundColor: NSColor.textColor,
                .screenplayElement: element.rawValue]
    }

    /// Attributes for a block that comes from outside the typing (the server, a tool).
    static func attributes(for block: ScreenplayBlock) -> [NSAttributedString.Key: Any] {
        var attrs = attributes(for: block.element)
        attrs[.screenplayLoaded] = ScreenplayLoadedBlock(block)
        return attrs
    }
}

final class ScreenplayTextView: NSTextView {
    /// The script whose history this text types in (`ScreenplaySession.undoManager`).
    weak var script: ScreenplaySession?
    /// The script's own history, also when the Edit menu reads it with Manus in front.
    override var undoManager: UndoManager? { script?.undoManager ?? super.undoManager }
    /// True while "INT." is being made a heading (the change calls `didChangeText` again).
    private var isAutoFormatting = false
    var onBlocksChanged: (([ScreenplayBlock]) -> Void)?
    var onCurrentElementChanged: ((ScreenplayElement) -> Void)?
    private var isLoading = false
    /// Derives fonts and underlines from the bold/italic/underline attributes (ScreenplayFormatting.swift).
    let inlineStyler = ScreenplayInlineStyler()
    /// The blocks as last read from the text (page breaks and name suggestions use them).
    private var lastBlocks: [ScreenplayBlock] = []

    // MARK: View options

    /// Dashed rules with page numbers where a new page starts (55 lines per page).
    var showsPageBreaks = true { didSet { if oldValue != showsPageBreaks { needsDisplay = true } } }
    /// Keeps the line being written in the middle of the window.
    var typewriterMode = false { didSet { if typewriterMode, !oldValue { centreCaret() } } }
    /// Library names offered while typing a cue or a heading.
    var autocomplete = ScreenplayAutocompleteData() { didSet { if oldValue != autocomplete { updateSuggestions() } } }
    var onSuggestionsChanged: (([String]) -> Void)?
    private(set) var suggestions: [String] = []

    // MARK: Loading

    func load(_ blocks: [ScreenplayBlock]) {
        isLoading = true
        defer { isLoading = false }
        installInlineFormatting()
        let caret = caretPosition()
        let content = NSMutableAttributedString()
        let list = blocks.isEmpty ? [ScreenplayBlock(type: .sceneHeading, text: "")] : blocks
        for (i, block) in list.enumerated() {
            let attrs = ScreenplayStyle.attributes(for: block)
            let start = content.length
            content.append(NSAttributedString(string: block.text.replacingOccurrences(of: "\n", with: "\u{2028}")
                                              + (i < list.count - 1 ? "\n" : ""), attributes: attrs))
            content.addScreenplayMarks(block.marks, at: start)
        }
        textStorage?.setAttributedString(content)
        typingAttributes = ScreenplayStyle.attributes(for: list.last!.element)
        restoreCaret(caret)
        lastBlocks = list
        pageBreaksAreStale = true
        needsDisplay = true
        updateSuggestions()
    }

    /// (block index, offset in block) of the insertion point.
    private func caretPosition() -> (Int, Int) {
        let s = string as NSString
        let loc = min(selectedRange().location, s.length)
        let before = s.substring(to: loc)
        let index = before.filter { $0 == "\n" }.count
        let lineStart = (before as NSString).range(of: "\n", options: .backwards).location
        let offset = lineStart == NSNotFound ? loc : loc - lineStart - 1
        return (index, offset)
    }

    private func restoreCaret(_ pos: (Int, Int)) {
        let s = string as NSString
        var location = 0
        var line = 0
        while line < pos.0 {
            let r = s.range(of: "\n", range: NSRange(location: location, length: s.length - location))
            if r.location == NSNotFound { break }
            location = r.location + 1
            line += 1
        }
        let lineEnd = s.range(of: "\n", range: NSRange(location: location, length: s.length - location)).location
        let end = lineEnd == NSNotFound ? s.length : lineEnd
        setSelectedRange(NSRange(location: min(location + pos.1, end), length: 0))
    }

    // MARK: Reading back

    func currentBlocks() -> [ScreenplayBlock] {
        let s = string as NSString
        var blocks: [ScreenplayBlock] = []
        var location = 0
        var index = 0
        repeat {
            let r = s.range(of: "\n", range: NSRange(location: location, length: s.length - location))
            let end = r.location == NSNotFound ? s.length : r.location
            let text = s.substring(with: NSRange(location: location, length: end - location))
                .replacingOccurrences(of: "\u{2028}", with: "\n")
            let element = element(at: location, paragraphEnd: end)
            let length = textStorage?.length ?? 0
            let loaded = location < length
                ? (textStorage?.attribute(.screenplayLoaded, at: location, effectiveRange: nil) as? ScreenplayLoadedBlock)?.block : nil
            blocks.append(ScreenplayBlock(type: element, text: text,
                                          attrs: ScreenplayBlock.attrs(for: element, text: text, loaded: loaded),
                                          marks: inlineMarks(in: NSRange(location: location, length: end - location))))
            location = end + 1
            index += 1
        } while location <= s.length && !(location == s.length + 1)
        return blocks
    }

    private func element(at location: Int, paragraphEnd: Int) -> ScreenplayElement {
        let length = textStorage?.length ?? 0
        if location < length, let raw = textStorage?.attribute(.screenplayElement, at: location, effectiveRange: nil) as? String {
            return ScreenplayElement(rawValue: raw) ?? .action
        }
        // Empty last paragraph: use the typing attributes.
        return (typingAttributes[.screenplayElement] as? String).flatMap(ScreenplayElement.init) ?? .action
    }

    var currentElement: ScreenplayElement {
        let loc = selectedRange().location
        let s = string as NSString
        let para = s.paragraphRange(for: NSRange(location: min(loc, s.length), length: 0))
        return element(at: para.location, paragraphEnd: NSMaxRange(para))
    }

    // MARK: Editing

    // action: script.skrivaOchAndraTextInt
    override func didChangeText() {
        super.didChangeText()
        guard !isLoading else { return }
        // "INT." makes the line a heading as a step of its own, after this keystroke's step: the
        // first ⌘Z takes the formatting, the second the character (as the Mac's autocorrection).
        // Never while undoing or redoing, or ⌘Z would format it again at once.
        if !isAutoFormatting, undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            DispatchQueue.main.async { [weak self] in self?.autoFormatCurrentParagraph() }
        }
        publish()
        if typewriterMode { centreCaret() }
    }

    /// Reads the text back as blocks and hands them to the session.
    private func publish() {
        let blocks = currentBlocks()
        lastBlocks = blocks
        pageBreaksAreStale = true
        if showsPageBreaks { needsDisplay = true }
        onBlocksChanged?(blocks)
        updateSuggestions()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting {
            onCurrentElementChanged?(currentElement)
            onSelectionChanged?()
            ScreenplayFormatState.shared.update(from: self)
            if !isLoading {
                updateSuggestions()
                if typewriterMode { centreCaret() }
            }
        }
    }

    /// The paragraph under the caret without its line ending.
    private func currentParagraphContent() -> NSRange {
        let s = string as NSString
        let para = s.paragraphRange(for: NSRange(location: min(selectedRange().location, s.length), length: 0))
        var end = NSMaxRange(para)
        if end > para.location, s.character(at: end - 1) == 0x0A { end -= 1 }
        return NSRange(location: para.location, length: end - para.location)
    }

    /// `INT.`/`EXT.` at the start of an action line makes it a scene heading, and an all-caps
    /// action ending in a colon (`CUT TO:`) a transition – as the web editor does while typing.
    private func autoFormatCurrentParagraph() {
        guard isEditable, undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        let content = currentParagraphContent()
        guard content.length > 0 else { return }
        let text = (string as NSString).substring(with: content)
        let current = currentElement
        guard let detected = ScreenplayAutoFormat.detectedElement(for: text, current: current), detected != current else { return }
        let attrs = ScreenplayStyle.attributes(for: detected)
        let para = (string as NSString).paragraphRange(for: content)
        // A step of its own, named, that ⌘Z takes first.
        breakUndoCoalescing()
        guard shouldChangeText(in: para, replacementString: nil) else { return }
        isAutoFormatting = true
        textStorage?.addAttributes(attrs, range: para)
        typingAttributes = attrs
        didChangeText()
        isAutoFormatting = false
        undoManager?.setActionName(detected == .transition ? L("screenplay.step.makeTransition") : L("screenplay.step.makeHeading"))
        breakUndoCoalescing()
        onCurrentElementChanged?(detected)
    }

    // MARK: Name suggestions

    private func updateSuggestions() {
        var result: [String] = []
        let selection = selectedRange()
        if isEditable, selection.length == 0, onSuggestionsChanged != nil {
            let content = currentParagraphContent()
            let element = currentElement
            // Only while writing at the end of a cue or a heading.
            if content.length > 0, selection.location == NSMaxRange(content), element == .character || element == .sceneHeading {
                let text = (string as NSString).substring(with: content)
                let index = position(at: content.location, starts: paragraphStarts()).block
                result = ScreenplayAutocomplete.suggestions(
                    for: text, element: element, data: autocomplete.merging(scriptNames: lastBlocks, excluding: index))
            }
        }
        if result != suggestions {
            suggestions = result
            onSuggestionsChanged?(result)
        }
    }

    // action: script.godtaNamnforslag
    /// Replaces the line being written with a suggested one (undoable, synced like typing).
    func acceptSuggestion(_ text: String) {
        let content = currentParagraphContent()
        guard isEditable, content.length > 0, shouldChangeText(in: content, replacementString: text) else { return }
        breakUndoCoalescing()
        textStorage?.replaceCharacters(in: content, with: text)
        setSelectedRange(NSRange(location: content.location + (text as NSString).length, length: 0))
        didChangeText()
        undoManager?.setActionName(L("screenplay.step.fillName"))
        breakUndoCoalescing()
    }

    // MARK: Finding a passage

    /// Selects a range inside a block and scrolls to it (a commented passage, a scene).
    func select(block: Int, range: NSRange) {
        let starts = paragraphStarts()
        guard block >= 0, block < starts.count else { return }
        let length = (string as NSString).length
        let location = min(starts[block] + range.location, length)
        let target = NSRange(location: location, length: min(range.length, length - location))
        window?.makeFirstResponder(self)
        setSelectedRange(target)
        scrollRangeToVisible(target)
        if target.length > 0 { showFindIndicator(for: target) }
    }

    // MARK: Page breaks and typewriter scrolling

    private var pageBreaksAreStale = true
    /// Character location where each page after the first starts, with its page number.
    private var pageBreaks: [(location: Int, page: Int)] = []

    private func refreshPageBreaks() {
        guard pageBreaksAreStale else { return }
        pageBreaksAreStale = false
        let starts = paragraphStarts()
        pageBreaks = ScreenplayPagination.pageStarts(in: lastBlocks).enumerated().compactMap { i, block in
            block < starts.count ? (starts[block], i + 2) : nil
        }
    }

    /// Top of the line holding a character (with the space above its paragraph), in the view's coordinates.
    private func lineTop(at location: Int) -> CGFloat? {
        guard let layoutManager else { return nil }
        let length = (string as NSString).length
        guard length > 0 else { return textContainerOrigin.y }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, length - 1))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerOrigin.y
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsPageBreaks, window != nil else { return }
        refreshPageBreaks()
        guard !pageBreaks.isEmpty else { return }
        let visible = visibleRect
        let first = characterIndexForInsertion(at: NSPoint(x: visible.midX, y: visible.minY))
        let last = characterIndexForInsertion(at: NSPoint(x: visible.midX, y: visible.maxY))
        let margin = textContainerInset.width
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.tertiaryLabelColor]
        for (location, page) in pageBreaks where location >= first && location <= last {
            guard let top = lineTop(at: location) else { continue }
            let y = top.rounded() + 0.5
            let rule = NSBezierPath()
            rule.move(to: NSPoint(x: 8, y: y))
            rule.line(to: NSPoint(x: bounds.maxX - 8, y: y))
            rule.setLineDash([4, 4], count: 2, phase: 0)
            rule.lineWidth = 1
            NSColor.separatorColor.setStroke()
            rule.stroke()
            // The page number sits in the right margin when the margin has room for it.
            if margin >= 34 {
                let text = NSAttributedString(string: "\(page).", attributes: label)
                text.draw(at: NSPoint(x: bounds.maxX - margin + 8, y: y + 2))
            }
        }
    }

    private func centreCaret() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.typewriterMode, let scroll = self.enclosingScrollView,
                  let top = self.lineTop(at: self.selectedRange().location) else { return }
            let clip = scroll.contentView
            let highest = max(0, self.frame.height - clip.bounds.height)
            let y = max(0, min(top - clip.bounds.height / 2, highest))
            guard abs(clip.bounds.origin.y - y) > 1 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            scroll.reflectScrolledClipView(clip)
        }
    }

    // MARK: Selection in block terms (for tools outside the editor)

    var onSelectionChanged: (() -> Void)?

    /// Character location where each paragraph (block) starts.
    private func paragraphStarts() -> [Int] {
        let s = string as NSString
        var starts = [0]
        var location = 0
        while location < s.length {
            let r = s.range(of: "\n", range: NSRange(location: location, length: s.length - location))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            location = r.location + 1
        }
        return starts
    }

    private func position(at location: Int, starts: [Int]) -> ScreenplayTextPosition {
        let block = starts.lastIndex { $0 <= location } ?? 0
        return ScreenplayTextPosition(block: block, offset: location - starts[block])
    }

    var screenplaySelection: ScreenplaySelection {
        let r = selectedRange(), starts = paragraphStarts()
        return ScreenplaySelection(start: position(at: r.location, starts: starts), end: position(at: NSMaxRange(r), starts: starts))
    }

    /// Replaces the selection with blocks as one undoable edit named `actionName`, through the
    /// normal text path (so it reaches the live session like typing). False when read-only.
    @discardableResult
    func replaceSelection(with blocks: [ScreenplayBlock], actionName: String) -> Bool {
        guard isEditable else { return false }
        var done = false
        // One step of its own, also when it comes after an `await` (outside any event).
        undoManager?.separateStep {
            done = replaceSelectionNow(with: blocks)
            if done { undoManager?.setActionName(actionName) }
        }
        if undoManager == nil { done = replaceSelectionNow(with: blocks) }
        return done
    }

    private func replaceSelectionNow(with blocks: [ScreenplayBlock]) -> Bool {
        let result = ScreenplayInsertion.insert(blocks, into: currentBlocks(), at: screenplaySelection)
        let starts = paragraphStarts()
        let s = string as NSString
        let lastReplaced = result.replaced.upperBound - 1
        let from = starts[result.replaced.lowerBound]
        // Include the newline after the last replaced paragraph so it carries the new attributes.
        let hasNext = lastReplaced + 1 < starts.count
        let to = hasNext ? starts[lastReplaced + 1] : s.length
        let replacement = Array(result.blocks[result.replacement])
        let content = NSMutableAttributedString()
        for (i, block) in replacement.enumerated() {
            let separator = i < replacement.count - 1 || hasNext ? "\n" : ""
            let start = content.length
            content.append(NSAttributedString(string: block.text.replacingOccurrences(of: "\n", with: "\u{2028}") + separator,
                                              attributes: ScreenplayStyle.attributes(for: block)))
            content.addScreenplayMarks(block.marks, at: start)
        }
        let range = NSRange(location: from, length: to - from)
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: content.string) else { return false }
        textStorage?.replaceCharacters(in: range, with: content)
        if !hasNext, let last = replacement.last { typingAttributes = ScreenplayStyle.attributes(for: last.element) }
        didChangeText()
        breakUndoCoalescing()
        let newStarts = paragraphStarts()
        let caret = min(newStarts[min(result.caret.block, newStarts.count - 1)] + result.caret.offset, (string as NSString).length)
        setSelectedRange(NSRange(location: caret, length: 0))
        scrollRangeToVisible(NSRange(location: caret, length: 0))
        return true
    }

    /// Replaces the whole text with blocks as one undoable edit named `actionName` (reordering
    /// scenes, a version restored); blocks keep their attributes. False when read-only.
    @discardableResult
    func replaceDocument(with blocks: [ScreenplayBlock], actionName: String) -> Bool {
        guard isEditable else { return false }
        var done = false
        // One step of its own, also when it comes after an `await` (outside any event).
        undoManager?.separateStep {
            done = replaceDocumentNow(with: blocks)
            if done { undoManager?.setActionName(actionName) }
        }
        if undoManager == nil { done = replaceDocumentNow(with: blocks) }
        return done
    }

    private func replaceDocumentNow(with blocks: [ScreenplayBlock]) -> Bool {
        let list = blocks.isEmpty ? [ScreenplayBlock(type: .action, text: "")] : blocks
        let content = NSMutableAttributedString()
        for (i, block) in list.enumerated() {
            let start = content.length
            content.append(NSAttributedString(string: block.text.replacingOccurrences(of: "\n", with: "\u{2028}") + (i < list.count - 1 ? "\n" : ""),
                                              attributes: ScreenplayStyle.attributes(for: block)))
            content.addScreenplayMarks(block.marks, at: start)
        }
        let range = NSRange(location: 0, length: (string as NSString).length)
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: content.string) else { return false }
        let caret = caretPosition()
        textStorage?.replaceCharacters(in: range, with: content)
        typingAttributes = ScreenplayStyle.attributes(for: list.last!.element)
        didChangeText()
        breakUndoCoalescing()
        restoreCaret(caret)
        return true
    }

    /// Changes the element of the paragraph(s) under the selection.
    func setElement(_ element: ScreenplayElement) {
        let s = string as NSString
        let para = s.paragraphRange(for: selectedRange())
        let attrs = ScreenplayStyle.attributes(for: element)
        if para.length > 0, shouldChangeText(in: para, replacementString: nil) {
            textStorage?.addAttributes(attrs, range: para)
            didChangeText()
            undoManager?.setActionName(L("screenplay.step.setElement", element.title))
        }
        typingAttributes = attrs
        if para.length == 0 { publish() }
        onCurrentElementChanged?(element)
    }

    // action: script.skrivaOchAndraTextInt
    override func insertNewline(_ sender: Any?) {
        let next = currentElement.next
        super.insertNewline(sender)
        // The new (empty) paragraph takes the conventional next element.
        let attrs = ScreenplayStyle.attributes(for: next)
        typingAttributes = attrs
        let s = string as NSString
        let para = s.paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        if para.length > 0 {
            textStorage?.addAttributes(attrs, range: para)
            // A new paragraph is a new block, even when it carries text split off the old one.
            textStorage?.removeAttribute(.screenplayLoaded, range: para)
        }
        publish()
        onCurrentElementChanged?(next)
    }

    // action: script.godtaNamnforslag, script.bytaElementtypTab16
    override func insertTab(_ sender: Any?) {
        // Tab takes the first suggested name; otherwise it changes the element.
        if let suggestion = suggestions.first {
            acceptSuggestion(suggestion)
        } else {
            setElement(currentElement.tabNext)
        }
    }

    override func insertLineBreak(_ sender: Any?) {
        // ⇧⏎: line break inside the block.
        insertText("\u{2028}", replacementRange: selectedRange())
    }

    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() } else { super.cancelOperation(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if elementShortcut(event) { return }
        super.keyDown(with: event)
    }

    /// ⌘1–⌘6 set the element while typing. The views get a key equivalent before the main
    /// menu, so this has to answer here: otherwise the menu's ⌘1–⌘6 switch the project mode
    /// and ⌘3 would leave the script for the shot list.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, elementShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    // action: script.bytaElementtypTab16
    /// Format › Element and the palette (`ScreenplayElementAction`).
    @objc func setElementFromMenu(_ sender: Any?) {
        if let sender = sender as? ScreenplayElementAction.Sender { setElement(sender.element) }
    }

    // While the text has the keys, ⌘1–⌘6 are its elements and the modes' items show no key.
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { ScriptTextFocus.shared.isFocused = true }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { ScriptTextFocus.shared.isFocused = false }
        return resigned
    }

    // action: script.bytaElementtypTab16
    private func elementShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...6).contains(digit) else { return false }
        setElement(ScreenplayElement.allCases[digit - 1])
        return true
    }
}

/// SwiftUI wrapper: a paper-like column centred in a scroll view.
struct ScreenplayEditor: NSViewRepresentable {
    let session: ScreenplaySession
    @Binding var currentElement: ScreenplayElement
    @Binding var textView: ScreenplayTextView?
    var showsPageBreaks = true
    var typewriterMode = false
    var autocomplete = ScreenplayAutocompleteData()
    @Binding var suggestions: [String]
    /// Esc in the editor (leaves focus mode); `nil` keeps the text view's own Esc.
    var onEscape: (() -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PageFittingScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        // The page and its surroundings follow the window's appearance, which is always dark:
        // a dark page with light text, never a white sheet in a dark room. (The
        // light branch is what a light window would give.)
        scroll.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.10, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        }
        // TextKit 1: headings, cues and transitions are drawn in capitals by swapping glyphs
        // (`ScreenplayCapitalsGlyphs`); the page breaks already read the layout manager.
        let tv = ScreenplayTextView(usingTextLayoutManager: false)
        tv.layoutManager?.delegate = ScreenplayCapitalsGlyphs.shared
        tv.isRichText = true
        tv.allowsUndo = true
        tv.drawsBackground = true
        tv.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.16, alpha: 1) : .white
        }
        tv.insertionPointColor = .textColor
        NSColor.applySparkLinks(to: tv)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.textContainerInset = NSSize(width: 72, height: 72)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: ScreenplayStyle.columnWidth, height: .greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: ScreenplayStyle.columnWidth + 144, height: 0)
        tv.maxSize = NSSize(width: ScreenplayStyle.columnWidth + 144, height: .greatestFiniteMagnitude)
        tv.frame = NSRect(x: 0, y: 0, width: ScreenplayStyle.columnWidth + 144, height: 800)
        tv.script = session
        tv.load(session.blocks)
        tv.isEditable = session.canEdit
        tv.setAccessibilityRole(.textArea)
        tv.setAccessibilityLabel(L("screenplay.editor.spoken"))
        tv.onBlocksChanged = { [weak session] blocks in session?.edit(blocks) }
        tv.onCurrentElementChanged = { element in
            DispatchQueue.main.async { if currentElement != element { currentElement = element } }
        }
        tv.onSuggestionsChanged = { list in
            DispatchQueue.main.async { if suggestions != list { suggestions = list } }
        }
        apply(to: tv)
        let clip = CenteringClipView()
        clip.documentView = tv
        clip.drawsBackground = false
        scroll.contentView = clip
        context.coordinator.revision = session.remoteRevision
        // What a tool replaced before the editor opened is in the text already: no step for it.
        context.coordinator.replacement = session.replacement?.id
        DispatchQueue.main.async { textView = tv }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? ScreenplayTextView else { return }
        tv.isEditable = session.canEdit
        apply(to: tv)
        tv.script = session
        if context.coordinator.revision != session.remoteRevision {
            context.coordinator.revision = session.remoteRevision
            tv.load(session.blocks)
        }
        // A tool's new text (`ScreenplaySession.replaceAll`): one named step in the script's
        // history, after this update (the text view's change publishes to the session).
        if let replacement = session.replacement, context.coordinator.replacement != replacement.id {
            context.coordinator.replacement = replacement.id
            let session = session
            DispatchQueue.main.async {
                guard tv.currentBlocks() != replacement.blocks else { return }
                if !tv.replaceDocument(with: replacement.blocks, actionName: replacement.name) { tv.load(session.blocks) }
            }
        }
    }

    private func apply(to tv: ScreenplayTextView) {
        tv.showsPageBreaks = showsPageBreaks
        tv.typewriterMode = typewriterMode
        tv.autocomplete = autocomplete
        tv.onEscape = onEscape
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var revision = -1
        var replacement: UUID?
    }
}

/// Shows the whole width of the page: when the editor is narrower than the page (a small
/// window with the inspector open) the page first gives up side margin and is then scaled
/// down, instead of being cut off at the right edge. The text column keeps its width, so
/// lines break exactly as on the full page. Never scales up.
final class PageFittingScrollView: NSScrollView {
    static let fullMargin: CGFloat = 72
    static let smallestMargin: CGFloat = 20

    override func layout() {
        // Refitting (and the inspector sliding in beside the editor) must not move the text:
        // the line at the top stays at the top.
        let top = contentView.bounds.origin.y
        super.layout()
        fitPage()
        if abs(contentView.bounds.origin.y - top) > 0.5 {
            contentView.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: top))
            reflectScrolledClipView(contentView)
        }
    }

    private func fitPage() {
        guard let page = documentView as? NSTextView else { return }
        let scrollerWidth = verticalScroller.map { $0.scrollerStyle == .legacy ? $0.frame.width : 0 } ?? 0
        let available = bounds.width - scrollerWidth
        guard available > 0 else { return }
        let column = ScreenplayStyle.columnWidth
        let margin = min(Self.fullMargin, max(Self.smallestMargin, ((available - column) / 2).rounded(.down)))
        if abs(page.textContainerInset.width - margin) > 0.5 {
            let width = column + 2 * margin
            page.textContainerInset = NSSize(width: margin, height: Self.fullMargin)
            page.minSize = NSSize(width: width, height: 0)
            page.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            page.setFrameSize(NSSize(width: width, height: page.frame.height))
        }
        let fit = min(1, max(0.5, available / (column + 2 * margin)))
        if abs(magnification - fit) > 0.005 {
            allowsMagnification = true
            magnification = fit
            allowsMagnification = false   // no pinch zoom; the fit is automatic
        }
    }
}

/// Keeps the page centred horizontally when the window is wider than the page.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        if let doc = documentView, rect.width > doc.frame.width {
            rect.origin.x = (doc.frame.width - rect.width) / 2
        }
        return rect
    }
}

/// Lets tools outside the editor (the stash in Manusverktyg) read the editor selection and
/// insert at it. Edits go through the text view's normal editing path, so they are undoable
/// and reach the live `ScreenplaySession` like typing.
@MainActor @Observable
final class ScreenplayEditorCursor {
    @ObservationIgnored private weak var textView: ScreenplayTextView?
    /// Latest selection in block terms; `nil` without an editor.
    private(set) var selection: ScreenplaySelection?

    func attach(_ textView: ScreenplayTextView?) {
        self.textView = textView
        textView?.onSelectionChanged = { [weak self] in
            // Selection changes also happen while SwiftUI updates the editor; publish after.
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        selection = textView?.screenplaySelection
    }

    var isAvailable: Bool { textView != nil }
    var canInsert: Bool { textView?.isEditable == true }
    var hasSelection: Bool { selection.map { !$0.isEmpty } ?? false }

    /// The selected text as blocks (empty without a selection).
    func selectedBlocks() -> [ScreenplayBlock] {
        guard let textView else { return [] }
        return ScreenplayInsertion.selectedBlocks(in: textView.currentBlocks(), selection: textView.screenplaySelection)
    }

    /// Heading of the scene the caret is in ("" before the first heading or without an editor).
    var sceneHeading: String {
        guard let textView else { return "" }
        return ScreenplayInsertion.sceneHeading(in: textView.currentBlocks(), at: textView.screenplaySelection.start)
    }

    /// Replaces the selection (or inserts at the caret) as one step named `actionName`. False
    /// without an editable editor.
    @discardableResult
    func insert(_ blocks: [ScreenplayBlock], actionName: String) -> Bool {
        defer { refresh() }
        return textView?.replaceSelection(with: blocks, actionName: actionName) ?? false
    }

    /// Selects a passage (block index, range in the block) and scrolls to it.
    func reveal(block: Int, range: NSRange) {
        textView?.select(block: block, range: range)
        refresh()
    }

    /// The whole script as the editor has it now.
    var blocks: [ScreenplayBlock] { textView?.currentBlocks() ?? [] }

    /// Replaces the whole text in one undoable edit named `actionName`. False without an
    /// editable editor.
    @discardableResult
    func replaceDocument(with blocks: [ScreenplayBlock], actionName: String) -> Bool {
        defer { refresh() }
        return textView?.replaceDocument(with: blocks, actionName: actionName) ?? false
    }

    /// Deletes the selected text (one step: "Klipp ut").
    @discardableResult
    func deleteSelection() -> Bool {
        guard hasSelection else { return false }
        return insert([], actionName: L("screenplay.step.cut"))
    }
}
