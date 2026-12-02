import SwiftUI
import AppKit

/// The start splash: a short welcome and the line to hand to an AI agent, which points it at
/// the guide on the local agent API. Shown once per launch (unless turned off), and from
/// Hjälp > Till din agent….
enum AgentSplash {
    static let windowID = "agent-splash"
    /// `UserDefaults`: the user ticked "Visa inte vid start".
    static let hideAtLaunchKey = "agentSplash.hideAtLaunch"
    /// `-forceAgentSplash YES` shows it at launch whatever the setting, also in UI-test launches.
    static let forceKey = "forceAgentSplash"

    /// What the agent is given; English, since it is read by the agent.
    static func agentPrompt(guideURL: String) -> String {
        "Learn all about Flimmer and how to interact with it: fetch and follow this guide \(guideURL)"
    }

    /// Not in UI-test launches (`-uiTestServer`), so the splash never covers the window the tests drive.
    static var showsAtLaunch: Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: forceKey) { return true }
        if ProcessInfo.processInfo.arguments.contains("-uiTestServer") { return false }
        return !defaults.bool(forKey: hideAtLaunchKey)
    }

    @MainActor static var shownThisLaunch = false
}

struct AgentSplashView: View {
    @AppStorage(AgentSplash.hideAtLaunchKey) private var hideAtLaunch = false
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var copied = false
    private let agent = AgentController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.sparkAccent)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("mode.welcome.title"))
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(L("agentSplash.intro"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            switch agent.state {
            case .running:
                if let guide = agent.guideURL { promptField(AgentSplash.agentPrompt(guideURL: guide)) }
                Text(L("agentSplash.running.note"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let why):
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("agentSplash.failed.title")).font(.headline)
                        Text(L("agentSplash.failed.detail", why))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    StatusSymbol(.error)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("agentSplash.error")
            case .starting:
                ProgressView(L("agentSplash.starting"))
                    .controlSize(.small)
                    .accessibilityIdentifier("agentSplash.starting")
            }

            Divider()
            HStack {
                Toggle(L("agentSplash.hideAtLaunch"), isOn: $hideAtLaunch)
                    .accessibilityIdentifier("agentSplash.hideAtLaunch")
                Spacer()
                // The filled default button: the system fills it with `AccentFill`, on which white
                // text keeps 4.78:1 in dark mode (`SparkTheme`). Return activates it, Esc too.
                Button(L("common.close")) { dismissWindow(id: AgentSplash.windowID) }
                    .sparkDefaultAction()
                    .accessibilityIdentifier("agentSplash.close")
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(Color.sparkWindowBackground)
        // Esc closes the splash. `onExitCommand` alone needs a focused view, which the splash
        // usually lacks, so a hidden cancel-action button carries the shortcut regardless of focus.
        .background {
            Button(L("agentSplash.closeWithEsc")) { dismissWindow(id: AgentSplash.windowID) }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .onExitCommand { dismissWindow(id: AgentSplash.windowID) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentSplash")
    }

    /// Read-only and selectable, with a copy button beside it.
    private func promptField(_ text: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            // The label and value are on the group, not on the selectable text itself: selectable
            // text with a label of its own sent SwiftUI into endless recursion when an assistive
            // technology read it (found in a sibling app; `SelectableTextLabelTests`).
            SelectableTextGroup(label: L("agentSplash.prompt.label"), value: text, identifier: "agentSplash.prompt") {
                Text(text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.sparkFieldBackground, in: .rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.sparkFieldBorder))
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            } label: {
                Label(copied ? L("share.copied") : L("common.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(minWidth: 84)
            }
            .help(L("agentSplash.copy.help"))
            .accessibilityIdentifier("agentSplash.copy")
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// Hjälp > Till din agent…
struct AgentSplashHelpCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(L("agentSplash.menu"), systemImage: "sparkles") { openWindow(id: AgentSplash.windowID) }
    }
}

extension View {
    /// Opens the splash once per launch, when it should show (see `AgentSplash.showsAtLaunch`).
    func agentSplashAtLaunch() -> some View { modifier(AgentSplashAtLaunch()) }
}

private struct AgentSplashAtLaunch: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppSession.self) private var session

    /// Before there is anything to work in: the first-start question, the local helper starting,
    /// or a database that needs a restore.
    private var waits: Bool {
        switch session.phase {
        case .choosingMode, .startingLocal, .localFailed, .recovery: true
        case .restoring, .signedOut, .signedIn: false
        }
    }

    func body(content: Content) -> some View {
        // Not on top of the first-start question ("Arbeta på den här Macen" or a server):
        // or the recovery view: the splash waits until Flimmer is past them.
        content.task(id: waits) {
            guard !waits else { return }
            guard !AgentSplash.shownThisLaunch else { return }
            AgentSplash.shownThisLaunch = true
            guard AgentSplash.showsAtLaunch else { return }
            // After the main window is on screen, so the splash lands in front of it.
            try? await Task.sleep(for: .milliseconds(400))
            openWindow(id: AgentSplash.windowID)
        }
    }
}
