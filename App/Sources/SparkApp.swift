import SwiftUI
import SparkKit
import os

/// The app's entry point. The language gate runs first, before SwiftUI or AppKit has asked any
/// bundle for a text: Swedish unless the start asks otherwise (`LanguageGate` in SparkKit).
@main
enum FlimmerMain {
    static func main() {
        LanguageGate.apply()
        SparkApp.main()
    }
}

struct SparkApp: App {
    @State private var session = AppSession()
    @NSApplicationDelegateAdaptor(SparkAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Flimmer") { // i18n:ok the product name
            RootView()
                .environment(session)
                .sparkWindowStyle()
                // Wide enough for the project toolbar (mode switcher, search, Verktyg, side panel)
                // beside the project list.
                .frame(minWidth: 1000, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1360, height: 860)
        .commands {
            SparkCommands()
            // Redigera › Ångra / Gör om with the step's name ("Ångra Begärt av Jämmer").
            UndoRedoCommands()
            CheckForUpdatesCommand()
            // Quit works with a sheet open, and asks only for work that would be lost.
            QuitCommand()
        }

        // Flimmer > Inställningar… (⌘,): what belongs to this Mac and this account. Settings that
        // are stored on the server for everyone in a workspace have their own sheet.
        Settings {
            AppSettingsView()
                .environment(session)
                .sparkWindowStyle()
        }

        // Hjälp > Kortkommandon, or ? on the canvas. Kept out of the Fönster menu (where a
        // `Window` scene lists itself), so the command lives in Hjälp only.
        Window(L("window.shortcuts"), id: ShortcutsPanel.windowID) {
            ShortcutsPanel().sparkWindowStyle()
        }
        .defaultSize(width: 480, height: 640)
        .commandsRemoved()

        // Hjälp > Licenser: the third-party notices and licence texts in the bundle.
        Window(L("licenses.title"), id: LicensesPanel.windowID) {
            LicensesPanel().sparkWindowStyle()
        }
        .defaultSize(width: 760, height: 680)
        .commandsRemoved()

        // The start splash with the line for an AI agent (Hjälp > Till din agent…).
        Window(L("window.agent"), id: AgentSplash.windowID) {
            AgentSplashView().sparkWindowStyle()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        #if DEBUG
        Window(L("window.demo"), id: "demo") {
            DemoCanvasScreen()
                .frame(minWidth: 700, minHeight: 500)
                .sparkWindowStyle()
        }
        // No key: ⌥⌘D is the system's Show or Hide the Dock.
        #endif
    }
}

/// Flimmer is always dark (the owner's decision of 2026-12-02 for the four apps of the series,
/// the way Jämmer is): the dark appearance is set for the whole app before the first window is
/// drawn, so nothing ever flashes light. Every window, sheet, popover, menu, alert, open and save
/// panel and the Settings window inherits it from `NSApp`; there is no setting and no launch
/// argument that changes it (`DarkAppearanceTests`).
final class SparkAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // The working copies being edited in other apps live beside local mode's data
        // (`Application Support/Flimmer/LinkedEdits`; a debug build's `-localDataRoot` moves both).
        LinkedEditStore.useStandardRoot(in: AppSession.localPaths.dataDirectory.deletingLastPathComponent())
        // What is written in the project windows and what the screenplay tools made, per user
        // (in the app's data folder; SparkKit `DraftArchive`).
        DraftArchive.useStandardRoot(in: AppSession.localPaths.dataDirectory.deletingLastPathComponent())
        // The canvas changes the server has not confirmed, per user (SparkKit `CanvasJournal`).
        CanvasJournalStore.useStandardRoot(in: AppSession.localPaths.dataDirectory.deletingLastPathComponent())
        // The screenplay text the server has not stored, per user and session (SparkKit
        // `ScriptJournal`; block script journal): `ScriptJournal` beside `Journal`, never in it.
        ScriptJournalStore.useStandardRoot(in: AppSession.localPaths.dataDirectory.deletingLastPathComponent())
    }

    /// The local agent API (http://127.0.0.1:9002, or 9201–9219 if taken) runs while Flimmer does.
    func applicationDidFinishLaunching(_ notification: Notification) {
        AgentController.shared.start()
        // If the last quit had to use the last resort (`QuitController`), the log says so once.
        QuitController.reportLastQuit()
        // Prices are in US dollars only: the dollar rate and the currency setting of earlier
        // versions are removed, whatever they held (`CostRates.retiredDefaultsKeys`).
        CostRates.forgetRetiredSettings(in: .standard)
        // Working folders in the temporary directory from an earlier run (undo copies, upload
        // copies): nothing in them outlives a restart. And the working copies that were being
        // edited in another app: the ones Flimmer already has, untouched for a week; never
        // one with work that did not come back. Not while another copy of Flimmer is
        // running, which uses the same folders.
        let copies = Bundle.main.bundleIdentifier.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).count } ?? 1
        if copies <= 1 {
            Task.detached(priority: .utility) {
                TemporaryLeftovers.remove()
                TemporaryLeftovers.removeLinkedEdits()
            }
        }
        // Undo steps registered outside an event (server edits, sibling takes): the Edit menu's
        // Undo/Redo are brought up to date afterwards, so ⇧⌘Z works right after ⌘Z, and they say
        // the step's name ("Ångra Begärt av Jämmer"; `UndoRedoCommands`, SparkKit `UndoMenuState`).
        UndoMenu.revalidate = {
            NSApp.mainMenu?.update()
            UndoMenuState.shared.refresh()
        }
        EditMenuUndoTitles.start()
        // Sparkle, when `UpdatePolicy` allows it (never before the first real release, nor in tests).
        _ = AppUpdater.shared
    }

    /// A `.flimmerproject` opened from Finder (a double-click, the Dock icon, Öppna med, `open -a`)
    /// and an invite link (`flimmer://invite?…`, from a mail or a browser), when AppKit delivers
    /// them here instead of to the root view's `.onOpenURL` (SwiftUI decides; with that handler
    /// present this list is empty). Both go to the same router (`OpenedURLRouter`, block openfile).
    func application(_ application: NSApplication, open urls: [URL]) {
        OpenedURLRouter.shared.receive(urls)
    }

    /// The bundle id of the app that sent the open event now being handled, if it says. Said in
    /// the log (the sender and its pid, never a URL), so that which events carry a sender shows.
    static func openEventSender() -> String? {
        let log = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            log.notice("a project package was opened outside an Apple event: no sender to check")
            return nil
        }
        guard let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value, pid > 0 else {
            log.notice("a project package was opened by an Apple event without a sender pid")
            return nil
        }
        let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        log.notice("a project package was opened by pid \(pid, privacy: .public) (\(id ?? "no bundle id", privacy: .public))")
        return id
    }

    /// Local mode: the helper is asked to shut down before Flimmer quits, so requests in flight
    /// finish, the last backup is taken and the database closes cleanly.
    ///
    /// Before that, for every quit: an open sheet never keeps the app running, and work that
    /// would be lost is asked about once (`QuitController`, SparkKit `QuitPolicy`).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard QuitController.shouldTerminate() else { return .terminateCancel }
        // Everything that must be done before the process ends, in one function that the last
        // resort runs too (`QuitController.cleanup`, SparkKit `QuitCleanup`): uploads in
        // flight are marked, window state saved, the defaults written, the agent API's uploads
        // removed, the open projects' canvas changes saved, the local helper stopped in order,
        // its cookies and secret dropped.
        Task {
            await QuitController.cleanup.run()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// The process is about to end the normal way: by now the cleanup has run (the reply above
    /// waited for it). Said in the log if it has not, so that a new way out is noticed, and if a
    /// step could not be done (`saveCanvases`: canvas changes the server did not take in time).
    func applicationWillTerminate(_ notification: Notification) {
        if !QuitController.cleanup.isComplete {
            Logger(subsystem: "com.brattoo.flimmer", category: "quit")
                .error("terminating with cleanup steps not done: \(QuitController.cleanup.pending.map(\.rawValue).joined(separator: ", "), privacy: .public)")
        }
        // (The agent API's uploads were removed by the cleanup, `removeTemporaryFiles`, which the
        // last resort runs too.)
        UserDefaults.standard.synchronize()
    }
}

