import AppKit
import SparkKit
import UniformTypeIdentifiers

/// Screenplay PDF in industry layout: US Letter, Courier 12 pt, 1.5" left and 1" other margins,
/// a title page, and the page number top right from page 2 on. Always black on white, whatever
/// the app's appearance.
@MainActor
enum ScreenplayPDF {
    static let pageSize = CGSize(width: 612, height: 792)
    static let left: CGFloat = 108, top: CGFloat = 72, bottom: CGFloat = 72

    static func render(_ blocks: [ScreenplayBlock], title: String) -> Data {
        let storage = NSTextStorage(attributedString: attributed(blocks, title: title))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let containerSize = CGSize(width: ScreenplayStyle.columnWidth, height: pageSize.height - top - bottom)
        var containers: [NSTextContainer] = []
        // One container per page until everything is laid out (a form feed ends the title page).
        repeat {
            let container = NSTextContainer(size: containerSize)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            containers.append(container)
            layout.ensureLayout(for: container)
        } while NSMaxRange(layout.glyphRange(for: containers.last!)) < layout.numberOfGlyphs && containers.count < 2000

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle as String: title] as CFDictionary) else {
            return Data()
        }
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: ScreenplayStyle.font, .foregroundColor: NSColor.black]
        for (index, container) in containers.enumerated() {
            let glyphs = layout.glyphRange(for: container)
            if index > 0, glyphs.length == 0 { continue }
            pdf.beginPDFPage(nil)
            pdf.translateBy(x: 0, y: pageSize.height)
            pdf.scaleBy(x: 1, y: -1)
            let ns = NSGraphicsContext(cgContext: pdf, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            layout.drawBackground(forGlyphRange: glyphs, at: CGPoint(x: left, y: top))
            layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: left, y: top))
            // The title page is not numbered; the first script page is page 1 and unnumbered too.
            if index >= 2 {
                let number = NSAttributedString(string: "\(index).", attributes: numberAttrs)
                number.draw(at: CGPoint(x: pageSize.width - 72 - number.size().width, y: 36))
            }
            NSGraphicsContext.restoreGraphicsState()
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return data as Data
    }

    private static func attributed(_ blocks: [ScreenplayBlock], title: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        // Title page: the title a third down, centred.
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.alignment = .center
        titleStyle.paragraphSpacingBefore = 216
        let bold = NSFontManager.shared.convert(ScreenplayStyle.font, toHaveTrait: .boldFontMask)
        out.append(NSAttributedString(string: title.uppercased() + "\n\u{000C}",
                                      attributes: [.font: bold, .paragraphStyle: titleStyle, .foregroundColor: NSColor.black]))
        for (i, block) in blocks.enumerated() {
            var attrs = ScreenplayStyle.attributes(for: block.element)
            attrs[.foregroundColor] = NSColor.black
            attrs[.screenplayElement] = nil
            var text = block.text
            switch block.element {
            case .sceneHeading, .character, .transition: text = text.uppercased()
            case .parenthetical:
                let t = text.trimmingCharacters(in: .whitespaces)
                text = t.hasPrefix("(") && t.hasSuffix(")") ? t : "(\(t))"
            default: break
            }
            // The first block on the page needs no space above it.
            if i == 0, let p = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                p.paragraphSpacingBefore = 0
                attrs[.paragraphStyle] = p
            }
            let start = out.length
            out.append(NSAttributedString(string: text.replacingOccurrences(of: "\n", with: "\u{2028}") + (i < blocks.count - 1 ? "\n" : ""),
                                          attributes: attrs))
            ScreenplayPDFMarks.apply(block, writtenAs: text, to: out, at: start)
        }
        return out
    }
}

/// Saving a script as a file.
@MainActor
enum ScreenplayFileExport {
    static func type(for format: ScreenplayExport.Format) -> UTType {
        switch format {
        case .fountain: UTType(filenameExtension: "fountain", conformingTo: .plainText) ?? .plainText
        case .fdx: UTType(filenameExtension: "fdx", conformingTo: .xml) ?? .xml
        case .pdf: .pdf
        }
    }

    /// Asks where to save and writes the file; nil when cancelled.
    static func export(_ blocks: [ScreenplayBlock], title: String, format: ScreenplayExport.Format) throws -> URL? {
        let data = ScreenplayExport.data(blocks, title: title, format: format) ?? ScreenplayPDF.render(blocks, title: title)
        return try FilePanels.save(data, suggestedName: ScreenplayExport.fileName(for: title, format: format), type: type(for: format))
    }
}
