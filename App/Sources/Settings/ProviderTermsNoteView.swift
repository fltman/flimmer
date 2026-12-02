import SparkKit
import SwiftUI

/// What a provider does with what is sent to it, shown where its key is entered
/// (`APIProvider.termsNote`): the note, and links to the provider's own terms. VoiceOver reads
/// the note as one element that says what it is about, and each link says that it opens the browser.
struct ProviderTermsNoteView: View {
    let note: ProviderTermsNote
    /// Replaces the note's text (the links stay), for a server the note does not hold for.
    var replacement: String?
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(replacement ?? note.text)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(replacement.map { L("providerTerms.fal.spoken", $0) } ?? note.accessibilityLabel)
                .accessibilityIdentifier(identifier)
            HStack(spacing: 14) {
                ForEach(note.links) { link in
                    SparkLink(link.title, destination: link.url)
                        .font(.caption)
                        .accessibilityLabel(link.accessibilityLabel)
                        .accessibilityIdentifier("\(identifier).link.\(link.url.lastPathComponent)")
                }
            }
        }
    }
}
