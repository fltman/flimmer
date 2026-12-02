import SwiftUI
import SparkKit

/// "Requested by Jämmer": what sibling apps have asked Flimmer to change through the agent API
/// since the user last closed this (SparkKit `SiblingRequestNotices`). ONE notice in the shared
/// notice area at the top of the project window: a single change with who asked under it, or
/// several coalesced ("3 ändringar begärda av Jämmer") with the latest as a list. Never a
/// dialog, never a stack. Closed with its cross (`siblingRequest.dismiss`).
struct SiblingRequestNoticeView: View {
    let notices: SiblingRequestNotices

    var body: some View {
        Group {
            if let content = notices.content {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.left.arrow.right.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(content.headline).font(.callout.weight(.semibold))
                        if let caption = content.caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
                        if !content.lines.isEmpty {
                            // The latest changes; they scroll inside a bounded height (`NoticeLines`).
                            NoticeLines(content.lines + (content.more > 0 ? [L("siblingNotice.more", count: content.more)] : []))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(content.spoken)
                    .accessibilityIdentifier("siblingRequest.text")
                    Spacer(minLength: 8)
                    NoticeCloseButton(help: L("uploadFailures.close"), spoken: L("siblingNotice.close.spoken"),
                                      identifier: "siblingRequest.dismiss") { notices.dismiss() }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("siblingRequest.notice")
            }
        }
        // Said once each time something is added, not again when the mode changes.
        .onChange(of: notices.total) { old, new in
            if new > old, let content = notices.content { AccessibilityNotification.Announcement(content.spoken).post() }
        }
    }
}