/// The one entry point for opened URLs: the root view's `.onOpenURL` and the
/// delegate's `application(_:open:)` both call `receive`. Invite links go to `InviteLinkInbox`
/// (the sheet shows what the link is for and does nothing by itself; a link is never logged);
/// `.flimmerproject` files to `ProjectPackageInbox` (the project browser asks before anything is
/// imported, `ProjectPackageFlow`), but only from a sender `HandoverSender` accepts: a family app
/// must be of Flimmer's own sort (the series' shared rules; a release Glimmer never hands a file to a guest
/// Flimmer). Finder, the Dock and other apps are the user opening it.
extension OpenedURLRouter {
    static let shared = OpenedURLRouter(
        invite: { InviteLinkInbox.shared.receive($0) },
        packages: { ProjectPackageInbox.shared.receive($0) },
        refused: { sender in
            Logger(subsystem: "com.brattoo.flimmer", category: "siblings")
                .notice("refused a file handed over by \(sender ?? "?", privacy: .public): not Flimmer's own sort (\(SiblingKind.current.rawValue, privacy: .public))")
        },
        sender: { SparkAppDelegate.openEventSender() })
}

extension View {
    /// What every window root gets: the dark appearance, and Flimmer's orange for the controls.
    ///
    /// Dark: `NSApp.appearance` is dark from launch (`SparkAppDelegate`), and each root says
    /// `.preferredColorScheme(.dark)` as well, so a SwiftUI window can never ask for anything else.
    ///
    /// The tint is `sparkAccent` (`AccentText`, the icon's #FFA630 in dark): with an explicit tint
    /// macOS draws the label of an ordinary push button, a bordered or borderless button, a
    /// borderless or button menu, a button-style toggle and a form's picker value in the tint, on
    /// the window or on a faint wash of it, so those labels are 7–8:1 (the fill was 2.9–3.4:1;
    /// measured, block dark). The controls macOS draws as a FILL with white on it (a prominent or
    /// default button, the selected segment) ask for the readable fill instead, through
    /// `sparkProminentButton()`, `sparkDefaultAction()` and `sparkSegmented()` (SparkTheme): no
    /// single orange carries white text at 4.5:1 and also stands 4.5:1 on the dark window
    /// (`ContrastRatioTests`). The global accent (project.yml) stays the fill, for what AppKit
    /// draws itself (an alert's default button, the panels).
    ///
    /// macOS gives the app's own AccentColor only while the user's system accent is
    /// "Flerfärgad"; with any other choice the user's colour wins wherever a window sets none
    /// (measured with `-AppleAccentColor` on a test process). So every window root
    /// sets it here, as `.tint`, which SwiftUI's controls and everything presented from the
    /// window (sheets, popovers, menus it draws) inherit. The focus ring and text selection keep
    /// the user's own colour (accessibility; the series' guidance of 2026-12-01): AppKit draws
    /// them from the system and nothing here overrides them. Every scene in `SparkApp` ends its
    /// content in this modifier, and SwiftUI is hosted nowhere else (`AccentColourTests`).
    /// What Flimmer draws itself asks for `sparkAccent` or `sparkAccentFill` by name.
    func sparkWindowStyle() -> some View { modifier(SparkWindowStyle()) }
}

