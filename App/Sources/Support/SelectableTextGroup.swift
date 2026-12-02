import SwiftUI

/// Selectable text with a name for assistive technologies.
///
/// Never put `.accessibilityLabel`, `.accessibilityValue` or `.accessibilityHint` on a view that
/// also has `.textSelection(.enabled)`: in a sibling app that combination sent SwiftUI into
/// endless recursion, and the app crashed, the moment VoiceOver read the text. Here the name is
/// on a group around the text, and the group is one element: the selectable text inside is not
/// exposed on its own, so nothing reads it twice. A sighted user still selects and copies it.
/// `SelectableTextLabelTests` fails if the combination comes back anywhere in the app's sources.
///
/// The group is exposed as static text whose content is "name: text". Measured on macOS 27
/// (2026-11-16, a read through the accessibility API): an element with the static-text trait
/// shows its `accessibilityValue` as the text and DROPS its `accessibilityLabel`, so a separate
/// label and value left the element without its name. One string keeps both.
struct SelectableTextGroup<Content: View>: View {
    let label: String
    let value: String
    var identifier: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label): \(value)")
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(identifier ?? "")
    }
}
