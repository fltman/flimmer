import SwiftUI
import SparkKit

/// What "Redigera i Glimmer" and "Redigera i Jämmer" have to say ("Bilden är öppen i Glimmer.
/// Spara (⌘S) i Glimmer så blir det en ny version på canvasen."), in the notice area above the
/// project: the WHOLE sentence, wrapping. It used to be the window's subtitle, one line in the
/// title bar, cut off after "Spara (⌘S) i Glim…". Closed with its cross; a new message shows again.
struct LinkedEditMessageNotice: View {
    let message: String?
    /// A state (`StatusLabel`: no copy of the sibling's sort to open), or nil for a plain line.
    var kind: StatusKind? = nil
    /// The message the user closed: not shown again until it changes.
    @Binding var closed: String?

    /// The message to show now: nil when there is none or the user closed this very one.
    static func shown(_ message: String?, closed: String?) -> String? {
        guard let message, !message.isEmpty, message != closed else { return nil }
        return message
    }

    var body: some View {
        Group {
            if let text = Self.shown(message, closed: closed) {
                HStack(alignment: .top, spacing: 8) {
                    if let kind {
                        StatusLabel(kind, text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("project.linkedEdit.text")
                    } else {
                        Image(systemName: "link")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("project.linkedEdit.text")
                    }
                    Spacer(minLength: 8)
                    NoticeCloseButton(help: L("uploadFailures.close"), spoken: L("linkedEdit.notice.close.spoken"),
                                      identifier: "project.linkedEdit.dismiss") { closed = text }
                }
                .controlSize(.small)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("project.linkedEdit.notice")
            }
        }
        // Said once when the message changes, as the subtitle never was.
        .onChange(of: message) { _, new in
            if let new = Self.shown(new, closed: closed) { AccessibilityNotification.Announcement(new).post() }
        }
    }
}
