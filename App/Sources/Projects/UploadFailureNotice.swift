import SwiftUI
import SparkKit

/// What the last upload could not add, above the project in every mode: each file's name and
/// the WHOLE reason (it was a one-line subtitle, cut off after forty characters), selectable,
/// said to VoiceOver once when it appears, and there until it is closed or the next upload
/// starts. Never a dialog: nothing is blocked. The pattern is `UnreturnedEditsNotice`'s.
struct UploadFailureNotice: View {
    let session: ProjectSession

    var body: some View {
        let failures = session.uploadFailures
        Group {
            if !failures.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    StatusSymbol(.error)
                    // One static text for assistive apps, named by the headline (a selectable
                    // text never carries a label of its own: `SelectableTextGroup`).
                    SelectableTextGroup(label: failures.headline, value: failures.text, identifier: "project.uploadFailures.text") {
                        Text(failures.headline).font(.callout.weight(.semibold))
                        // Every entry in full; they scroll inside a bounded height, so a long
                        // reason or many files never take the project's room (`NoticeLines`).
                        NoticeLines(failures.items.map(\.line))
                    }
                    Spacer(minLength: 8)
                    // At least 24×24 pt to press (`NoticeCloseButton`): it was 9×9 and a click missed.
                    NoticeCloseButton(help: L("uploadFailures.close"), spoken: L("uploadFailures.close.spoken"),
                                      identifier: "project.uploadFailures.dismiss") { session.dismissUploadFailures() }
                }
                .controlSize(.small)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("project.uploadFailures")
            }
        }
        // Said once, when a failure appears or the list grows: not again when the mode changes.
        .onChange(of: failures.items.count) { old, new in
            if new > old { AccessibilityNotification.Announcement(session.uploadFailures.spoken).post() }
        }
    }
}
