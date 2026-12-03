import SwiftUI
import AppKit
import SparkKit

// MARK: - Links opened from outside

/// The invite link Flimmer was asked to open (`flimmer://invite?server=…&token=…`, from a mail
/// or a browser, or pasted on the sign-in card). The root view shows the sheet; nothing is
/// done before the user acts on it. The link is never logged, and its token is kept out of
/// every request to a sibling app while the sheet holds it (`SiblingPrivacy`).
@MainActor
@Observable
final class InviteLinkInbox {
    static let shared = InviteLinkInbox()

    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let link: InviteLink
    }

    private(set) var pending: Pending?
    /// A link from outside that could not be read: said once, then forgotten.
    var problem: InviteLinkProblem?

    /// A link opened from outside (a mail, a browser), from `OpenedURLRouter`, which sends every URL
    /// with an invite link's scheme of any sort of build here: one of another sort is refused here,
    /// and said (`otherKind`), and a link that cannot be read is said in an alert.
    func receive(_ url: URL) { receive(text: url.absoluteString, announce: true) }

    /// Returns the problem when the text is no usable link; `announce` also shows it in the alert
    /// (the sign-in card says it under its own field instead). The same link twice opens one sheet.
    @discardableResult
    func receive(text: String, announce: Bool = false) -> InviteLinkProblem? {
        switch InviteLink.parse(text) {
        case .success(let link):
            problem = nil
            guard pending?.link != link else { return nil }
            SiblingPrivacy.shared.set([link.token], for: "invite-link")
            pending = Pending(link: link)
            return nil
        case .failure(let failure):
            if announce { problem = failure }
            return failure
        }
    }

    func close() {
        pending = nil
        SiblingPrivacy.shared.set([], for: "invite-link")
    }
}

/// Attached to the root view: the sheet for a link, in every phase of the app, and the sheet
/// that says why a link cannot be used (a StatusLabel: one of another sort of build is a
/// warning, a broken one an error).
struct InviteLinkFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    private var inbox: InviteLinkInbox { .shared }

    func body(content: Content) -> some View {
        content
            // With this handler SwiftUI gives EVERY opened URL here, a `.flimmerproject` from Finder
            // too, and the app delegate an empty list: all of them go to the one router, which also
            // gets the delegate's (`OpenedURLRouter`, block openfile). Never filtered here.
            .onOpenURL { url in OpenedURLRouter.shared.receive([url]) }
            // The window that is open takes the link or the file; no new window is made for it.
            .handlesExternalEvents(preferring: ["invite"], allowing: ["*"])
            .appSheet(item: Binding(get: { inbox.pending }, set: { if $0 == nil { inbox.close() } })) { pending in
                InviteSheet(link: pending.link, close: { inbox.close() })
                    .environment(session)
            }
            .appSheet(isPresented: Binding(get: { inbox.problem != nil && inbox.pending == nil }, set: { if !$0 { inbox.problem = nil } })) {
                InviteProblemSheet(problem: inbox.problem) { inbox.problem = nil }
            }
    }
}

/// Why a link from outside cannot be used, said with a StatusLabel.
struct InviteProblemSheet: View {
    let problem: InviteLinkProblem?
    let close: () -> Void

