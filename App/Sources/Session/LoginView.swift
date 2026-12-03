import SwiftUI
import SparkKit

/// The sign-in card: a compact, fixed-size panel centred in the window. The same card also
/// creates an account and recovers a forgotten password. Every user runs their own Flimmer
/// server, so its address is always visible here, with a link to the manual chapter. An invite
/// link can be pasted here too ("Har du en inbjudningslänk?"): it opens the same sheet as a
/// link opened from a mail (`InviteSheet`), and the server is the link's.
struct LoginView: View {
    enum Mode: Equatable { case signIn, register, forgot, reset, invite }

    @Environment(AppSession.self) private var session
    @State private var mode: Mode = .signIn
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var resetCode = ""
    @State private var inviteText = ""
    @State private var inviteProblem: String?
    @State private var notice: String?
    @State private var isWorking = false
    @FocusState private var focus: Field?

    private enum Field { case name, email, password, confirmation, code, server, invite }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                // The icon stands still; the glow behind it breathes (`BreathingAppIcon`, hidden from accessibility).
                BreathingAppIcon(size: 72)
                Text(title)
                    .font(.title2.bold())
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // The link names its own server.
            if mode != .invite { serverField }

            VStack(alignment: .leading, spacing: 12) { fields }

            if let notice {
                StatusLabel(.success, notice)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("login.notice")
            }
            if let error = problem ?? inviteProblem ?? session.lastError {
                StatusLabel(.error, error)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("login.error")
                if session.serverProblem != nil && problem == nil {
                    SparkLink(FlimmerLinks.runningServerTitle, destination: FlimmerLinks.runningServerManual)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("login.serverHelp")
                }
            }

            Button(action: submit) {
                Group {
                    if isWorking { ProgressView().controlSize(.small) } else { Text(actionTitle) }
                }
                .frame(maxWidth: .infinity)
            }
            .sparkDefaultAction()
            .controlSize(.large)
            .sparkProminentButton()
            .disabled(!canSubmit || isWorking)
            .accessibilityLabel(isWorking ? L("common.working") : actionTitle)
            .accessibilityIdentifier("login.submit")

