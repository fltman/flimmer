import SwiftUI
import SparkKit

/// The presence avatars as a button: a popover lists everyone online with where they are,
/// and offers to go to the project someone is working in.
struct PresenceListButton: View {
    let users: [PresenceUser]
    /// Opens a project of the arbetsyta; false when it can't be opened from here.
    var openProject: ((String) -> Bool)?
    var currentProjectId: String?
    @State private var open = false

    var body: some View {
        // action: sheets.seVilkaSomArInne
        Button { open.toggle() } label: { PresenceAvatars(users: users) }
            .buttonStyle(.plain)
            .help(L("presence.list.help"))
            .accessibilityIdentifier("presence.list")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                let online = users.filter { $0.status != "offline" }
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("presence.list.title")).font(.headline).padding(10)
                    Divider()
                    if online.isEmpty {
                        Text(L("presence.list.empty")).foregroundStyle(.secondary).padding(12)
                    } else {
                        List(online) { user in
                            HStack {
                                PresenceDot(status: user.status == "idle" ? "idle" : "online",
                                            words: user.status == "idle" ? L("presence.status.idle") : L("presence.status.active"))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(user.userName)
                                    if let page = user.currentPageLabel ?? user.currentPage {
                                        Text(page).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                Spacer()
                                if let id = user.currentPage.flatMap(ProjectLink.projectId(in:)), id != currentProjectId,
                                   let openProject {
                                    // action: sheets.gaDit
                                    Button(L("presence.goThere")) { if openProject(id) { open = false } }
                                        .controlSize(.small)
                                        .help(L("presence.goThere.help", user.userName))
                                        .accessibilityIdentifier("presence.goTo")
                                }
                            }
                        }
                        .frame(height: min(CGFloat(online.count) * 44 + 12, 300))
                    }
                }
                .frame(width: 300)
            }
    }
}
