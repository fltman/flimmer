import SwiftUI
import SparkKit

/// Which films of the last upload are HDR (HLG or PQ, as the server read them): they are shown
/// and rendered in SDR (SparkKit `HDRVideo`). Above the project, beside `UploadFailureNotice`,
/// until it is closed or the next upload starts; said to VoiceOver once. Never a dialog.
struct UploadHDRNotice: View {
    let session: ProjectSession
    /// `ServerInfo.hdrToSdr`: false on a server whose ffmpeg cannot tone-map (the film is flat).
    let serverToneMaps: Bool?

    static func text(_ names: [String], serverToneMaps: Bool?) -> String {
        let list = Localization.list(names)
        return serverToneMaps == false ? L("hdr.upload.flat", count: names.count, list) : L("hdr.upload", count: names.count, list)
    }

    var body: some View {
        let names = session.uploadedHDR
        Group {
            if !names.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    StatusLabel(.info, Self.text(names, serverToneMaps: serverToneMaps))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("project.uploadHDR.text")
                    Spacer(minLength: 8)
                    NoticeCloseButton(help: L("common.close"), spoken: L("hdr.upload.close.spoken"),
                                      identifier: "project.uploadHDR.dismiss") { session.dismissUploadedHDR() }
                }
                .controlSize(.small)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("project.uploadHDR")
            }
        }
        .onChange(of: names.count) { old, new in
            if new > old { AccessibilityNotification.Announcement(Self.text(names, serverToneMaps: serverToneMaps)).post() }
        }
    }
}
