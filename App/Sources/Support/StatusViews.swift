import SwiftUI
import AppKit
import SparkKit

// The one place a state gets its colour and its symbol (SparkKit `StatusKind`
// the series' shared rules). Every view that shows an error, a warning, a note, a
// success or something going on uses one of these, so no view can pick a colour or a symbol of
// its own: Tools/check-strings.py (rule 8) fails a loose `.red`, `.orange`, `.yellow` or
// `.green` anywhere else, and the triangle or the octagon used for anything but its state.
//
// The colour is on the SYMBOL (3:1); the TEXT is in the label colour. A screen reader gets the
// state as a word first ("Fel: …"), unless the text already opens with it.

extension StatusKind {
    /// The state's colour: for a symbol, a dot, a thin line. Not for text.
    var color: Color { Color(colorAssetName) }
    var nsColor: NSColor { NSColor(named: colorAssetName) ?? .labelColor }

    /// A band's background: the colour as a tint over a fixed base, opaque (`StatusKind.Band`).
    var bandBackground: Color {
        let status = nsColor
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let band = dark ? StatusKind.darkBand : StatusKind.lightBand
            let base = NSColor(hex: band.baseHex) ?? (dark ? .black : .white)
            return base.blended(withFraction: band.alpha, of: status.resolved(for: appearance).usingColorSpace(.sRGB) ?? status) ?? base
        })
    }

    /// Behind label-coloured text in a mark, or a row that is in this state.
    var wash: Color { color.opacity(StatusKind.chipAlpha) }
}

/// The state's symbol in the state's colour; a small progress indicator for `.progress`.
/// Without `label` it is decoration beside words that say the same (hidden from assistive
/// apps); with one it stands alone, and the label is its help and what a screen reader says,
/// with the state as a word first.
struct StatusSymbol: View {
    let kind: StatusKind
    var label: String?

    init(_ kind: StatusKind, label: String? = nil) {
        self.kind = kind
        self.label = label
    }

    var body: some View {
        Group {
            if let symbol = kind.symbolName {
                Image(systemName: symbol).foregroundStyle(kind.color)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .modifier(StatusSpoken(kind: kind, label: label))
    }
}

private struct StatusSpoken: ViewModifier {
    let kind: StatusKind
    let label: String?

    func body(content: Content) -> some View {
        if let label {
            content
                .help(label)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(kind.spoken(label))
        } else {
            content.accessibilityHidden(true)
        }
    }
}

/// A line that says a state: the symbol in the state's colour, the text in the label colour.
/// One element for assistive apps, read with the state first. The font is the caller's.
struct StatusLabel: View {
    let kind: StatusKind
    let text: String
    /// False for a line that is a detail under something else: secondary label colour.
    var prominent = true
    /// Instead of the state's own symbol where the words say the state and the symbol says the
    /// subject (`wifi.slash`, `key.slash`, `lock.fill`). Drawn in the state's colour.
    var symbol: String?

    init(_ kind: StatusKind, _ text: String, prominent: Bool = true, symbol: String? = nil) {
        self.kind = kind
        self.text = text
        self.prominent = prominent
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(verbatim: text).foregroundStyle(prominent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        } icon: {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(kind.color).accessibilityHidden(true)
            } else {
                StatusSymbol(kind)
            }
        }
        // One static text for assistive apps (and for a pass that looks for the row by its identifier).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.spoken(text))
        .accessibilityAddTraits(.isStaticText)
    }
}

/// A band across a surface (offline, an old server, a missing key, unsaved work): the symbol in
/// the state's colour, the text in the label colour, and room for the band's buttons. The
/// background is the state's tint, opaque, so a filled accent button on it keeps 3:1.
struct StatusBanner<Actions: View>: View {
    let kind: StatusKind
    let text: String
    /// 0: a band from edge to edge (under a toolbar), with a line under it instead of a frame.
    var cornerRadius: CGFloat = 8
    /// Instead of the state's own symbol where the word already says the state and the symbol
    /// says the subject (`wifi.slash`, `key.slash`, `lock.fill`). Drawn in the state's colour.
    var subjectSymbol: String?
    /// False: the band is as wide as its content.
    var fillsWidth = true
    /// The text's own identifier (the band's is the caller's, after `.accessibilityElement(children: .contain)`).
    var textIdentifier: String?
    @ViewBuilder var actions: () -> Actions