private struct SparkWindowStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .preferredColorScheme(.dark)
            .tint(Color.sparkAccent)
    }
}

struct RootView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        #if DEBUG
        // `-debugStatusGallery YES` (Debug only): every state as a row, a band and a mark,
        // instead of the app's own window. No server, no sign-in.
        if DebugStatusGallery.isRequested { DebugStatusGalleryView() } else { content }
        #else
        content
        #endif
    }

    private var content: some View {
        Group {
            switch session.phase {
            case .restoring: ProgressView()
            case .choosingMode: ModeChooserView()
            case .startingLocal: LocalStartingView()
            case .localFailed(let failure): LocalFailedView(failure: failure)
            case .recovery(let info): LocalRecoveryView(info: info)
            case .signedOut: LoginView()
            case .signedIn:
                ProjectBrowserView()
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let problem = session.outdatedServer, let message = problem.message {
                            ServerVersionBanner(message: message) { session.outdatedServer = nil }
                        }
                    }
                    // Local mode: the helper is being started again (after a crash). A small
                    // notice over the content; the open project stays as it is.
                    .overlay(alignment: .top) {
                        if session.localRestarting { LocalRestartingBanner().padding(.top, 10) }
                    }
                    .animation(.default, value: session.localRestarting)
            }
        }
        .onAppear { AgentController.shared.attach(session) }
        .agentSplashAtLaunch()
        // An invite link, in every phase: signed out, signed in, local mode (`InviteLinkFlow`).
        .modifier(InviteLinkFlow())
    }
}

