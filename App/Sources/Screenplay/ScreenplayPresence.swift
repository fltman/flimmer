import AppKit
import SwiftUI
import SparkKit

// Co-writers in the script: avatars in the editor's bar, and their carets and selections
// drawn over the page (an overlay view inside the text view, TextKit 1 geometry).

enum CollaboratorPalette {
    /// System colours, so they follow light and dark appearance.
    static let colors: [NSColor] = [.systemBlue, .systemPink, .systemMint, .systemGreen, .systemPurple, .systemTeal, .systemRed, .systemIndigo] // status:ok identity: a co-writer's colour

    static func color(for collaborator: ScreenplayCollaborator) -> NSColor {
        colors[collaborator.colorIndex(count: colors.count)]
    }
}

/// Small round avatars of the people in the script; the tooltip names them.
struct ScreenplayCollaboratorAvatars: View {
    let collaborators: [ScreenplayCollaborator]

    var body: some View {
        let people = ScreenplayCollaborator.people(collaborators)
        if !people.isEmpty {
            HStack(spacing: -4) {
                ForEach(people.prefix(4)) { person in
                    Text(person.initials)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(nsColor: .alternateSelectedControlTextColor))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color(nsColor: CollaboratorPalette.color(for: person))))
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .help(person.role == "viewer" ? L("screenplay.presence.reading", person.name) : L("screenplay.presence.writing", person.name))
                }
                if people.count > 4 {
                    Text("+\(people.count - 4)").font(.caption2).foregroundStyle(.secondary).padding(.leading, 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("screenplay.presence.spoken", Localization.list(people.map(\.name))))
            .accessibilityIdentifier("screenplay.collaborators")
        }
    }
}

extension ScreenplayTextView {
    /// The others' carets and selections, drawn over the text.
    func showCollaborators(_ collaborators: [ScreenplayCollaborator]) {
        let overlay = subviews.compactMap { $0 as? ScreenplayPresenceOverlay }.first ?? {
            let view = ScreenplayPresenceOverlay(frame: bounds)
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            NotificationCenter.default.addObserver(view, selector: #selector(ScreenplayPresenceOverlay.textChanged(_:)),
                                                   name: NSText.didChangeNotification, object: self)
            return view
        }()
        overlay.collaborators = collaborators.filter { $0.selection != nil }
    }
}

final class ScreenplayPresenceOverlay: NSView {
    var collaborators: [ScreenplayCollaborator] = [] {
        didSet {
            guard oldValue != collaborators else { return }
            let before = Dictionary(oldValue.map { ($0.id, $0.selection) }, uniquingKeysWith: { a, _ in a })
            let now = Date.now
            for person in collaborators where before[person.id] != person.selection { lastMoved[person.id] = now }
            needsDisplay = true
            // Hide the name again once it has been shown long enough.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.nameDuration + 0.05) { [weak self] in self?.needsDisplay = true }
        }
    }
    /// When each co-writer's caret last moved: the name shows only for a moment, so it doesn't sit on the line above.
    private var lastMoved: [ScreenplayCollaborator.ID: Date] = [:]
    private static let nameDuration: TimeInterval = 3

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the text
    override var isOpaque: Bool { false }

    @objc func textChanged(_ note: Notification) { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let tv = superview as? NSTextView, let layout = tv.layoutManager, let container = tv.textContainer,
              !collaborators.isEmpty else { return }
        let text = tv.string as NSString
        let starts = Self.paragraphStarts(text)
        let origin = tv.textContainerOrigin
        func location(_ p: ScreenplayTextPosition) -> Int? {
            guard p.block >= 0, p.block < starts.count else { return nil }
            let end = p.block + 1 < starts.count ? starts[p.block + 1] - 1 : text.length
            return min(starts[p.block] + p.offset, end)
        }
        for person in collaborators {
            guard let selection = person.selection, let a = location(selection.start), let b = location(selection.end) else { continue }
            let color = CollaboratorPalette.color(for: person)
            if b > a {
                let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: a, length: b - a), actualCharacterRange: nil)
                color.withAlphaComponent(0.22).setFill()
                layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                               in: container) { rect, _ in
                    rect.offsetBy(dx: origin.x, dy: origin.y).fill()
                }
            }
            guard let caret = Self.caretRect(at: selection.head == selection.start ? a : b, layout: layout, container: container, text: text) else { continue }
            let rect = caret.offsetBy(dx: origin.x, dy: origin.y)
            color.setFill()
            NSRect(x: rect.minX - 1, y: rect.minY, width: 2, height: rect.height).fill()
            // The name above the caret, for a moment after it moves; otherwise a small flag at its top.
            guard let moved = lastMoved[person.id], Date.now.timeIntervalSince(moved) < Self.nameDuration else {
                NSRect(x: rect.minX - 3, y: rect.minY - 2, width: 6, height: 4).fill()
                continue
            }
            let label = NSAttributedString(string: person.name, attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold), .foregroundColor: NSColor.alternateSelectedControlTextColor,
            ])
            let size = label.size()
            let tag = NSRect(x: rect.minX - 1, y: rect.minY - size.height - 2, width: size.width + 6, height: size.height + 2)
            NSBezierPath(roundedRect: tag, xRadius: 3, yRadius: 3).fill()
            label.draw(at: NSPoint(x: tag.minX + 3, y: tag.minY + 1))
        }
    }

    private static func paragraphStarts(_ s: NSString) -> [Int] {
        var starts = [0], location = 0
        while location < s.length {
            let r = s.range(of: "\n", range: NSRange(location: location, length: s.length - location))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            location = r.location + 1
        }
        return starts
    }

    /// The caret at a character location, in text container coordinates.
    private static func caretRect(at location: Int, layout: NSLayoutManager, container: NSTextContainer, text: NSString) -> NSRect? {
        guard layout.numberOfGlyphs > 0 else { return nil }
        let atEnd = location >= text.length || text.character(at: location) == 0x0A
        if atEnd, location > 0, text.character(at: location - 1) != 0x0A {
            // After the last character of a paragraph: right of that character.
            let glyph = layout.glyphIndexForCharacter(at: location - 1)
            let r = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return NSRect(x: r.maxX, y: line.minY, width: 0, height: line.height)
        }
        if location >= text.length {
            // An empty last paragraph.
            let line = layout.extraLineFragmentRect
            return line.isEmpty ? nil : NSRect(x: line.minX + container.lineFragmentPadding, y: line.minY, width: 0, height: line.height)
        }
        let glyph = layout.glyphIndexForCharacter(at: location)
        let r = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return NSRect(x: r.minX, y: line.minY, width: 0, height: line.height)
    }
}
