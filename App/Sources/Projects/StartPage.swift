import SwiftUI
import SparkKit

/// What the detail column shows when no project is open: the workspace's recent projects as
/// cards, the two ways to start a new one and, for a workspace without projects, a short
/// welcome that says what to do first. Everything it shows is already loaded by
/// `ProjectBrowserView`; the page itself asks the server for nothing.
struct StartPage: View {
    let userName: String?
    let workspaceName: String?
    /// Most recently opened first.
    let projects: [Project]
    /// Set while the list comes from the offline cache.
    let offlineNotice: String?
    /// Whether the workspace has an API key of its own; nil when that isn't known.
    let hasAPIKey: Bool?
    let resolveURL: (String) -> URL?
    let open: (Project) -> Void
    let rename: (Project) -> Void
    let newProject: () -> Void
    let fromTemplate: () -> Void
    let openAPIKeys: () -> Void
    /// What the user's role in the workspace lets the page offer (`WorkspaceAccess.startOffer`):
    /// a reader is not shown "Nytt projekt" or the box about API keys.
    var offer = WorkspaceAccess.startOffer(role: nil)
    /// Arbetsyta totals and the latest activity, loaded by the browser (free calls); the page
    /// works without them.
    var stats: AnalyticsOverview? = nil
    var recentActivity: [ActivityEntry] = []

    /// The sidebar has every project; the page shows the ones you are likely to want.
    private static let cardLimit = 9
    private static let columns = [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if projects.isEmpty { welcome } else { overview }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("start.page")
    }

    // MARK: With projects

    @ViewBuilder
    private var overview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greeting).font(.largeTitle.bold())
            Text([workspaceName, L("start.projectCount", count: projects.count)].compactMap(\.self).joined(separator: " · "))
                .font(.title3).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)

        if offer.newProject {
            HStack(spacing: 10) {
                // action: sheets.startsidanNyttProjekt
                Button(action: newProject) { Label(L("project.new"), systemImage: "plus").padding(.horizontal, 4) }
                    .sparkProminentButton()
                    .accessibilityIdentifier("start.newProject")
                // action: sheets.startsidanFranMall
                Button(action: fromTemplate) { Label(L("project.fromTemplate"), systemImage: "rectangle.stack.badge.plus").padding(.horizontal, 4) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("start.fromTemplate")
            }
            .controlSize(.extraLarge)
        }
        if offer.readerNote { readerNote }

        if let offlineNotice { offlineBanner(offlineNotice) }
        if offer.keyNotice, hasAPIKey == false { apiKeyNotice(compact: true) }

        if let stats { statsRow(stats) }

        VStack(alignment: .leading, spacing: 12) {
            Text(L("start.recentProjects")).font(.headline).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 16) {
                ForEach(projects.prefix(Self.cardLimit)) { project in
                    ProjectCard(project: project, thumbnail: (project.thumbnailUrl ?? ProjectThumbnail.remembered(for: project.id)).flatMap(resolveURL),
                                open: { open(project) }, rename: { rename(project) })
                }
            }
            if projects.count > Self.cardLimit {
                Text(L("start.allInList", count: projects.count))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }

        if !recentActivity.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("start.recentActivity")).font(.headline).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(recentActivity) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.userName).fontWeight(.semibold)
                        Text(ActivityFormatter.describe(entry)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(entry.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.tertiary)
                    }
                    .font(.callout)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("start.activity")
        }
    }

    private func statsRow(_ stats: AnalyticsOverview) -> some View {
        HStack(spacing: 12) {
            statTile(L("start.stat.projects"), "\(projects.count)", "film.stack")
            statTile(L("start.stat.assets"), "\(stats.totalAssets)", "photo.stack")
            statTile(L("start.stat.generations"), "\(stats.totalGenerations)", "sparkles")
            statTile(L("start.stat.week"), "\(stats.generationsThisWeek)", "calendar")
        }
        .frame(maxWidth: 820)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("start.stats")
    }

    private func statTile(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .accessibilityElement(children: .combine)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let phrase = switch hour {
        case 5..<10: L("start.greeting.morning")
        case 10..<18: L("start.greeting.day")
        case 18..<23: L("start.greeting.evening")
        default: L("start.greeting.day")
        }
        guard let first = userName?.split(separator: " ").first else { return phrase }
        return L("start.greeting.named", phrase, String(first))
    }

    // MARK: Empty workspace

    @ViewBuilder
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The icon stands still; the glow behind it breathes (`BreathingAppIcon`, hidden from accessibility).
            BreathingAppIcon(size: 64)
                .padding(.bottom, 6)
            Text(L("mode.welcome.title")).font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(workspaceName.map { L("start.welcome.text.inWorkspace", $0) } ?? L("start.welcome.text"))
                .font(.title3).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 620, alignment: .leading)
        }

        if let offlineNotice { offlineBanner(offlineNotice) }
        if offer.readerNote { readerNote }

        if offer.newProject {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("start.beginHere")).font(.headline).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 16) {
                // action: sheets.startsidanNyttProjekt
                StartChoice(icon: "plus", title: L("project.new"),
                            text: L("start.choice.new.text"),
                            prominent: true, action: newProject)
                    .accessibilityIdentifier("start.newProject")
                // action: sheets.startsidanFranMall
                StartChoice(icon: "rectangle.stack.badge.plus", title: L("project.fromTemplate"),
                            text: L("start.choice.template.text"),
                            prominent: false, action: fromTemplate)
                    .accessibilityIdentifier("start.fromTemplate")
            }
            .frame(maxWidth: 720)
        }
        }

        if offer.keyNotice, hasAPIKey != true { apiKeyNotice(compact: false) }
    }

    /// For a reader of the workspace: what they can do here, where "Nytt projekt" would be.
    private var readerNote: some View {
        Label(L("start.reader.note"), systemImage: "eye")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 720, alignment: .leading)
            .accessibilityIdentifier("start.readerNote")
    }

    // MARK: Notices

    /// Under the welcome it is a step of its own; above the project cards it is one quiet row.
    private func apiKeyNotice(compact: Bool) -> some View {
        HStack(alignment: compact ? .center : .top, spacing: 12) {
            Image(systemName: "key.horizontal")
                .font(.title3).foregroundStyle(Color.sparkAccent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("start.key.title")).font(.headline)
                Text(compact
                     ? L("start.key.text.compact", KeyPlace.text)
                     : L("start.key.text", KeyPlace.text))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !compact { apiKeyButton.padding(.top, 6) }
            }
            Spacer(minLength: 8)
            if compact { apiKeyButton }
        }
        .padding(compact ? 12 : 16)
        .frame(maxWidth: 720, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
    }

    private var apiKeyButton: some View {
        // action: sheets.startsidanApiNycklar
        Button(L("start.key.open"), action: openAPIKeys)
            .accessibilityIdentifier("start.apiKeys")
    }

    private func offlineBanner(_ text: String) -> some View {
        StatusBanner(.warning, text, subjectSymbol: "wifi.slash", fillsWidth: false) {
            // Nothing answers: usually the user's own server isn't running.
            SparkLink(FlimmerLinks.runningServerTitle, destination: FlimmerLinks.runningServerManual)
                .font(.callout)
                .accessibilityIdentifier("start.serverHelp")
        }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("start.offline")
    }
}