/// "Servern är för gammal…" across the top of the main window when Flimmer starts already
/// signed in to a server older than `ServerCheck.minimumVersion`, with the manual link.
struct ServerVersionBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        StatusBanner(.warning, message, cornerRadius: 0) {
            SparkLink(FlimmerLinks.runningServerTitle, destination: FlimmerLinks.runningServerManual)
                .font(.callout)
                .accessibilityIdentifier("root.serverVersionHelp")
            NoticeCloseButton(help: L("serverVersion.hide"), spoken: L("serverVersion.hide.spoken"),
                              identifier: "root.serverVersion.dismiss", action: dismiss)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("root.serverVersion")
    }
}

#if DEBUG
/// Local canvas with sample nodes; works without a server.
struct DemoCanvasScreen: View {
    @State private var model = CanvasModel(nodes: DemoCanvasScreen.sampleNodes)

    var body: some View {
        CanvasView(model: model)
            .ignoresSafeArea()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(L("demo.status", count: model.visibleNodes.count, Double(model.zoom).formatted(.percent.precision(.fractionLength(0)).locale(Localization.locale))))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ToolbarItem {
                    Button(L("command.newStickyNote"), systemImage: "note.text.badge.plus") {
                        let center = model.worldPoint(fromView: CGPoint(x: 400, y: 300))
                        model.add(CanvasNode(type: .stickyNote, x: center.x, y: center.y, width: 220, height: 160,
                                             data: ["text": "Ny idé", "color": "green"])) // i18n:ok sample content of the demo canvas
                    }
                }
            }
    }

    static let sampleNodes: [CanvasNode] = [
        CanvasNode(id: "g1", type: .group, x: 40, y: 40, width: 760, height: 380, zIndex: 1, data: ["label": "Scene Coverage #2"]), // i18n:ok sample content of the demo canvas
        CanvasNode(id: "s1", type: .stickyNote, x: 80, y: 100, width: 220, height: 160, zIndex: 2,
                   data: ["text": "Anna kliver ut i staden för första gången", "color": "yellow"]), // i18n:ok sample content of the demo canvas
        CanvasNode(id: "s2", type: .stickyNote, x: 330, y: 100, width: 220, height: 160, zIndex: 3,
                   data: ["text": "Vidvinkel, gyllene timmen", "color": "purple"]), // i18n:ok sample content of the demo canvas
        CanvasNode(id: "t1", type: .textLabel, x: 80, y: 300, width: 600, height: 60, zIndex: 4,
                   data: ["text": "Hello There", "fontSize": 36]), // i18n:ok sample content of the demo canvas
        CanvasNode(id: "w1", type: .wormhole, x: 880, y: 120, width: 180, height: 180, zIndex: 5, data: ["label": "Scen 2"]), // i18n:ok sample content of the demo canvas
        CanvasNode(id: "a1", type: .arrow, x: 560, y: 180, width: 300, height: 40, zIndex: 6,
                   data: ["points": .array([0, 0, 300, 20]), "strokeColor": "#4ECDC4", "strokeWidth": 3]),
    ]
}
#endif
