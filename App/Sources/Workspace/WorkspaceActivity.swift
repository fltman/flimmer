import SwiftUI
import SparkKit

/// What the arbetsyta tells you while no project needs to be open: notifications (the bell)
/// and unread team chat per project. Owned by the project browser, one per arbetsyta, with
/// its own event socket so it keeps working whether or not a project is open.
@MainActor
@Observable
final class WorkspaceActivity {
    let workspaceId: String
    let inbox: NotificationInbox
    private(set) var unreadChat = UnreadChat()
    /// Goes up when assets of the arbetsyta went to the trash or came back (`assets:changed`),
    /// so an open asset browser reads its list again.
    private(set) var assetsRevision = 0
    /// The latest project of the arbetsyta that went to the trash or came back
    /// (`project:trashed`, `project:restored`), and a count that goes up for each, so the
    /// browser acts on every one (the same project can go twice).
    private(set) var projectTrash: (change: ProjectTrashChange, revision: Int)?
    /// Goes up when the event socket came back after a drop: a project may have gone to the
    /// trash or come back unheard, so the browser reads its list again.
    private(set) var reconnects = 0
    @ObservationIgnored private var connectedOnce = false
    @ObservationIgnored private let events: EventSocket
    @ObservationIgnored private let userId: String?

    init(api: APIClient, workspaceId: String, userId: String?) {
        self.workspaceId = workspaceId
        self.userId = userId
        inbox = NotificationInbox(api: api, workspaceId: workspaceId)
        events = EventSocket(api: api, workspaceId: workspaceId)
    }

    /// Runs until the calling task is cancelled.
    func run() async {
        let stream = events.subscribe()
        events.start()
        await inbox.load()
        for await event in stream {
            switch event {
            case .notification(let note): inbox.receive(note)
            case .teamChat(let message): unreadChat.receive(message, myUserId: userId)
            case .assetsChanged(let workspace, _, _) where workspace == workspaceId: assetsRevision += 1
            case .projectTrash(let change): projectTrash = (change, (projectTrash?.revision ?? 0) + 1)
            case .connectionChanged(true):
                await inbox.load()   // events were missed while down
                if connectedOnce { reconnects += 1 }
                connectedOnce = true
            default: break
            }
        }
        events.stop()
    }

    func stop() { events.stop() }

    /// The team chat of `projectId` is on screen (nil when it no longer is).
    func chatVisible(_ projectId: String?) { unreadChat.visibleProjectId = projectId }
}

/// Bell with unread badge; the popover lists notifications. Clicking one marks it read and
/// opens the project it is about; each can be removed.
struct InboxButton: View {
    let activity: WorkspaceActivity
    /// Opens a project of the arbetsyta; returns false when it isn't one we can open.
    var openProject: (String) -> Bool = { _ in false }
    @State private var open = false

    var body: some View {
        let inbox = activity.inbox
        // action: sheets.inkorgenLas
        Button {
            open.toggle()
        } label: {
            Image(systemName: inbox.unread > 0 ? "bell.badge" : "bell")
                .symbolRenderingMode(inbox.unread > 0 ? .multicolor : .monochrome)
        }
        .accessibilityLabel(inbox.unread > 0 ? L("inbox.spoken.unread", count: inbox.unread) : L("inbox.title"))
        .help(inbox.unread > 0 ? L("inbox.help.unread", count: inbox.unread) : L("inbox.title"))
        .accessibilityIdentifier("inbox.bell")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L("inbox.title")).font(.headline)
                    Spacer()
                    // action: sheets.inkorgenMarkeraAllaLasta
                    Button(L("inbox.markAllRead")) { Task { await inbox.markAllRead() } }
                        .disabled(inbox.unread == 0).controlSize(.small)
                        .accessibilityIdentifier("inbox.markAllRead")
                }
                .padding(10)
                Divider()
                if inbox.notifications.isEmpty {
                    ContentUnavailableView(L("inbox.empty"), systemImage: "bell.slash").frame(height: 160)
                } else {
                    // action: sheets.inkorgenLas
                    List(inbox.notifications) { note in row(note) }
                        .frame(height: 320)
                }
                if let error = inbox.lastError {
                    StatusLabel(.error, UserFacingError.message(for: error)).font(.caption).padding(8)
                }
            }
            .frame(width: 360)
        }
    }

    /// Opening a notice: it is read, and its project is shown when it names one.
    private func activate(_ note: AppNotification) {
        Task { await activity.inbox.markRead(note.id) }
        if let id = note.linkedProjectId, openProject(id) { open = false }
    }

    private func row(_ note: AppNotification) -> some View {
        HStack(alignment: .top) {
            // The words are one element (a button that opens the notice); the delete button
            // beside it stays an element of its own, so `inbox.delete` can be found and pressed.
            HStack(alignment: .top) {
                Image(systemName: note.icon).foregroundStyle(note.read ? Color.secondary : Color.sparkAccent).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title).fontWeight(note.read ? .regular : .semibold)
                    if let m = note.message, !m.isEmpty { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    Text(note.createdAt, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            // action: sheets.inkorgenOppnaStallet
            .accessibilityAction { activate(note) }
            // action: sheets.inkorgenRaderaNotis
            .accessibilityAction(named: Text(L("common.delete"))) { Task { await activity.inbox.delete(note.id) } }
            .accessibilityIdentifier("inbox.row")
            // action: sheets.inkorgenRaderaNotis
            Button(L("inbox.delete"), systemImage: "xmark") { Task { await activity.inbox.delete(note.id) } }
                .labelStyle(.iconOnlyHitTarget)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("inbox.delete"))
                .accessibilityIdentifier("inbox.delete")
        }
        .contentShape(.rect)
        // action: sheets.inkorgenOppnaStallet
        .onTapGesture { activate(note) }
        .contextMenu {
            // action: sheets.inkorgenMarkeraLast
            if !note.read { Button(L("inbox.markRead")) { Task { await activity.inbox.markRead(note.id) } } }
            // action: sheets.inkorgenRaderaNotis
            Button(L("common.delete"), role: .destructive) { Task { await activity.inbox.delete(note.id) } }
        }
    }
}
