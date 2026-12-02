import SwiftUI
import SparkKit

/// The line above a project on a server whose owner turned on automatic image analysis
/// (`AUTO_ANALYZE_UPLOADS=true`, off by default): every image uploaded or generated is then sent
/// to the service the server names and costs money, with the price per image or "okänt pris",
/// and on whose key: the server's, or the workspace's own when its owner or an administrator
/// chose it (SparkKit `AutoAnalyzeNotice.projectLine`, from the workspace's settings). With no
/// key for it, a warning: nothing is analysed and nothing is charged. No paid dialog asks for
/// these analyses, so every member of the workspace sees it here, not only in Inställningar →
/// Server. In the shared notice area, until it is closed for this window; an upload brings the
/// warning back. Never in local mode, never from an older server.
struct AutoAnalyzeProjectNotice: View {
    let server: ServerInfo?
    let shown: Bool
    let api: APIClient
    let workspaceId: String
    /// True while the project uploads files: the warning that nothing is analysed comes back.
    let uploading: Bool
    @Binding var closed: Bool
    @State private var workspace: WorkspaceAutoAnalysis?

    static func isShown(_ shown: Bool, closed: Bool) -> Bool { shown && !closed }

    var body: some View {
        Group {
            if Self.isShown(shown, closed: closed) {
                HStack(alignment: .top, spacing: 8) {
                    StatusLabel(AutoAnalyzeNotice.projectLineWarns(workspace) ? .warning : .info,
                                AutoAnalyzeNotice.projectLine(server, workspace: workspace), symbol: "sparkle.magnifyingglass")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("project.autoAnalyze.text")
                    Spacer(minLength: 8)
                    NoticeCloseButton(help: L("common.close"), spoken: L("autoAnalyze.projectLine.close.spoken"),
                                      identifier: "project.autoAnalyze.dismiss") { closed = true }
                }
                .controlSize(.small)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("project.autoAnalyze")
            }
        }
        // Whose key, from the workspace's settings (a server from before 2026-11-20 does not say).
        .task(id: shown) {
            guard shown else { return }
            workspace = (try? await api.workspaceSettings(workspaceId))?.autoAnalysis
        }
        .onChange(of: uploading) { _, now in
            if now, AutoAnalyzeNotice.projectLineWarns(workspace) { closed = false }
        }
    }
}
