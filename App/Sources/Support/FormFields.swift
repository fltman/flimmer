import SwiftUI
import SparkKit

/// `.labelsHidden()` hides a field's title from the eye only: VoiceOver still reads it as the
/// field's label. A field with a hidden title therefore never sets `.accessibilityLabel` as well,
/// or VoiceOver reads both ("Adress, Adress"); the title is the spoken name
/// (`AccessibilityLabelSourceTests`).
///
/// A labelled single-line field for grouped forms: label on the left, a bordered field on the
/// right – so an empty field never reads as a static row label.
struct FormTextField: View {
    let label: String
    @Binding var text: String
    var prompt: String?
    /// Maximum width of the field; `nil` fills the row.
    var width: CGFloat? = 280
    /// What a script finds the field by.
    var identifier: String?

    init(_ label: String, text: Binding<String>, prompt: String? = nil, width: CGFloat? = 280, identifier: String? = nil) {
        self.identifier = identifier
        self.label = label
        self._text = text
        self.prompt = prompt
        self.width = width
    }

    var body: some View {
        LabeledContent(label) {
            TextField(label, text: $text, prompt: prompt.map { Text($0) })
                .followsAccessibilityValue($text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: width ?? .infinity)
                .accessibilityIdentifier(identifier ?? "")
        }
    }
}

/// A labelled numeric field (seconds, amounts) with a narrow bordered field and optional unit.
struct FormNumberField<F: ParseableFormatStyle>: View where F.FormatOutput == String {
    let label: String
    @Binding var value: F.FormatInput?
    let format: F
    var unit: String?
    var width: CGFloat = 80

    init(_ label: String, value: Binding<F.FormatInput?>, format: F, unit: String? = nil, width: CGFloat = 80) {
        self.label = label
        self._value = value
        self.format = format
        self.unit = unit
        self.width = width
    }

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                TextField(label, value: $value, format: format)
                    .followsAccessibilityValue()
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
        }
    }
}

/// A bordered multi-line editor for long text, with the label above it.
/// Pass `label: nil` when a `Section` header already names the field.
struct FormTextArea: View {
    let label: String?
    @Binding var text: String
    var prompt: String?
    var lines: ClosedRange<Int> = 3...8
    /// Used for accessibility when `label` is nil.
    var accessibilityName: String?

    init(_ label: String?, text: Binding<String>, prompt: String? = nil, lines: ClosedRange<Int> = 3...8,
         accessibilityName: String? = nil) {
        self.label = label
        self._text = text
        self.prompt = prompt
        self.lines = lines
        self.accessibilityName = accessibilityName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The field's own (hidden) title is its spoken name: the text above is for the eye.
            if let label { Text(label).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true) }
            TextField(label ?? accessibilityName ?? "", text: $text, prompt: prompt.map { Text($0) }, axis: .vertical)
                .followsAccessibilityValue($text)
                .labelsHidden()
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
        }
    }
}

extension View {
    /// The bordered look of `FormTextArea` for a `TextEditor` or a custom editor.
    func editorBorder(cornerRadius: CGFloat = 6) -> some View {
        self
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color(nsColor: .separatorColor)) }
    }
}
