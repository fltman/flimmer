import AppKit
import Foundation
import Observation
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "session")

/// App-wide login state and the API client for the configured server.
@MainActor
@Observable
final class AppSession {
    enum Phase: Equatable {
        case restoring
        /// First start: "Arbeta på den här Macen" or "Anslut till en server".
        case choosingMode
        /// Local mode: the helper is starting.
        case startingLocal
        /// Local mode: the helper could not be started.
        case localFailed(LocalServerFailure)
        /// Local mode: the database is missing or does not open; a backup can be restored.
        case recovery(LocalRecoveryInfo)
        case signedOut, signedIn
    }

    /// The app session, for the app delegate (quit) and the agent API.
    private(set) static weak var current: AppSession?

    /// How Flimmer runs (nil until the first-start choice is made). See `AppMode`.
    private(set) var mode: AppMode?
    var isLocal: Bool { mode == .local }
    /// Local mode's helper process. Created on first use and kept for the life of the app.
    private(set) var localServer: LocalServer?
    private var localObserver: Task<Void, Never>?
    /// Follows the helper's paid jobs in flight (`LocalServer.paidJobs`): while there are any,
    /// quitting and switching mode ask first (`LocalPaidJobsHold`).
    private var paidJobsObserver: Task<Void, Never>?
    /// The helper's paid jobs in flight, and what they are when `/local/status` said (nil: not known).
    private(set) var localPaidJobs = 0
    private var localPaidJobKinds: LocalPaidJobs?
    /// True while the helper is being started again behind an open project (after a crash).
    private(set) var localRestarting = false
    /// True while a backup is being restored from the recovery view.
    private(set) var isRestoring = false

    private(set) var phase: Phase = .restoring
    private(set) var user: User?
    /// What the server said about itself when this session began (`GET /api/auth/me`): nil in
    /// local mode, when signed out, and from a server that does not say.
    private(set) var serverInfo: ServerInfo?
    /// Inställningar → Server says that the server analyses new pictures by itself.
    var showsAutoAnalyzeNotice: Bool {
        AutoAnalyzeNotice.isShown(server: serverInfo, isLocal: isLocal, signedIn: phase == .signedIn)
    }
    private(set) var api: APIClient
    var lastError: String? {
        didSet { if lastError == nil { serverProblem = nil } }
    }
    /// Set with `lastError` when the problem is the server address itself (nothing answers, or
    /// not a Flimmer server); the sign-in card then links to "Köra en egen server".
    private(set) var serverProblem: ServerCheck?
    /// What the app knew of the server when a switch of mode left it for Work on This Mac: the
    /// user was signed in there, and no server problem was known. Nil: no
    /// server was left. Read by the project list's "Byt tillbaka till servern".
    private(set) var serverLeft: (signedIn: Bool, reachable: Bool)?
    /// Set while signed in when the server is older than `ServerCheck.minimumVersion` (checked
    /// once at launch with a stored session); the main window shows it as a banner.
    var outdatedServer: ServerCheck?

    var serverURLString: String {
        didSet {
            #if DEBUG
            if uiTest != nil { return }
            #endif
            UserDefaults.standard.set(serverURLString, forKey: Self.serverKey)
        }
    }

    #if DEBUG
    /// Set in a UI-test launch (`-uiTestServer`, with or without an account): the session never
    /// touches the Keychain or the stored server address.
    private let uiTest = UITestLaunch.server
    #endif

    private static let serverKey = "serverURL"
    static let defaultServer = "http://localhost:3001"

