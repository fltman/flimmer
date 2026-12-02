import SwiftUI
import SparkKit

/// The card the sign-in view uses, for the screens before a project list exists.
private struct StartCard<Content: View>: View {
    var width: CGFloat = 420
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 18) { content }
            .padding(28)
            .frame(width: width)
            .fixedSize()
            .background(.background.secondary, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Flimmer") // i18n:ok the product name
    }
}

private struct StartCardHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 8) {
            // The icon stands still; the glow behind it breathes (`BreathingAppIcon`, hidden from accessibility).
            BreathingAppIcon(size: 72)
            Text(title).font(.title2.bold())
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - First start

/// The first-start question: "Arbeta på den här Macen" (the default) or "Anslut till en server".
/// The answer is stored and can be changed in Inställningar > Arbetssätt.
struct ModeChooserView: View {
    @Environment(AppSession.self) private var session
    @State private var choice: AppMode = .local
    @State private var isWorking = false

    var body: some View {
        StartCard {
            StartCardHeader(title: L("mode.welcome.title"), subtitle: L("mode.welcome.subtitle"))
            VStack(spacing: 10) {
                ForEach(AppMode.allCases, id: \.self) { mode in option(mode) }
            }
            // AppKit buttons on these screens: their text is their accessibility title (`TitledButton`).
            TitledButton(L("common.continue"), kind: .prominent, key: .defaultAction, identifier: "mode.continue", fillsWidth: true) {
                isWorking = true
                Task { await session.chooseMode(choice) }
            }
            .controlSize(.large)
            .disabled(isWorking)
            .overlay(alignment: .trailing) { if isWorking { ProgressView().controlSize(.small).padding(.trailing, 10) } }
            Text(L("mode.changeLater"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func option(_ mode: AppMode) -> some View {
        let selected = choice == mode
        return Button { choice = mode } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Label(mode.title, systemImage: mode == .local ? "laptopcomputer" : "network")
                        .font(.headline)
                    Text(mode.summary).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? AnyShapeStyle(Color.sparkAccent.opacity(0.10)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.separator)))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.title). \(mode.summary)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(mode == .local ? "mode.local" : "mode.server")
    }
}

// MARK: - Local mode: starting, failed, recovery

struct LocalStartingView: View {
    var body: some View {
        StartCard {
            StartCardHeader(title: L("local.starting.title"), subtitle: L("local.starting.subtitle"))
            ProgressView()
                .accessibilityLabel(L("local.starting.spoken"))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local.starting")
    }
}

struct LocalFailedView: View {
    let failure: LocalServerFailure
    @Environment(AppSession.self) private var session
    @State private var isWorking = false

    var body: some View {
        StartCard {
            StartCardHeader(title: L("local.failed.title"))
            StatusLabel(.error, failure.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("local.failure")
            if failure != .helperMissing {
                TitledButton(L("common.retry"), kind: .prominent, key: .defaultAction, identifier: "local.retry", fillsWidth: true) {
                    isWorking = true
                    Task { await session.startLocal(); isWorking = false }
                }
                .controlSize(.large)
                .disabled(isWorking)
            }
            HStack {
                TitledButton(L("local.showFolder"), kind: .link, identifier: "local.showFolder") { LocalFolders.reveal() }
                Spacer()
                TitledButton(L("local.useServerInstead"), kind: .link, identifier: "local.useServer") { Task { await session.switchMode(to: .server) } }
            }
        }
    }
}

/// The local database is missing or does not open. Offers the latest backup, and the folder.
struct LocalRecoveryView: View {
    let info: LocalRecoveryInfo
    @Environment(AppSession.self) private var session
    @State private var confirmStartOver = false

    var body: some View {
        StartCard(width: 460) {
            StartCardHeader(title: L("recovery.title"), subtitle: info.explanation)
            if let backup = info.latestBackup {
                Text(L("recovery.backupNote", Self.format(backup.createdAt)))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TitledButton(L("recovery.restoreLatest", Self.format(backup.createdAt)), kind: .prominent, key: .defaultAction,
                             identifier: "recovery.restore", fillsWidth: true) {
                    Task { await session.restoreLatestBackup() }
                }
                .controlSize(.large)
                .disabled(session.isRestoring)
                .overlay(alignment: .trailing) { if session.isRestoring { ProgressView().controlSize(.small).padding(.trailing, 10) } }
            } else {
                StatusLabel(.warning, L("recovery.noBackup"))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TitledButton(L("recovery.startOver.button"), identifier: "recovery.startOver") { confirmStartOver = true }
                    .controlSize(.large)
                    .disabled(session.isRestoring)
            }
            if let damaged = info.damagedNote {
                // A backup the helper read and found cut short or changed: never offered above.
                StatusLabel(.warning, damaged)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recovery.damagedBackups")
            }
            if let error = session.lastError {
                StatusLabel(.error, error)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recovery.error")
            }
            HStack {
                TitledButton(L("local.showFolder"), kind: .link, identifier: "recovery.showFolder") { LocalFolders.reveal() }
                Spacer()
                if info.latestBackup != nil {
                    TitledButton(L("recovery.startOver.button"), kind: .link, identifier: "recovery.startOver") { confirmStartOver = true }
                        .disabled(session.isRestoring)
                }
            }
            Text(L("recovery.keepNote"))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(L("recovery.startOver.question"), isPresented: $confirmStartOver) {
            Button(L("recovery.startOver.confirm"), role: .destructive) { Task { await session.startOverLocal() } }
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("recovery.startOver.detail"))
        }
    }

    static func format(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).hour().minute())
    }
}

/// Shown over the open project while the helper starts again after a crash.
struct LocalRestartingBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L("local.restarting"))
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: .capsule)
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("root.localRestarting")
    }
}

// MARK: - Shared pieces

enum LocalFolders {
    /// Opens Finder on Flimmer's folder in the container (the data folder and `Backups`).
    static func reveal() {
        let paths = AppSession.localPaths
        let root = paths.dataDirectory.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // activation: the user's press (Visa mappen)
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: paths.backupDirectory.path) ? paths.backupDirectory : root])
    }

    /// Opens the folder with the backups itself (the database copies and `media`).
    static func revealBackups() {
        let backups = AppSession.localPaths.backupDirectory
        guard FileManager.default.fileExists(atPath: backups.path) else { reveal(); return }
        // activation: the user's press (Visa mappen)
        NSWorkspace.shared.open(backups)
    }
}

/// Where a feature that needs other people would be, in local mode.
struct CollaborationNotice: View {
    let title: String
    var detail = L("collaboration.detail")
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "person.2.slash")
        } description: {
            Text(L("collaboration.description", CollaborationFeature.localHint, detail))
        } actions: {
            Button(L("settings.open")) { openSettings() }
                .accessibilityIdentifier("collaboration.openSettings")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collaboration.notice")
    }
}
