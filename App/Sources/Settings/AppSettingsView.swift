import SwiftUI
import SparkKit

/// Flimmer > Inställningar… (⌘,): settings that belong to this Mac and this account — who is
/// signed in, which server the app talks to, and the local cost assumptions. Settings that
/// the server stores for everyone in a workspace (name, default models, API keys, enabled
/// models, members) are in `WorkspaceSettingsSheet` ("Inställningar för arbetsytan…").
struct AppSettingsView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        // The selection is `SettingsNavigation`'s, so "Lägg in nyckeln…" can open Arbetssätt.
        @Bindable var navigation = SettingsNavigation.shared
        TabView(selection: $navigation.tab) {
            Tab(L("settings.tab.general"), systemImage: "gearshape", value: SettingsNavigation.Tab.general) { GeneralSettingsPane() }
            Tab(session.isLocal ? L("settings.tab.profile") : L("common.account"), systemImage: "person.crop.circle", value: SettingsNavigation.Tab.account) { AccountSettingsPane() }
            Tab(L("settings.tab.mode"), systemImage: "laptopcomputer.and.arrow.down", value: SettingsNavigation.Tab.mode) { ModeSettingsPane() }
            if !session.isLocal {
                Tab(L("settings.tab.server"), systemImage: "network", value: SettingsNavigation.Tab.server) { ServerSettingsPane() }
            }
            Tab(L("settings.tab.costs"), systemImage: "banknote", value: SettingsNavigation.Tab.costs) {
                Form { CostRatesEditor() }.formStyle(.grouped)
            }
            Tab(L("settings.tab.ai"), systemImage: "text.bubble", value: SettingsNavigation.Tab.ai) { AISettingsPane() }
            Tab(L("settings.tab.agents"), systemImage: "sparkles", value: SettingsNavigation.Tab.agents) { AgentSettingsPane() }
        }
        .frame(width: 560, height: 480)
        // Closing with something unsaved asks first: ⌘W and the red button through the
        // window's delegate, Esc here, and quitting through `QuitController`.
        .background(SettingsWindowHook())
        .onExitCommand { SettingsWindowCloser.requestClose() }
        .onAppear { closeGuard.save = { [session] in await SettingsSaving.saveAll(session: session) } }
        .holdsQuit("settings.unsaved", L("settings.unsaved.quitHold"), when: closeGuard.drafts.isDirty)
        .alert(closeGuard.title, isPresented: Binding(get: { closeGuard.asking }, set: { if !$0 { closeGuard.asking = false } })) {
            // Spara is the default (it costs nothing and destroys nothing), Släng is never, and Esc is Avbryt.
            Button(L("common.save")) { Task { await closeGuard.answer(.save) } }
                .sparkDefaultAction()
                .accessibilityIdentifier("settings.unsaved.save")
            Button(L("toolSheet.unsaved.discard"), role: .destructive) { Task { await closeGuard.answer(.discard) } }
                .accessibilityIdentifier("settings.unsaved.discard")
            Button(L("common.cancel"), role: .cancel) { Task { await closeGuard.answer(SettingsCloseGuard.escapeAnswer) } }
                .accessibilityIdentifier("settings.unsaved.cancel")
        } message: {
            Text(closeGuard.message)
        }
    }

    private var closeGuard: SettingsCloseGuard { .shared }
}

/// Spara in the Settings window's question: what the forms' own Spara do, for every part that is
/// unsaved (keys to the Keychain only, the name to the server). True when all of it was saved;
/// a failure is said in its form.
@MainActor
enum SettingsSaving {
    static func saveAll(session: AppSession) async -> Bool {
        let drafts = SettingsCloseGuard.shared.drafts
        var saved = true
        let keys = drafts.keysToSave
        if !keys.isEmpty {
            saved = await LocalAIKeysSection.storeKeys(keys.mapValues { Optional($0) }, session: session) && saved
        }
        if drafts.nameToSave != nil {
            saved = await saveName(session: session) != nil && saved
        }
        return saved
    }