    init() {
        #if DEBUG
        if let uiTest = UITestLaunch.current {
            serverURLString = uiTest.server.absoluteString
            api = APIClient(baseURL: uiTest.server, tokenStore: UITestLaunch.MemoryTokens())
            // The launch says which server: this IS server mode. (Without it `mode` stayed nil,
            // and Inställningar › Arbetssätt showed "Arbeta på den här Macen" as chosen while
            // the app was connected to a server; and `current` stayed nil, so the paid dialog
            // could not ask the server which providers have a key.)
            Self.current = self
            mode = .server
            installExpiryHandler()
            Task {
                await signIn(email: uiTest.email, password: uiTest.password)
                if phase != .signedIn { phase = .signedOut }
            }
            return
        }
        // `-uiTestServer <url>` WITHOUT an account in the environment (a guest copy, a trial run
        // by hand): the sign-in card with that address filled in. Not the first-start question
        // (the launch says which server), no stored session, nothing stored: the address and a
        // sign-in made on the card stay in memory.
        if let server = UITestLaunch.server {
            serverURLString = server.absoluteString
            api = APIClient(baseURL: server, tokenStore: UITestLaunch.MemoryTokens())
            Self.current = self
            installExpiryHandler()
            mode = .server
            phase = .signedOut
            return
        }
        #endif
        let stored = UserDefaults.standard.string(forKey: Self.serverKey) ?? Self.defaultServer
        serverURLString = stored
        api = Self.makeClient(stored)
        Self.current = self
        installExpiryHandler()
        // Local or server? A stored choice wins; someone with a stored server address keeps
        // server mode; everyone else is asked once (see `ModeSelection`).
        switch ModeSelection.resolve(.standard) {
        case .ask:
            phase = .choosingMode
            return
        case .use(.local):
            mode = .local
            Task { await startLocal() }
            return
        case .use(.server):
            mode = .server
        }
        #if DEBUG
        // `-forceSignedOut YES` starts on the sign-in card without restoring the stored session
        // (for screenshots of the card). Nothing in the Keychain is changed or deleted.
        if UserDefaults.standard.bool(forKey: "forceSignedOut") {
            phase = .signedOut
            return
        }
        #endif
        Task { await restore() }
    }

    private static func makeClient(_ server: String) -> APIClient {
        let url = URL(string: server) ?? URL(string: defaultServer)!
        #if DEBUG
        if UITestLaunch.server != nil { return APIClient(baseURL: url, tokenStore: UITestLaunch.MemoryTokens()) }
        #endif
        // One Keychain entry per server so switching servers doesn't mix sessions.
        return APIClient(baseURL: url, tokenStore: KeychainTokenStore(account: "tokens@\(url.host() ?? "")\(url.port.map { ":\($0)" } ?? "")"))
    }