/// One of the two big first steps on the welcome page.
private struct StartChoice: View {
    let icon: String
    let title: String
    let text: String
    let prominent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        // action: sheets.startsidanNyttProjekt, sheets.startsidanFranMall
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(Color.sparkAccent))
                    .frame(width: 40, height: 40)
                    .background(prominent ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(Color.sparkAccent.opacity(0.14)), in: .rect(cornerRadius: 10))
                Text(title).font(.title3.weight(.semibold))
                Text(text).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(.background.secondary, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hovering ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.separator), lineWidth: hovering ? 1.5 : 1))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A project on the start page: thumbnail (or its initial), name and when it last changed.
private struct ProjectCard: View {
    let project: Project
    let thumbnail: URL?
    let open: () -> Void
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        // action: sheets.startsidanOppna
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                thumbnailView
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(project.name).font(.headline).lineLimit(1)
                        if let role = project.myRole {
                            Text(role == .viewer ? L("project.role.viewer") : role == .owner ? L("project.role.owner") : L("project.role.editor"))
                                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(.quaternary, in: .capsule)
                        }
                    }
                    if let d = project.description, !d.isEmpty {
                        Text(d).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Text(L("project.changed", project.updatedAt.formatted(.relative(presentation: .named))))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.background.secondary)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(hovering ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.separator), lineWidth: hovering ? 1.5 : 1))
            .shadow(color: .black.opacity(hovering ? 0.14 : 0.05), radius: hovering ? 8 : 3, y: hovering ? 3 : 1)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            // action: sheets.startsidanOppna
            Button(L("common.open"), systemImage: "arrow.up.forward.square", action: open)
            // action: sheets.startsidanBytNamn
            Button(L("common.rename"), systemImage: "pencil", action: rename)
                .disabled(project.myRole == .viewer)
        }
        // On the button itself (not a replacement element), so VoiceOver and automation can press it.
        .accessibilityLabel(L("project.open.spoken", project.name))
        .accessibilityValue(L("project.changed", project.updatedAt.formatted(.relative(presentation: .named))))
        .accessibilityIdentifier("start.project.\(project.id)")
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let thumbnail {
            AsyncImage(url: thumbnail) { phase in
                if let image = phase.image {
                    // The overlay keeps a wide image from stretching the card.
                    Color.clear.overlay { image.resizable().scaledToFill() }
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    /// The project's initial on a quiet indigo field, as in the web app.
    private var placeholder: some View {
        ZStack {
            Rectangle().fill(Color.sparkAccent.opacity(0.10))
            Text(project.name.first(where: \.isLetter).map { String($0).uppercased() } ?? "•")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Color.sparkAccent)
                .frame(width: 44, height: 44)
                .background(Color.sparkAccent.opacity(0.18), in: .rect(cornerRadius: 11))
        }
    }
}

/// The server rarely has a thumbnail for a project, so the app remembers one itself: the
/// first image on the canvas, noted each time the project is opened on this Mac.
enum ProjectThumbnail {
    private static func key(_ projectId: Project.ID) -> String { "projectThumbnail.\(projectId)" }

    static func remembered(for projectId: Project.ID) -> String? {
        UserDefaults.standard.string(forKey: key(projectId))
    }

    static func remember(from nodes: [CanvasNode], for projectId: Project.ID) {
        // The image nearest the top left: where a board usually starts.
        let first = nodes.filter { $0.type == .image && $0.url != nil }
            .min { ($0.y, $0.x) < ($1.y, $1.x) }
        if let url = first?.url {
            UserDefaults.standard.set(url, forKey: key(projectId))
        } else {
            UserDefaults.standard.removeObject(forKey: key(projectId))
        }
    }
}