    private var kind: StatusKind {
        if case .otherKind? = problem { return .warning }
        return .error
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("invite.sheet.title")).font(.title2.bold())
            StatusLabel(kind, problem?.localizedDescription ?? "")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("invite.problem")
            HStack {
                Spacer()
                Button(L("common.ok"), action: close).sparkDefaultAction()
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

// MARK: - The sheet

/// What an invite link is for, FIRST: the server's host, the workspace, the role and who invited.
/// A server the Mac has not used before is said so, with the warning about passwords. Then
/// what the user can do; nothing is done before they do it.
struct InviteSheet: View {
    let link: InviteLink
    let close: () -> Void
    @Environment(AppSession.self) private var session
    @State private var model: InviteSheetModel?
    @State private var hasAccount = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var outcome: (workspace: String, role: String)?
    /// Drafts saved on this Mac are asked about before the sign-out.
    @State private var signOut = SignOutFlow()
    @FocusState private var focus: Field?

    private enum Field { case name, email, password, confirmation }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("invite.sheet.title")).font(.title2.bold())
            details
            if let warning = model?.newServerWarning {
                StatusLabel(.warning, warning)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invite.newServer")
            }
            if let outcome {
                StatusLabel(.success, L("invite.sheet.joined", outcome.workspace, InviteRole.title(of: outcome.role)))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invite.joined")
            } else if let model {
                actions(model)
            }
            if let error {
                StatusLabel(.error, error)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("invite.error")
            }
            HStack {
                Spacer()
                if outcome == nil {
                    Button(L("common.cancel"), role: .cancel, action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("invite.cancel")
                    primaryButton
                } else {
                    Button(L("common.done"), action: close)
                        .sparkDefaultAction()
                        .accessibilityIdentifier("invite.done")
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .task { await load() }
        .signOutDraftsQuestion(signOut, session: session)
    }

    // MARK: What the link is for

    private var details: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            row(L("invite.sheet.server"), value: link.hostLabel, identifier: "invite.server", monospaced: true)
            switch model?.loading {
            case .ready:
                if let workspace = model?.workspaceName { row(L("invite.sheet.workspace"), value: workspace, identifier: "invite.workspace") }
                if let role = model?.roleTitle { row(L("invite.sheet.role"), value: role, identifier: "invite.role") }
                if let by = model?.invitedBy, !by.isEmpty { row(L("invite.sheet.invitedBy"), value: by, identifier: "invite.invitedBy") }
                if let locked = model?.lockedEmail { row(L("invite.sheet.lockedEmail"), value: locked, identifier: "invite.lockedEmail") }
                if let expires = model?.preview?.expiresAt {
                    row(L("invite.sheet.expires"), value: expires.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)), identifier: "invite.expires")
                }
            case .failed(let message):
                GridRow {
                    StatusLabel(.error, message).gridCellColumns(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("invite.previewFailed")
                }
            case .loading, nil:
                GridRow {
                    ProgressView(L("invite.sheet.loading")).controlSize(.small).gridCellColumns(2)
                }
            }
        }
    }