    /// Block F: a Flimmer server's media need the session, and AVPlayer cannot recover from a
    /// 401 in the middle of a film, so the media cookie is renewed BEFORE it expires
    /// (`APIClient.keepMediaCookieFresh`, SparkKit Networking/MediaCredential.swift): every five
    /// minutes, and when the Mac wakes. Started once; each round asks the client of the moment.
    @ObservationIgnored private var mediaCookieRefresher: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    private func startMediaCookieRefresher() {
        guard mediaCookieRefresher == nil else { return }
        mediaCookieRefresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.keepMediaCookieFresh()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.keepMediaCookieFresh() }
        }
    }

    private func keepMediaCookieFresh() async {
        guard phase == .signedIn, !isLocal else { return }
        await api.keepMediaCookieFresh()
    }

    private func installExpiryHandler() {
        startMediaCookieRefresher()
        let api = api
        Task {
            await api.setSessionExpiredHandler { [weak self] in
                Task { @MainActor in
                    // Local mode has no sign-in to fall back to: ask the helper for a new session.
                    if self?.isLocal == true {
                        _ = try? await api.localSession()
                        return
                    }
                    self?.user = nil
                    self?.serverInfo = nil
                    self?.phase = .signedOut
                    self?.lastError = APIError.unauthorized.errorDescription
                }
            }
        }
    }

    private func restore() async {
        guard await api.isAuthenticated else {
            log.info("restore: no stored tokens")
            phase = .signedOut
            return
        }
        do {
            let account = try await api.account()
            user = account.user
            serverInfo = account.server
            // A stored session: its media cookie, before the first picture is asked for (block F).
            if !isLocal { await api.keepMediaCookieFresh() }
            phase = .signedIn
            rememberServer()
            // Already signed in: one cheap GET /health, so an outdated server is named at once
            // instead of showing up as odd errors later.
            let check = await ServerCheck.check(api.baseURL)
            outdatedServer = check.isOutdated ? check : nil
        } catch {
            log.error("restore failed: \(error.localizedDescription, privacy: .public)")
            phase = .signedOut
            if case APIError.transport = error { await fail(error) }
        }
    }

    func signIn(email: String, password: String) async {
        lastError = nil
        guard let url = URL(string: serverURLString), url.host() != nil else {
            lastError = L("login.serverInvalid")
            return
        }
        if url != api.baseURL {
            api = Self.makeClient(serverURLString)
            installExpiryHandler()
        }
        guard let check = await checkServerVersion() else { return }
        do {
            // Wrong credentials come back as `APIError.invalidCredentials` ("Fel e-post eller
            // lösenord."), never as the expired-session message.
            user = try await api.login(email: email, password: password)
            phase = .signedIn
            rememberServer()
            await loadServerInfo()
        } catch {
            await fail(error, check: check)
        }
    }

    /// This Mac has now used the server (an invite link to it is not "a server you haven't used before").
    private func rememberServer() {
        guard !isLocal else { return }
        #if DEBUG
        if uiTest != nil { return }
        #endif
        KnownServers().remember(api.baseURL)
    }

    /// After signing in: what the server says about itself (the answer to `GET /api/auth/me`,
    /// which a restored session reads anyway). Without an answer nothing is shown.
    private func loadServerInfo() async {
        let api = api
        let info = (try? await api.account())?.server
        if phase == .signedIn, !isLocal, api === self.api { serverInfo = info }
    }

    /// The light version check before signing in or registering: one GET /health. Returns nil
    /// (with the error and the manual link on the sign-in card) when the server is too old;
    /// otherwise the answer, which `fail` reuses instead of asking again.
    private func checkServerVersion() async -> ServerCheck? {
        let check = await ServerCheck.check(api.baseURL)
        guard check.isOutdated else { return check }
        lastError = check.message
        serverProblem = check
        return nil
    }

    /// Points the client at the address typed on the sign-in card (before any request).
    private func useTypedServer() -> Bool {
        guard let url = URL(string: serverURLString), url.host() != nil else {
            lastError = L("login.serverInvalid")
            return false
        }
        if url != api.baseURL {
            api = Self.makeClient(serverURLString)
            installExpiryHandler()
        }
        return true
    }

    /// Creates an account (the server also gives it an arbetsyta of its own) and signs in.
    func register(name: String, email: String, password: String) async {
        lastError = nil
        guard useTypedServer(), let check = await checkServerVersion() else { return }
        do {
            user = try await api.register(email: email, password: password, name: name)
            await api.keepMediaCookieFresh()   // the new session's media cookie (block F)
            phase = .signedIn
            rememberServer()
            await loadServerInfo()
        } catch {
            await fail(error, check: check)
        }
    }

    /// Asks for a reset link by e-mail. Returns false (with `lastError`) when it could not be sent.
    func requestPasswordReset(email: String) async -> Bool {
        lastError = nil
        guard useTypedServer() else { return false }
        do { try await api.forgotPassword(email: email); return true } catch {
            await fail(error)
            return false
        }
    }

    func resetPassword(token: String, newPassword: String) async -> Bool {
        lastError = nil
        guard useTypedServer() else { return false }
        do { try await api.resetPassword(token: token, newPassword: newPassword); return true } catch {
            await fail(error)
            return false
        }
    }

    /// Shows a sign-in style error. When it may come from the address itself, the server's
    /// health endpoint decides between "nothing answers", "not a Flimmer server" and "too old".
    /// `check`: a health answer from just before the failed call, used instead of asking again.
    private func fail(_ error: Error, check earlier: ServerCheck? = nil) async {
        lastError = UserFacingError.message(for: error)
        guard ServerCheck.worthChecking(after: error) else { return }
        let check: ServerCheck
        if let earlier { check = earlier } else { check = await ServerCheck.check(api.baseURL) }
        if let message = check.message {
            lastError = message
            serverProblem = check
        } else if OfflineState.isUnreachable(error) {
            // The health check got through just now: a passing hiccup, but still a connection error.
            serverProblem = .unreachable
        }
    }

    // MARK: - Invite links

    /// The workspace an invite link was just used for: the project browser loads the list again and opens it.
    private(set) var joinedWorkspaceId: String?
    func joinedWorkspaceShown() { joinedWorkspaceId = nil }

    /// Where the app is, for the sheet an invite link opens (`InviteSheetModel`).
    var inviteSituation: InviteSheetModel.Situation {
        if isLocal { return .local }
        if phase == .signedIn { return .signedIn(server: api.baseURL) }
        return .signedOut
    }

    /// Whether this Mac has signed in to or registered on that server before.
    func knowsServer(_ url: URL) -> Bool {
        #if DEBUG
        if uiTest != nil { return false }
        #endif
        // A session restored at launch, a sign-in or a registration remembers its server
        // (`rememberServer`), also for a user who signed in before this version.
        return KnownServers().isKnown(url)
    }

    /// What the link is for, asked of the link's server without any session (the user's own
    /// session, for whatever server, is never sent along).
    func previewInvite(_ link: InviteLink) async throws -> InvitePreview {
        try await APIClient(baseURL: link.server, tokenStore: NoTokenStore()).previewInvite(token: link.token)
    }

    enum InviteOutcome: Equatable {
        case joined(workspace: String, role: String)
        case failed(String)
    }

    /// Points the client at the link's server, when the user acts on the sheet (never before).
    private func useInviteServer(_ link: InviteLink) async -> String? {
        serverURLString = link.server.absoluteString
        if api.baseURL != link.server {
            api = Self.makeClient(serverURLString)
            installExpiryHandler()
        }
        // Nothing answers, not a Flimmer server, or too old: said before anything is sent.
        return await ServerCheck.check(api.baseURL).message
    }

    private func joined(_ join: InviteJoin?, fallback: InvitePreview) -> InviteOutcome {
        if let id = join?.workspace.id ?? fallback.workspace.id { joinedWorkspaceId = id }
        return .joined(workspace: join?.workspace.name ?? fallback.workspace.name, role: join?.role ?? fallback.role)
    }

    /// A new account with the link (also when the server takes no other new accounts), signed in.
    func registerWithInvite(_ link: InviteLink, preview: InvitePreview, name: String, email: String, password: String) async -> InviteOutcome {
        guard !isLocal, phase != .signedIn else { return .failed(L("invite.sheet.notNow")) }
        if let problem = await useInviteServer(link) { return .failed(problem) }
        do {
            let made = try await api.register(email: email, password: password, name: name, inviteToken: link.token)
            user = made.user
            await api.keepMediaCookieFresh()   // the new session's media cookie (block F)
            phase = .signedIn
            rememberServer()
            await loadServerInfo()
            return joined(made.joined, fallback: preview)
        } catch {
            return .failed(UserFacingError.message(for: error))
        }
    }

    /// An account the user has: sign in to the link's server, then join.
    func signInWithInvite(_ link: InviteLink, preview: InvitePreview, email: String, password: String) async -> InviteOutcome {
        guard !isLocal, phase != .signedIn else { return .failed(L("invite.sheet.notNow")) }
        if let problem = await useInviteServer(link) { return .failed(problem) }
        do {
            user = try await api.login(email: email, password: password)
            phase = .signedIn
            rememberServer()
            await loadServerInfo()
        } catch {
            return .failed(UserFacingError.message(for: error))
        }
        return await acceptInvite(link, preview: preview)
    }

    /// Signed in to the link's server already: join with this account.
    func acceptInvite(_ link: InviteLink, preview: InvitePreview) async -> InviteOutcome {
        guard !isLocal, phase == .signedIn, KnownServers.identity(api.baseURL) == KnownServers.identity(link.server) else {
            return .failed(L("invite.sheet.notNow"))
        }
        do {
            return joined(try await api.acceptInvite(token: link.token), fallback: preview)
        } catch {
            return .failed(UserFacingError.message(for: error))
        }
    }

    // MARK: - Mode

    /// Stores the chosen mode. (`-doNotStoreMode YES` in a Debug build keeps it for this run
    /// only, so a test launch leaves the developer's own settings as they were.)
    private func remember(_ mode: AppMode) {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "doNotStoreMode") { return }
        #endif
        ModeSelection.store(mode, in: .standard)
    }

    /// The answer to the first-start question.
    func chooseMode(_ chosen: AppMode) async {
        remember(chosen)
        mode = chosen
        switch chosen {
        case .local: await startLocal()
        case .server: phase = .signedOut
        }
    }

    /// Changes mode from Inställningar. Open projects close. Nothing is deleted: the local
    /// library stays on this Mac, and the server keeps its projects.
    func switchMode(to new: AppMode) async {
        guard new != mode else { return }
        // Leaving Work on This Mac stops the helper, and with it the paid jobs in flight there:
        // the same hold as for quitting asks first (Avbryt the default and Esc, "Byt ändå" destructive).
        if mode == .local, QuitController.isHeld(LocalPaidJobsHold.id),
           !QuitController.confirmStoppingHelper(LocalPaidJobsHold.summary(running: localPaidJobs, kinds: localPaidJobKinds, for: .switchMode)) {
            return
        }
        // Every open project closes: canvas changes the server has not taken are saved first (in
        // Work on This Mac to the helper, which is still running here), and a project whose save
        // does not go through asks in its window, one at a time; Avbryt stops the switch (fix
        // block 1b, SparkKit `ProjectCloseGuard`). After the paid jobs' question: one at a time.
        guard await ProjectCloseGuard.mayLeave(OpenProjectSessions.shared.leaveGuards) else { return }
        // What is known of the server being left, for "Byt tillbaka till servern":
        // read before the switch clears it, and never asked of the network.
        serverLeft = mode == .server ? (signedIn: phase == .signedIn && user != nil, reachable: serverProblem == nil) : nil
        remember(new)
        lastError = nil
        user = nil
        serverInfo = nil
        outdatedServer = nil
        switch new {
        case .local:
            mode = .local
            await startLocal()
        case .server:
            phase = .restoring
            mode = .server
            localObserver?.cancel()
            localObserver = nil
            paidJobsObserver?.cancel()
            paidJobsObserver = nil
            localRestarting = false
            await localServer?.stop()
            paidJobsChanged(0)
            LocalServerEndpoint.removeMediaCookies()
            SiblingPrivacy.shared.forgetLocalHelper()
            await refreshLocalKeyStatus()
            api = Self.makeClient(serverURLString)
            installExpiryHandler()
            await restore()
        }
    }

    // MARK: - Local mode

    /// Where local mode keeps its files: `Application Support/Flimmer` in the app's container.
    /// (`-localDataRoot <folder>` in a Debug build points it somewhere else, for tests.)
    static var localPaths: LocalServerPaths {
        #if DEBUG
        if let root = UserDefaults.standard.string(forKey: "localDataRoot"), !root.isEmpty {
            return LocalServerPaths(root: URL(fileURLWithPath: root, isDirectory: true))
        }
        #endif
        return .standard()
    }

    private func makeLocalServer() -> LocalServer {
        let keys = LocalAIKeys()
        // The helper's settings encryption key: made once, kept in the Keychain, handed over
        // in the environment like the provider keys (`LocalEncryptionKey`).
        let encryption = LocalEncryptionKey()
        return LocalServer(configuration: .init(location: LocalHelperLocator.locate(), mediaTools: LocalMediaToolsLocator.locate(),
                                                paths: Self.localPaths,
                                                keys: { keys.environment().merging(encryption.environment()) { key, _ in key } },
                                                providerKeys: { keys.handover() },
                                                customModelKeys: LocalCustomModelKeys()))
    }

    /// Starts the helper (once) and follows its state: `.signedIn` when it is up.
    func startLocal() async {
        lastError = nil
        await refreshLocalKeyStatus()
        if phase != .signedIn { phase = .startingLocal }
        let server = localServer ?? makeLocalServer()
        localServer = server
        if localObserver == nil {
            localObserver = Task { [weak self] in
                for await state in await server.states() {
                    guard !Task.isCancelled else { return }
                    await self?.apply(state)
                }
            }
        }
        if paidJobsObserver == nil {
            paidJobsObserver = Task { [weak self] in
                for await running in await server.paidJobs() {
                    guard !Task.isCancelled else { return }
                    self?.paidJobsChanged(running)
                    // Beside the loop: the next change is not held up by the read.
                    Task { [weak self] in await self?.readPaidJobKinds(running, from: server) }
                }
            }
        }
        await server.start()
    }

    /// The helper's paid jobs changed. While there are any, quitting asks (`QuitController`'s hold
    /// `localHelper.paidJobs`, held by the session: the jobs belong to no window), with the number
    /// at once; what they are follows when `/local/status` says (`readPaidJobKinds`).
    private func paidJobsChanged(_ running: Int) {
        localPaidJobs = running
        localPaidJobKinds = nil
        if let hold = LocalPaidJobsHold.hold(running: running) { QuitController.hold(hold) } else { QuitController.release(LocalPaidJobsHold.id) }
    }

    /// What the paid jobs are (`GET /local/status`, at most `LocalPaidJobsHold.kindsWithin`), for
    /// the question; only the number when it does not answer.
    private func readPaidJobKinds(_ running: Int, from server: LocalServer) async {
        guard running > 0, let kinds = await server.paidJobKinds(timeout: LocalPaidJobsHold.kindsWithin),
              localPaidJobs == running, let hold = LocalPaidJobsHold.hold(running: running, kinds: kinds) else { return }
        localPaidJobKinds = kinds
        QuitController.hold(hold)
    }

    private func apply(_ state: LocalServerState) async {
        guard isLocal else { return }
        switch state {
        case .stopped:
            break
        case .starting:
            // Behind an open project the views stay; they reconnect when the helper is back.
            if phase == .signedIn { localRestarting = true } else { phase = .startingLocal }
        case .running(let endpoint):
            // Media the app loads without its API client (players, image views) get through the
            // helper's guard with these cookies: session cookies, never stored, and sent to the
            // helper's port and media paths only.
            endpoint.installMediaCookies()
            // Nothing of the helper (its address, its secret) ever goes to Glimmer or Jämmer.
            SiblingPrivacy.shared.protect(endpoint)
            if api.baseURL != endpoint.baseURL || !api.isLocal {
                api = .local(endpoint)
                installExpiryHandler()
            }
            do {
                user = try await api.localSession()
                localRestarting = false
                isRestoring = false
                phase = .signedIn
            } catch {
                log.error("local session failed: \(error.localizedDescription, privacy: .public)")
                phase = .localFailed(.launch(UserFacingError.message(for: error)))
            }
        case .recovery(_, let info):
            user = nil
            localRestarting = false
            isRestoring = false
            phase = .recovery(info)
        case .failed(let failure):
            user = nil
            localRestarting = false
            isRestoring = false
            phase = .localFailed(failure)
        }
    }

    /// "Återställ från senaste säkerhetskopia": the helper restores it and starts again.
    func restoreLatestBackup() async {
        guard let localServer, !isRestoring else { return }
        isRestoring = true
        lastError = nil
        do { try await localServer.restore() } catch {
            isRestoring = false
            lastError = UserFacingError.message(for: error)
        }
    }

    /// "Börja om med ett tomt bibliotek" (when there is no backup): the database is moved aside.
    func startOverLocal() async {
        guard let localServer, !isRestoring else { return }
        isRestoring = true
        lastError = nil
        do { try await localServer.reset() } catch {
            isRestoring = false
            lastError = UserFacingError.message(for: error)
        }
    }

    /// The local AI keys changed in the settings (a provider's, or a custom model's): the
    /// RUNNING helper is handed the keys as they are stored now (`LocalServer.handOverKeys`).
    /// Nothing is restarted, and what already runs goes on with the key it started with. When
    /// the helper took a change, every open project reads its models and prices again
    /// (`KeyChangeSignal`, block keyreload); the same keys again, or a hand-over the helper did
    /// not take, change nothing (the latter is said in the log).
    func applyLocalKeyChanges() async {
        await refreshLocalKeyStatus()
        guard isLocal, let localServer else { return }
        await KeyChangeSignal.shared.handOver(to: localServer)
    }

    /// Local mode: a custom model was added. Its key goes into the Keychain (the helper's
    /// database never holds it: `LocalCustomModelKeys`), and the running helper is handed the
    /// keys as they now are. Against a server nothing is done: the key is the workspace's, on the server.
    func localCustomModelAdded(id: String, key: String) async {
        guard isLocal else { return }
        await Task.detached { try? LocalCustomModelKeys().set(key, for: id) }.value
        if let localServer { await KeyChangeSignal.shared.handOver(to: localServer) }
    }

    /// Local mode: a custom model was removed, and its key goes from the Keychain.
    func localCustomModelRemoved(id: String) async {
        guard isLocal else { return }
        await Task.detached { LocalCustomModelKeys().remove(id) }.value
    }

    /// Which providers have a key in local mode (names only, read off the main thread), for the
    /// check before a paid action, the prompt bar and the agent API's status. Against a server
    /// nothing is known here.
    func refreshLocalKeyStatus() async {
        KeyPlace.isLocal = isLocal
        guard isLocal else {
            ProviderKeyGate.shared.update(stored: nil)
            return
        }
        let stored = await Task.detached { LocalAIKeys().stored() }.value
        ProviderKeyGate.shared.update(stored: stored)
    }

    /// At quit: the helper finishes what it is doing, takes its last backup and exits.
    func shutdownLocal() async {
        localObserver?.cancel()
        await localServer?.stop()
    }

    /// After the profile changed on the server (name, avatar).
    func updateUser(_ updated: User) { user = updated }

    func signOut() async {
        await api.offlineCache(userId: user?.id)?.removeAll()
        await api.logout()
        user = nil
        serverInfo = nil
        outdatedServer = nil
        phase = .signedOut
    }

    /// Stable cursor colour for the local user, from the web client's palette.
    var cursorColorHex: String {
        let palette = ["#FF6B6B", "#4ECDC4", "#45B7D1", "#96CEB4", "#FFEAA7", "#DDA0DD",
                       "#98D8C8", "#F7DC6F", "#BB8FCE", "#85C1E9", "#F8C471", "#82E0AA"]
        let hash = (user?.id ?? "").unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return palette[hash % palette.count]
    }
}