            links
        }
        .padding(28)
        .frame(width: 360)
        .fixedSize()
        .background(.background.secondary, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { focus = .email }
        .navigationTitle("Flimmer") // i18n:ok the product name
    }

    // MARK: Per mode

    private var title: String {
        switch mode {
        case .signIn: L("login.title.signIn")
        case .register: L("login.title.register")
        case .forgot: L("login.title.forgot")
        case .reset: L("login.title.reset")
        case .invite: L("login.invite.title")
        }
    }

    private var subtitle: String? {
        switch mode {
        case .signIn: nil
        case .register: L("login.subtitle.register")
        case .forgot: L("login.subtitle.forgot")
        case .reset: L("login.subtitle.reset")
        case .invite: L("login.invite.subtitle")
        }
    }

    private var actionTitle: String {
        switch mode {
        case .signIn: L("login.action.signIn")
        case .register: L("login.action.register")
        case .forgot: L("login.action.forgot")
        case .reset: L("login.action.reset")
        case .invite: L("login.invite.action")
        }
    }

    /// The server address, always visible: each user signs in to their own server.
    private var serverField: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 6) {
            field(L("login.server")) {
                TextField(L("login.server"), text: $session.serverURLString, prompt: Text(AppSession.defaultServer))
                    .followsAccessibilityValue($session.serverURLString)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .onSubmit { focus = mode == .reset ? .code : .email }
                    .onChange(of: session.serverURLString) { if session.serverProblem != nil { session.lastError = nil } }
                    .accessibilityIdentifier("login.server")
            }
            Text(FlimmerLinks.serverHint(lead: L("login.serverLead")))
                .sparkMarkdownLinks()
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("login.serverHint")
        }
    }

    @ViewBuilder
    private var fields: some View {
        if mode == .invite {
            field(L("login.invite.field")) {
                TextField(L("login.invite.field"), text: $inviteText, prompt: Text(verbatim: "\(InviteLink.scheme(for: .current))://invite?server=…&token=…"))
                    .followsAccessibilityValue($inviteText)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .invite)
                    .onSubmit(submit)
                    .onChange(of: inviteText) { inviteProblem = nil }
                    .accessibilityIdentifier("login.inviteLink")
            }
        } else {
            accountFields
        }
    }

    @ViewBuilder
    private var accountFields: some View {
        if mode == .register {
            field(L("login.name")) {
                TextField(L("login.name"), text: $name, prompt: Text(L("login.name.prompt")))
                    .followsAccessibilityValue($name)
                    .textContentType(.name)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .email }
                    .accessibilityIdentifier("login.name")
            }
        }
        if mode != .reset {
            field(L("login.email")) {
                TextField(L("login.email"), text: $email, prompt: Text(L("login.email.prompt")))
                    .followsAccessibilityValue($email)
                    .textContentType(.username)
                    .focused($focus, equals: .email)
                    .onSubmit { if mode == .forgot { submit() } else { focus = .password } }
                    .accessibilityIdentifier("login.email")
            }
        } else {
            field(L("login.code")) {
                TextField(L("login.code"), text: $resetCode, prompt: Text(verbatim: "…/reset-password?token=…"))
                    .followsAccessibilityValue($resetCode)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .code)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("login.resetCode")
            }
        }
        if mode != .forgot {
            field(mode == .signIn ? L("login.password") : L("login.newPassword")) {
                SecureField(L("login.password"), text: $password)
                    .followsAccessibilityValue($password)
                    .textContentType(mode == .signIn ? .password : .newPassword)
                    .focused($focus, equals: .password)
                    .onSubmit { if mode == .signIn { submit() } else { focus = .confirmation } }
                    .accessibilityIdentifier("login.password")
            }
        }
        if mode == .register || mode == .reset {
            field(L("login.repeatPassword")) {
                SecureField(L("login.repeatPassword"), text: $confirmation)
                    .followsAccessibilityValue($confirmation)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .confirmation)
                    .onSubmit(submit)
                    .accessibilityIdentifier("login.confirmation")
            }
        }
    }

    @ViewBuilder
    private var links: some View {
        HStack {
            switch mode {
            case .signIn:
                Button(L("login.title.forgot")) { switchTo(.forgot) }
                    .accessibilityIdentifier("login.toForgot")
                Spacer()
                Button(L("login.action.register")) { switchTo(.register) }
                    .accessibilityIdentifier("login.toRegister")
            case .register, .reset, .invite:
                Button(L("login.backToSignIn")) { switchTo(.signIn) }
                    .accessibilityIdentifier("login.toSignIn")
                Spacer()
            case .forgot:
                Button(L("common.back")) { switchTo(.signIn) }
                    .accessibilityIdentifier("login.toSignIn")
                Spacer()
                Button(L("login.haveCode")) { switchTo(.reset) }
                    .accessibilityIdentifier("login.toReset")
            }
        }
        .sparkLinkButton()
        .font(.callout)
        if mode == .signIn {
            Button(L("login.invite.link")) { switchTo(.invite) }
                .sparkLinkButton()
                .font(.callout)
                .accessibilityIdentifier("login.toInvite")
        }
    }

    /// A problem with what is typed, shown only once there is something to judge.
    private var problem: String? {
        switch mode {
        case .register, .reset:
            guard !password.isEmpty, !confirmation.isEmpty else { return nil }
            return AccountRules.passwordProblem(password, confirmation: confirmation)
        default: return nil
        }
    }

    private var canSubmit: Bool {
        let mail = email.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .signIn: return !mail.isEmpty && !password.isEmpty
        case .register:
            return !name.trimmingCharacters(in: .whitespaces).isEmpty && AccountRules.looksLikeEmail(mail)
                && AccountRules.passwordProblem(password, confirmation: confirmation) == nil
        case .forgot: return AccountRules.looksLikeEmail(mail)
        case .reset:
            return AccountRules.resetToken(from: resetCode) != nil
                && AccountRules.passwordProblem(password, confirmation: confirmation) == nil
        case .invite: return InviteLink.looksLikeInviteLink(inviteText)
        }
    }

    private func switchTo(_ new: Mode) {
        mode = new
        notice = nil
        inviteProblem = nil
        session.lastError = nil
        password = ""; confirmation = ""
        focus = new == .register ? .name : new == .reset ? .code : new == .invite ? .invite : .email
    }

    /// A field with its label above it and a visible border.
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            // `.labelsHidden()` also hides the title from VoiceOver, so the field gets it back.
            content()
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .accessibilityLabel(label)
        }
    }

    private func submit() {
        guard canSubmit, !isWorking else { return }
        // The link opens its sheet (nothing is sent before the user acts there); never kept here.
        if mode == .invite {
            if let failure = InviteLinkInbox.shared.receive(text: inviteText) {
                inviteProblem = failure.localizedDescription
            } else {
                inviteText = ""
                switchTo(.signIn)
            }
            return
        }
        isWorking = true
        notice = nil
        let mail = email.trimmingCharacters(in: .whitespaces)
        Task {
            defer { isWorking = false }
            switch mode {
            case .signIn:
                await session.signIn(email: mail, password: password)
            case .register:
                await session.register(name: name.trimmingCharacters(in: .whitespaces), email: mail, password: password)
            case .forgot:
                if await session.requestPasswordReset(email: mail) {
                    mode = .reset
                    notice = L("login.notice.linkSent", mail)
                    focus = .code
                }
            case .invite:
                break
            case .reset:
                guard let token = AccountRules.resetToken(from: resetCode) else { return }
                if await session.resetPassword(token: token, newPassword: password) {
                    let newPassword = password
                    mode = .signIn
                    password = newPassword
                    confirmation = ""; resetCode = ""
                    notice = L("login.notice.passwordChanged")
                    focus = .email
                }
            }
        }
    }
}
