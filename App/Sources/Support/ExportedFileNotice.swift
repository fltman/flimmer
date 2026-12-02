import SwiftUI
import AppKit
import SparkKit

/// Said when an export is done: "Exporterade film.mov." with the button Visa i Finder / Show in
/// Finder. Flimmer never brings another app forward by itself (the owner's rule
/// the animatic export activated Finder when it was done): Finder opens only when the user
/// presses the button. `DirectActivationTests` (SparkKit) keeps every other activation behind a
/// press too.
struct ExportedFileNotice: View {
    let file: URL
    var close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            StatusLabel(.success, L("export.done", file.lastPathComponent))
                .font(.callout)
                .lineLimit(2)
            Button(L("export.showInFinder")) {
                // activation: the user's press
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
            .help(L("export.showInFinder.help"))
            .accessibilityIdentifier("export.showInFinder")
            if let close {
                Button(L("common.close"), systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(L("common.close"))
            }
        }
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("export.done")
    }
}
