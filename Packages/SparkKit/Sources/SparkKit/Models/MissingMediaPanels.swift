import CoreGraphics
import Foundation

// A MISSING FILE IN THE SMALL PANELS.
//
// The canvas, the lightbox, the timeline and the list of missing files say when a file is
// gone. So do the small places that show a picture, a film or a sound: the library, the shot
// list and the storyboard, the inspectors, the take picker, reference pictures, the moodboard,
// the animatic. The same two states and the same words (`MediaAvailability`):
//
//   - only the thumbnail is left: the thumbnail is shown with a discreet mark;
//   - nothing is left: the words in place of an empty or grey surface.
//
// On a small surface there is no room for words: then the sign alone is shown, and the words
// are its help text and its accessibility label. `MissingPanelMark.choose` decides, from the
// surface's size, with the canvas's own rule for when words fit (`MissingMarkLayout`), so a
// thumbnail of one size says the same thing on the canvas and in a panel.

/// How a surface of a given size says that its file is gone.
public struct MissingPanelMark: Equatable, Sendable {
    public enum Form: Equatable, Sendable {
        /// The words are shown (with the sign).
        case words
        /// The sign alone; the words are the help text and the accessibility label.
        case symbol
    }

    public var form: Form
    /// The words on the thing itself ("Originalet finns inte kvar").
    public var words: String
    /// The help text, always: the words and what can be done.
    public var help: String
    /// For VoiceOver, always.
    public var spoken: String
    /// Lines the words may take when shown.
    public var lines: Int

    /// The sign, an SF Symbol.
    public static let symbolName = StatusKind.warningSymbol
    /// Room the sign takes beside the words in a strip.
    static let signWidth: Double = 18
    /// The lowest surface that gets a strip of words under its picture.
    static let stripMinimumHeight: Double = 44

    /// `size`: the surface in points (a thumbnail, a cell, a preview).
    public static func choose(_ availability: MediaAvailability, size: CGSize) -> MissingPanelMark {
        let words = availability.mark
        let width = Double(size.width), height = Double(size.height)
        var form = Form.symbol
        var lines = 1
        switch availability {
        case .originalMissing:
            // A one-line strip along the bottom of the thumbnail, the sign before the words.
            let room = CGSize(width: max(width - signWidth, 0), height: height)
            if height >= stripMinimumHeight, MissingMarkLayout.choose(mark: words, nodeSize: room, zoom: 1, wraps: false).form == .text { form = .words }
        case .missing:
            // The words in the surface's own place, on up to three lines.
            let layout = MissingMarkLayout.choose(mark: words, nodeSize: size, zoom: 1, wraps: true)
            if layout.form == .text { form = .words; lines = layout.lines }
        }
        return MissingPanelMark(form: form, words: words, help: "\(words). \(MediaAvailability.whatToDo)", spoken: availability.spoken, lines: lines)
    }

    /// ONE form for every cell of a grid, so that cards side by side never differ.
    ///
    /// The cells of a grid with flexible columns are not all exactly as wide (212 and 218 pt in
    /// one row of the storyboard), and those widths were on either side of where the words
    /// fit: one card had the words and its neighbour the sign alone. The grid decides once,
    /// from the narrowest a cell can be: `width` is the grid's own width, `columns` and
    /// `spacing` its columns, `aspect` the picture's shape (width / height), and `slack` what
    /// a cell may be narrower than the even share.
    public struct GridForms: Equatable, Sendable {
        /// For a cell whose thumbnail is left (`originalMissing`).
        public var thumbnailOnly: Form
        /// For a cell with nothing left (`missing`).
        public var gone: Form

        public func form(for availability: MediaAvailability) -> Form {
            switch availability {
            case .originalMissing: thumbnailOnly
            case .missing: gone
            }
        }
    }

    public static func gridForms(width: CGFloat, columns: Int, spacing: CGFloat, aspect: CGFloat = 16.0 / 9.0, slack: CGFloat = 8) -> GridForms {
        let count = CGFloat(max(columns, 1))
        let cell = max(((width - spacing * (count - 1)) / count).rounded(.down) - slack, 0)
        let size = CGSize(width: cell, height: aspect > 0 ? cell / aspect : cell)
        return GridForms(thumbnailOnly: choose(.originalMissing(thumbnail: ""), size: size).form, gone: choose(.missing, size: size).form)
    }

    /// The address a panel asks for: never the missing original. `shown` is what the panel
    /// would show of a file that is there (often the thumbnail, else the original).
    public static func path(shown: String?, availability: MediaAvailability?) -> String? {
        switch availability {
        case nil: shown
        case .originalMissing(let thumbnail): thumbnail
        case .missing: nil
        }
    }
}

public extension MissingMediaIndex {
    /// A shot's own picture in a list, on the board and in the storyboard: the take it shows.
    /// The report first (it is read again while the project is open), else the take's own answer.
    func availability(ofShownTake shot: Shot) -> MediaAvailability? {
        guard let take = shot.selectedTake else { return nil }
        return availability(of: take) ?? availability(url: shot.thumbnailUrl)
    }

    /// A take in the inspector's picker.
    func availability(of take: Take) -> MediaAvailability? {
        availability(of: take.asset) ?? file(assetId: take.assetId)?.availability
    }
}