    /// The account's name as typed: nil when it was not saved (`message` says why).
    static func saveName(session: AppSession) async -> String? {
        let drafts = SettingsCloseGuard.shared.drafts
        guard let name = drafts.nameToSave else { return nil }
        do {
            let user = try await session.api.updateProfile(name: name)
            session.updateUser(user)
            drafts.accountName.markSaved(user.name)
            lastNameMessage = L("settings.profile.nameSaved")
            return user.name
        } catch {
            lastNameMessage = UserFacingError.message(for: error)
            return nil
        }
    }

    /// What the last save of the name said (the account pane shows it).
    static var lastNameMessage: String?
}

/// Allmänt: the updates. There is no appearance choice: Flimmer is always dark.
private struct GeneralSettingsPane: View {
    var body: some View {
        Form {
            AutomaticUpdatesSection()
        }
        .formStyle(.grouped)
    }
}

private struct AccountSettingsPane: View {
    @Environment(AppSession.self) private var session
    @State private var confirmSignOut = false
    /// Drafts saved on this Mac are asked about before the sign-out.
    @State private var signOut = SignOutFlow()
    /// The typed name is the Settings window's draft (SparkKit `SettingsDrafts`): it
    /// outlives a switch of tabs, and closing the window with it unsaved asks first.
    private var drafts: SettingsDrafts { SettingsCloseGuard.shared.drafts }
    private var name: String { drafts.accountName.value }
    @State private var savingName = false
    @State private var nameMessage: String?
    @State private var showPassword = false
    @State private var choosingAvatar = false
    @State private var avatarWorking = false
    @State private var avatarError: String?

    var body: some View {
        Form {
            if let user = session.user {
                Section(L("settings.tab.profile")) {
                    LabeledContent(L("settings.profile.picture")) {
                        HStack(spacing: 10) {
                            avatar(user)
                            if avatarWorking { ProgressView().controlSize(.small) }
                            Button(L("settings.profile.choosePicture")) { choosingAvatar = true }
                                .disabled(avatarWorking)
                                .accessibilityIdentifier("account.chooseAvatar")
                        }
                    }
                    LabeledContent(L("common.name")) {
                        HStack {
                            TextField(L("common.name"), text: Binding(get: { drafts.accountName.value }, set: { drafts.accountName.value = $0 }))
                                .followsAccessibilityValue(Binding(get: { drafts.accountName.value }, set: { drafts.accountName.value = $0 }))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 220)
                                .onSubmit(saveName)
                                .accessibilityIdentifier("account.name")
                            Button(L("common.save"), action: saveName)
                                .disabled(trimmedName.isEmpty || trimmedName == user.name || savingName)
                                .accessibilityIdentifier("account.saveName")
                        }
                    }
                    if !session.isLocal { LabeledContent(L("login.email"), value: user.email) }
                    if let nameMessage { Text(nameMessage).font(.caption).foregroundStyle(.secondary) }
                    if let avatarError { StatusLabel(.error, avatarError).font(.caption) }
                }
                if session.isLocal {
                    Section {} footer: {
                        Text(L("settings.profile.localNote"))
                    }
                } else {
                    Section {
                        Button(L("settings.password.change.button")) { showPassword = true }
                            .accessibilityIdentifier("account.changePassword")
                        Button(L("settings.signOut.button"), role: .destructive) { confirmSignOut = true }
                    } footer: {
                        Text(L("settings.profile.footer"))
                    }
                }
            } else {
                Section {
                    Label(L("settings.notSignedIn"), systemImage: "person.crop.circle.badge.xmark").foregroundStyle(.secondary)
                } footer: {
                    Text(L("settings.notSignedIn.text"))
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { drafts.accountName.adoptSaved(session.user?.name ?? "") }
        .onChange(of: session.user?.name) { _, new in drafts.accountName.adoptSaved(new ?? "") }
        .fileImporter(isPresented: $choosingAvatar, allowedContentTypes: [.png, .jpeg, .webP, .gif]) { result in
            if case .success(let url) = result { uploadAvatar(url) }
        }
        .appSheet(isPresented: $showPassword) { ChangePasswordSheet() }
        .confirmationDialog(L("settings.signOut.question"), isPresented: $confirmSignOut) {
            // The drafts' question comes after this one has closed.
            Button(L("browser.signOut"), role: .destructive) { DispatchQueue.main.async { signOut.start(session) } }
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("settings.signOut.text"))
        }
        .signOutDraftsQuestion(signOut, session: session)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    @ViewBuilder
    private func avatar(_ user: User) -> some View {
        Group {
            if let url = user.avatarUrl.flatMap({ session.api.resolveMediaURL($0) }) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(.circle)
        .accessibilityLabel(L("settings.profile.picture"))
    }

    private func saveName() {
        guard !trimmedName.isEmpty, trimmedName != session.user?.name, !savingName else { return }
        savingName = true
        Task {
            defer { savingName = false }
            _ = await SettingsSaving.saveName(session: session)
            nameMessage = SettingsSaving.lastNameMessage
        }
    }

    private func uploadAvatar(_ file: URL) {
        avatarWorking = true
        avatarError = nil
        Task {
            defer { avatarWorking = false }
            do { session.updateUser(try await session.api.uploadAvatar(file)) } catch {
                avatarError = UserFacingError.message(for: error)
            }
        }
    }
}

private struct ChangePasswordSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            LabeledContent(L("settings.password.current")) {
                SecureField(L("settings.password.current.spoken"), text: $current)
                    .followsAccessibilityValue($current)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .accessibilityIdentifier("password.current")
            }
            LabeledContent(L("settings.password.new")) {
                SecureField(L("login.newPassword"), text: $new)
                    .followsAccessibilityValue($new)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("password.new")
            }
            LabeledContent(L("settings.password.repeat")) {
                SecureField(L("settings.password.repeat.spoken"), text: $confirmation)
                    .followsAccessibilityValue($confirmation)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("password.confirmation")
            }
            if let message = error ?? (confirmation.isEmpty ? nil : AccountRules.passwordProblem(new, confirmation: confirmation)) {
                StatusLabel(.error, message)
            }
        }
        .formStyle(.grouped)
        .toolSheetForm(L("settings.password.change"), size: .small) {
            ToolSheetFormActions(confirmTitle: L("settings.password.change"),
                                 isDisabled: current.isEmpty || AccountRules.passwordProblem(new, confirmation: confirmation) != nil,
                                 isWorking: working) {
                working = true
                Task {
                    defer { working = false }
                    do {
                        try await session.api.changePassword(current: current, new: new)
                        dismiss()
                    } catch { self.error = UserFacingError.message(for: error) }
                }
            }
        }
    }
}