    init(_ kind: StatusKind, _ text: String, cornerRadius: CGFloat = 8, subjectSymbol: String? = nil, fillsWidth: Bool = true,
         textIdentifier: String? = nil, @ViewBuilder actions: @escaping () -> Actions) {
        self.kind = kind
        self.text = text
        self.cornerRadius = cornerRadius
        self.subjectSymbol = subjectSymbol
        self.fillsWidth = fillsWidth
        self.textIdentifier = textIdentifier
        self.actions = actions
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if let subjectSymbol {
                    Image(systemName: subjectSymbol).foregroundStyle(kind.color)
                } else {
                    StatusSymbol(kind)
                }
            }
            .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
                .accessibilityLabel(kind.spoken(text))
                .accessibilityIdentifier(textIdentifier ?? "")
            actions()
        }
        .padding(.horizontal, cornerRadius == 0 ? 14 : 10).padding(.vertical, 7)
        .background(kind.bandBackground, in: .rect(cornerRadius: cornerRadius))
        .overlay {
            if cornerRadius > 0 { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(kind.color.opacity(0.35), lineWidth: 1) }
        }
        .overlay(alignment: .bottom) {
            if cornerRadius == 0 { Rectangle().fill(kind.color.opacity(0.35)).frame(height: 1) }
        }
    }
}

extension StatusBanner where Actions == EmptyView {
    init(_ kind: StatusKind, _ text: String, cornerRadius: CGFloat = 8, subjectSymbol: String? = nil, fillsWidth: Bool = true,
         textIdentifier: String? = nil) {
        self.init(kind, text, cornerRadius: cornerRadius, subjectSymbol: subjectSymbol, fillsWidth: fillsWidth,
                  textIdentifier: textIdentifier) { EmptyView() }
    }
}

/// A mark: the state's symbol and a word in a capsule. Label-coloured text on the state's tint
/// (never white text on the state's colour, which was 1.9 to 4.0:1). On a picture: white text
/// and the dark variant of the colour on a black plate, whatever the picture is. Without a
/// kind it is a neutral mark: the word alone on grey.
///
/// `.progress` in a mark is a state something is IN ("Pågår" on a shot, a queued job in a
/// list), not work the window is doing right now, so it is a still dashed circle here and
/// never a spinner; the spinner is `StatusSymbol`'s and `StatusLabel`'s.
struct StatusChip: View {
    let kind: StatusKind?
    let text: String
    var onImage = false
    /// What a screen reader says instead of the state's word and the text.
    var spoken: String?
    @Environment(\.colorScheme) private var scheme

    /// The still symbol of a state that is going on.
    static let ongoingSymbol = "circle.dashed"

    init(_ kind: StatusKind?, _ text: String, onImage: Bool = false, spoken: String? = nil) {
        self.kind = kind
        self.text = text
        self.onImage = onImage
        self.spoken = spoken
    }

    var body: some View {
        HStack(spacing: 3) {
            if let kind {
                Image(systemName: kind.symbolName ?? Self.ongoingSymbol)
                    .foregroundStyle(kind.color)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(verbatim: text).foregroundStyle(onImage ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
        .font(.caption2.weight(.semibold))
        // One line, as wide as the word: never broken letter by letter where it is offered
        // less (on a narrow picture, five in a row): `keepsItsWidth` in SparkKit, with its test.
        .keepsItsWidth()
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(onImage ? AnyShapeStyle(.black.opacity(StatusKind.chipOnImageBlackAlpha))
                            : AnyShapeStyle(kind?.wash ?? Color.secondary.opacity(StatusKind.chipAlpha)), in: .capsule)
        .environment(\.colorScheme, onImage ? .dark : scheme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken ?? kind?.spoken(text) ?? text)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// A small dot for a state that is on or off (connected, present). Colour is never alone: on
/// is a filled dot, off is a ring, and `label` is the dot's help and what a screen reader says.
struct StatusDot: View {
    let kind: StatusKind
    var filled = true
    /// Nil where the words stand right beside the dot and the surrounding element says them.
    var label: String?
    var size: CGFloat = 8

    var body: some View {
        let dot = Group {
            if filled {
                Circle().fill(kind.color)
            } else {
                Circle().strokeBorder(kind.color, lineWidth: max(1.5, size / 4))
            }
        }
        .frame(width: size, height: size)
        if let label {
            dot.help(label).accessibilityElement(children: .ignore).accessibilityLabel(label)
        } else {
            dot.accessibilityHidden(true)
        }
    }
}

/// Whether someone is here: a filled dot for online, a half-filled one for idle, a ring for
/// offline. The form says it without the colour, and the word is the help and the spoken label.
struct PresenceDot: View {
    /// The server's word: "online", "idle", anything else is offline.
    let status: String?
    var size: CGFloat = 8
    /// The words, when the place has its own for the same state.
    var words: String?

    private var label: String {
        if let words { return words }
        return switch status {
        case "online": L("presence.status.online")
        case "idle": L("presence.status.idle")
        default: L("presence.status.offline")
        }
    }

    var body: some View {
        Group {
            switch status {
            case "online": Circle().fill(StatusKind.success.color)
            case "idle":
                Circle().strokeBorder(StatusKind.success.color, lineWidth: 1.5)
                    .background(Circle().trim(from: 0.25, to: 0.75).fill(StatusKind.success.color))
            default: Circle().strokeBorder(StatusKind.info.color, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}