    private func row(_ label: String, value: String, identifier: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(verbatim: value)
                .font(monospaced ? .body.monospaced() : .body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: What the user can do

    @ViewBuilder
    private func actions(_ model: InviteSheetModel) -> some View {
        switch model.offer {
        case .none:
            EmptyView()
        case .switchToServerMode:
            StatusLabel(.info, L("invite.sheet.local"), prominent: false)
                .fixedSize(horizontal: false, vertical: true)
        case .signOutFirst(let other):
            VStack(alignment: .leading, spacing: 8) {
                StatusLabel(.info, L("invite.sheet.otherServer", other), prominent: false)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("invite.sheet.signOut")) { signOut.start(session, then: reload) }
                    .accessibilityIdentifier("invite.signOut")
            }
        case .join:
            Text(L("invite.sheet.nothingYet")).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .createAccountOrSignIn:
            VStack(alignment: .leading, spacing: 10) {
                Picker(L("invite.sheet.account"), selection: $hasAccount) {
                    Text(L("invite.sheet.newAccount")).tag(false)
                    Text(L("invite.sheet.haveAccount")).tag(true)
                }
                .sparkSegmented()
                .labelsHidden()
                .accessibilityIdentifier("invite.accountChoice")
                if !hasAccount {
                    field(L("login.name")) {
                        TextField(L("login.name"), text: $name, prompt: Text(L("login.name.prompt")))
                            .followsAccessibilityValue($name)
                            .textContentType(.name).focused($focus, equals: .name)
                            .accessibilityIdentifier("invite.name")
                    }
                }
                field(L("login.email")) {
                    TextField(L("login.email"), text: $email, prompt: Text(L("login.email.prompt")))
                        .followsAccessibilityValue($email)
                        .textContentType(.username).focused($focus, equals: .email)
                        .disabled(model.lockedEmail != nil)
                        .accessibilityIdentifier("invite.email")
                }
                field(hasAccount ? L("login.password") : L("login.newPassword")) {
                    SecureField(L("login.password"), text: $password)
                        .followsAccessibilityValue($password)
                        .textContentType(hasAccount ? .password : .newPassword).focused($focus, equals: .password)
                        .accessibilityIdentifier("invite.password")
                }
                if !hasAccount {
                    field(L("login.repeatPassword")) {
                        SecureField(L("login.repeatPassword"), text: $confirmation)
                            .followsAccessibilityValue($confirmation)
                            .textContentType(.newPassword).focused($focus, equals: .confirmation)
                            .accessibilityIdentifier("invite.confirmation")
                    }
                    if let problem = passwordProblem {
                        StatusLabel(.error, problem).font(.callout)
                    }
                }
                Text(L("invite.sheet.nothingYet")).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            content().labelsHidden().textFieldStyle(.roundedBorder).accessibilityLabel(label)
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if let model, let preview = model.preview {
            switch model.offer {
            case .join:
                Button(L("invite.sheet.join", preview.workspace.name)) { act { await session.acceptInvite(link, preview: preview) } }
                    .sparkDefaultAction()
                    .disabled(isWorking)
                    .accessibilityIdentifier("invite.join")
            case .createAccountOrSignIn:
                Button(hasAccount ? L("invite.sheet.signInAndJoin") : L("invite.sheet.createAccount")) {
                    let mail = email.trimmingCharacters(in: .whitespaces)
                    if hasAccount {
                        act { await session.signInWithInvite(link, preview: preview, email: mail, password: password) }
                    } else {
                        act { await session.registerWithInvite(link, preview: preview, name: name.trimmingCharacters(in: .whitespaces), email: mail, password: password) }
                    }
                }
                .sparkDefaultAction()
                .disabled(isWorking || !canSubmit)
                .accessibilityIdentifier("invite.submit")
            case .none, .switchToServerMode, .signOutFirst:
                EmptyView()
            }
        }
    }

    private var passwordProblem: String? {
        guard !password.isEmpty, !confirmation.isEmpty else { return nil }
        return AccountRules.passwordProblem(password, confirmation: confirmation)
    }

    private var canSubmit: Bool {
        let mail = email.trimmingCharacters(in: .whitespaces)
        if hasAccount { return !mail.isEmpty && !password.isEmpty }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty && AccountRules.looksLikeEmail(mail)
            && AccountRules.passwordProblem(password, confirmation: confirmation) == nil
    }

    private func act(_ run: @escaping () async -> AppSession.InviteOutcome) {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            defer { isWorking = false }
            switch await run() {
            case .joined(let workspace, let role):
                outcome = (workspace, role)
                password = ""; confirmation = ""
            case .failed(let message):
                error = message
            }
        }
    }

    // MARK: Loading

    private func reload() {
        let loading = model?.loading ?? .loading
        model = InviteSheetModel(link: link, situation: session.inviteSituation, serverIsKnown: session.knowsServer(link.server), loading: loading)
    }

    private func load() async {
        model = InviteSheetModel(link: link, situation: session.inviteSituation, serverIsKnown: session.knowsServer(link.server))
        do {
            let preview = try await session.previewInvite(link)
            model?.loading = .ready(preview)
            if let locked = preview.email, email.isEmpty { email = locked }
            focus = session.inviteSituation == .signedOut ? .name : nil
        } catch {
            model?.loading = .failed(UserFacingError.message(for: error))
        }
    }
}