private struct ServerSettingsPane: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        @Bindable var session = session
        Form {
            Section {
                if session.phase == .signedIn {
                    LabeledContent(L("login.server")) {
                        Text(session.serverURLString).font(.body.monospaced()).textSelection(.enabled)
                    }
                } else {
                    LabeledContent(L("login.server")) {
                        TextField(L("login.server"), text: $session.serverURLString, prompt: Text(AppSession.defaultServer))
                            .followsAccessibilityValue($session.serverURLString)
                            .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
                            .autocorrectionDisabled()
                    }
                }
            } footer: {
                Text(FlimmerLinks.serverHint(lead: session.phase == .signedIn
                     ? L("settings.server.lead.signedIn")
                     : L("settings.server.lead")))
                .sparkMarkdownLinks()
            }
            // Only when the server itself says so (never in local mode, nothing from an older server).
            if session.showsAutoAnalyzeNotice {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AutoAnalyzeNotice.title(session.serverInfo))
                            Text(AutoAnalyzeNotice.price(session.serverInfo))
                            Text(AutoAnalyzeNotice.detail).font(.callout).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "sparkle.magnifyingglass").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(AutoAnalyzeNotice.accessibilityLabel(session.serverInfo))
                    .accessibilityIdentifier("server.autoAnalyzeNotice")
                    // No key of the server's own: nothing is analysed and nothing is charged.
                    if let noKey = AutoAnalyzeNotice.noServerKeyLine(session.serverInfo) {
                        StatusLabel(.warning, noKey)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("server.autoAnalyzeNotice.noKey")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