#if DEBUG
/// Test-only login for the XCUITest target (`UITests/`). Compiled out of Release builds.
///
/// Active only when the app is launched with `-uiTestServer <url>` AND the environment has
/// `SPARK_UITEST_EMAIL` and `SPARK_UITEST_PASSWORD`. The app then signs in through the normal
/// API client with an in-memory token store, so the developer's Keychain session and stored
/// server address are neither read nor changed.
struct UITestLaunch: Sendable {
    let server: URL
    let email: String
    let password: String

    /// The server the launch names with `-uiTestServer <url>`, with or without an account.
    static let server: URL? = {
        let process = ProcessInfo.processInfo
        guard let index = process.arguments.firstIndex(of: "-uiTestServer"),
              process.arguments.indices.contains(index + 1),
              let server = URL(string: process.arguments[index + 1]), server.host() != nil else { return nil }
        return server
    }()

    static let current: UITestLaunch? = {
        let process = ProcessInfo.processInfo
        guard let server,
              let email = process.environment["SPARK_UITEST_EMAIL"], !email.isEmpty,
              let password = process.environment["SPARK_UITEST_PASSWORD"], !password.isEmpty
        else { return nil }
        return UITestLaunch(server: server, email: email, password: password)
    }()

    final class MemoryTokens: TokenStore, @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: AuthTokens?
        nonisolated init() {}
        nonisolated func load() -> AuthTokens? { lock.withLock { tokens } }
        nonisolated func save(_ tokens: AuthTokens?) { lock.withLock { self.tokens = tokens } }
    }
}
#endif
