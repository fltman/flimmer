import SwiftUI
import AppKit
import SparkKit

/// Workspace settings ("Inställningar för arbetsytan…"): what the server stores for everyone
/// in the workspace — name and default models, provider API keys, which models are enabled,
/// members and custom (OpenAI-compatible) image models. Owners/admins edit; others read.
/// Things that belong to this Mac or this account (sign-in, server address, cost assumptions)
/// are in the app's own Inställningar window (`AppSettingsView`, ⌘,).
struct WorkspaceSettingsSheet: View {
    let workspace: Workspace
    @Environment(AppSession.self) private var app
    @State private var tab: Tab

    /// `initialTab` lets the prompt bar's ”Lägg till API-nyckel…” land on the keys.
    init(workspace: Workspace, initialTab: Tab = .general) {
        self.workspace = workspace
        _tab = State(initialValue: initialTab)
    }
    @State private var settings: WorkspaceSettings?
    @State private var error: String?
    /// The buttons that wait on the server (Spara nyckel, Ta bort, a member's role, Lägg till):
    /// held by the sheet, so a tab switch in the middle of a call does not let a second one go.
    @State private var work = InFlight<String>()
    /// What is unsaved in every tab, above the tabs: a tab switch throws a pane away, not what
    /// was written in it. A pasted key is only here, in memory.
    @State private var drafts = WorkspaceSettingsDraft()
    /// Klar and Esc ask Spara / Släng / Avbryt while something is unsaved.
    @State private var closeGuard = ToolSheetCloseGuard()

    enum Tab: String, CaseIterable, Identifiable {
        case general, keys, models, members, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: L("settings.tab.general")
            case .keys: L("wsSettings.tab.keys")
            case .models: L("wsSettings.tab.models")
            case .members: L("members.title")
            case .custom: L("wsSettings.tab.custom")
            }
        }
    }

    /// `WorkspaceAccess`: the one answer, also behind the prompt bar's "Lägg till API-nyckel…".
    private var isAdmin: Bool { WorkspaceAccess.canManage(workspace: workspace, userId: app.user?.id) ?? false }

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker(L("wsSettings.section"), selection: $tab) {
                // A tab with something unsaved says so.
                ForEach(Tab.allCases) { tab in
                    Text(tab.part.map { drafts.unsavedParts.contains($0) } == true ? L("wsSettings.tab.unsaved", tab.title) : tab.title).tag(tab)
                }
            }
            .sparkSegmented().labelsHidden().fixedSize().padding(.vertical, 10)
            Divider()
            Group {
                if let settings {
                    switch tab {
                    case .general: GeneralPane(workspace: workspace, settings: settings, canEdit: isAdmin, drafts: drafts, reload: load)
                    case .keys:
                        // Local mode: the keys are this Mac's, in the Keychain, never on a server.
                        if app.isLocal {
                            Form { LocalAIKeysSection() }.formStyle(.grouped)
                        } else {
                            KeysPane(workspace: workspace, settings: settings, canEdit: isAdmin, work: work, drafts: drafts, reload: load)
                        }
                    case .models: ModelsPane(workspace: workspace, canEdit: isAdmin, api: app.api)
                    case .members:
                        if app.isLocal {
                            CollaborationNotice(title: L("members.title"), detail: L("members.localNotice"))
                        } else {
                            MembersPane(workspace: workspace, settings: settings, canEdit: isAdmin, work: work, drafts: drafts, reload: load)
                        }
                    case .custom: CustomModelsPane(workspace: workspace, canEdit: isAdmin, work: work, drafts: drafts)
                    }
                } else if let error {
                    ContentUnavailableView(L("wsSettings.loadFailed"), systemImage: StatusKind.errorSymbol, description: Text(error))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if !isAdmin {
                Label(L("wsSettings.readOnly"), systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary).padding(8)
            }
        }
        .toolSheet(L("wsSettings.title"), subtitle: workspace.name, size: .medium, closeGuard: closeGuard)
        .task { await load() }
        .onChange(of: drafts.unsavedParts, initial: true) { _, parts in
            closeGuard.isDirty = !parts.isEmpty
            closeGuard.name = workspace.name
            closeGuard.detail = parts.isEmpty ? nil : L("wsSettings.unsavedParts", drafts.unsavedList)
            closeGuard.save = { await saveAll() }
            closeGuard.discard = { drafts.discardAll() }
        }
        // Only the general values were held before; now anything unsaved holds a quit.
        .holdsQuit("workspaceSettings.drafts", L("wsSettings.quitHold"), when: !drafts.unsavedParts.isEmpty)
    }

    private func load() async {
        do { settings = try await app.api.workspaceSettings(workspace.id) } catch { self.error = UserFacingError.message(for: error) }
    }

    /// Spara in "Spara ändringarna?": each unsaved part in turn. When one fails, the sheet stays
    /// on that part's tab with the reason there.
    private func saveAll() async -> Bool {
        let saving = WorkspaceSettingsSaving(api: app.api, workspace: workspace, drafts: drafts, work: work, app: app)
        for part in drafts.unsavedParts {
            let ok: Bool
            switch part {
            case .general: ok = await saving.general()
            case .keys: ok = await saving.keys()
            case .custom: ok = await saving.custom()
            case .members: ok = await saving.member(role: "editor")
            }
            if !ok { tab = Tab(part); return false }
        }
        await load()
        return true
    }
}

extension WorkspaceSettingsSheet.Tab {
    /// The part of the draft a tab holds (none for Modeller: its switches save at once).
    var part: WorkspaceSettingsDraft.Part? {
        switch self {
        case .general: .general
        case .keys: .keys
        case .custom: .custom
        case .members: .members
        case .models: nil
        }
    }

    init(_ part: WorkspaceSettingsDraft.Part) {
        switch part {
        case .general: self = .general
        case .keys: self = .keys
        case .custom: self = .custom
        case .members: self = .members
        }
    }
}

/// The saves of the settings' parts, the same from a pane's own button and from the close
/// question's Spara. What each did is a note in the draft, shown in its pane.
@MainActor
struct WorkspaceSettingsSaving {
    let api: APIClient
    let workspace: Workspace
    let drafts: WorkspaceSettingsDraft
    let work: InFlight<String>
    let app: AppSession

    func general() async -> Bool {
        func v(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespaces); return t.isEmpty ? nil : t }
        func c(_ old: String, _ new: String) -> PatchField<String>? { WorkspaceSettingsPatch.change(from: old, to: new) }
        let sent = drafts.general.value, before = drafts.general.saved
        guard !sent.name.trimmingCharacters(in: .whitespaces).isEmpty else {
            drafts.notes["general"] = SettingsNote(L("wsSettings.nameNeeded"), failed: true)
            return false
        }
        var ok = false
        await work.run("general") {
            do {
                // Only what changed is sent; a model set back to ”Serverns standard” is cleared.
                try await api.updateWorkspaceSettings(workspace.id, WorkspaceSettingsPatch(
                    name: v(sent.name), defaultModel: c(before.image, sent.image), defaultVideoModel: c(before.video, sent.video),
                    defaultChatModel: c(before.chat, sent.chat), defaultScriptModel: c(before.script, sent.script),
                    defaultVisionModel: c(before.vision, sent.vision), defaultLipsyncModel: c(before.lipsync, sent.lipsync),
                    defaultContinuityModel: c(before.continuity, sent.continuity),
                    falUploadAccess: sent.falAccess == before.falAccess ? nil : sent.falAccess))
                drafts.general.markSaved(sent)
                drafts.notes["general"] = SettingsNote(L("wsSettings.saved"), failed: false)
                ok = true
            } catch { drafts.notes["general"] = SettingsNote(UserFacingError.message(for: error), failed: true) }
        }
        return ok
    }

    /// Every pasted key, one provider at a time.
    func keys() async -> Bool {
        var ok = true
        for (provider, text) in drafts.keys {
            let key = text.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { drafts.keys[provider] = nil; continue }
            if !(await self.key(provider)) { ok = false }
        }
        return ok
    }

    func key(_ provider: APIProvider) async -> Bool {
        let noteKey = "key.\(provider.rawValue)"
        guard let key = drafts.keys[provider]?.trimmingCharacters(in: .whitespaces), key.count >= 8 else {
            drafts.notes[noteKey] = SettingsNote(L("wsSettings.keys.tooShort"), failed: true)
            return false
        }
        var ok = false
        // A second click or Return while it is on its way does nothing.
        await work.run(noteKey) {
            do {
                let masked = try await api.setAPIKey(workspace.id, provider: provider, key: key)
                // The workspace's open projects read their models and prices again.
                KeyChangeSignal.shared.workspaceKeysChanged(workspace.id)
                drafts.keys[provider] = nil
                drafts.notes[noteKey] = SettingsNote(L("wsSettings.keys.savedAs", masked), failed: false)
                ok = true
            } catch {
                drafts.notes[noteKey] = SettingsNote(UserFacingError.message(for: error), failed: true)
            }
        }
        return ok
    }

    /// Lägg till: one model per click, however many clicks.
    func custom() async -> Bool {
        let draft = drafts.custom
        guard draft.isComplete else {
            drafts.notes["custom"] = SettingsNote(L("wsSettings.custom.incomplete"), failed: true)
            return false
        }
        var ok = false
        await work.run("custom.add") {
            do {
                let apiKey = draft.apiKey
                let m = try await api.addCustomModel(workspace.id, name: draft.name, modelId: draft.modelId, baseUrl: draft.baseUrl, apiKey: apiKey)
                // Local mode: the model's key lives in the Keychain, never in the local database.
                await app.localCustomModelAdded(id: m.id, key: apiKey)
                if drafts.custom == draft { drafts.custom = CustomModelDraft() }
                drafts.notes["custom"] = SettingsNote(L("wsSettings.custom.added", m.name), failed: false)
                ok = true
            } catch { drafts.notes["custom"] = SettingsNote(UserFacingError.message(for: error), failed: true) }
        }
        return ok
    }

    /// Lägg till (a member): a second click or Return while it is on its way adds nobody twice.
    func member(role: String) async -> Bool {
        let typed = drafts.memberEmail
        guard typed.contains("@") else {
            drafts.notes["members"] = SettingsNote(L("members.email.invalid"), failed: true)
            return false
        }
        var ok = false
        await work.run("member.add") {
            do {
                try await api.addWorkspaceMember(workspace.id, email: typed.trimmingCharacters(in: .whitespaces), role: role)
                if drafts.memberEmail == typed { drafts.memberEmail = "" }
                drafts.notes["members"] = nil
                ok = true
            } catch { drafts.notes["members"] = SettingsNote(UserFacingError.message(for: error), failed: true) }
        }
        return ok
    }
}

// MARK: - Shared pieces

/// The small spinner beside a button whose call is on its way (within 100 ms).
struct WorkingMark: View {
    var body: some View {
        ProgressView().controlSize(.small)
            .help(L("common.working"))
            .accessibilityLabel(L("common.working"))
    }
}

private extension View {
    /// A text field that looks like one: bordered, with its label kept for VoiceOver.
    func visibleField() -> some View {
        labelsHidden().textFieldStyle(.roundedBorder)
    }
}

/// A text/vision model: enabled models by name, the server default, or an id typed by hand.
private struct TextModelPicker: View {
    let title: String
    /// "Modell-id för chatt och copilot": the label of the field for an id of one's own.
    let idTitle: String
    @Binding var id: String
    let options: [DiscoveredModel]
    @State private var custom = false

    private static let customTag = "\u{1}custom"
    private var isKnown: Bool { id.isEmpty || options.contains { $0.id == id } }
    private var showsField: Bool { custom || !isKnown }

    var body: some View {
        // action: sheets.standardmodeller
        Picker(title, selection: Binding(
            get: { showsField ? Self.customTag : id },
            set: { new in
                if new == Self.customTag { custom = true } else { custom = false; id = new }
            })) {
            Text(L("wsSettings.models.serverDefault")).tag("")
            ForEach(options) { Text($0.name).tag($0.id) }
            Divider()
            Text(L("wsSettings.models.customId")).tag(Self.customTag)
        }
        if showsField {
            LabeledContent(idTitle) {
                TextField(idTitle, text: $id, prompt: Text(L("wsSettings.models.idPrompt")))
                    .followsAccessibilityValue($id)
                    .visibleField().font(.body.monospaced()).autocorrectionDisabled()
                    .frame(maxWidth: 300)
            }
        }
    }
}

// MARK: - General

private struct GeneralPane: View {
    let workspace: Workspace
    let settings: WorkspaceSettings
    let canEdit: Bool
    /// The values live above the tabs (`WorkspaceSettingsDraft.general`): a tab switch keeps
    /// them, and a reload after a save elsewhere never writes over what was typed.
    @Bindable var drafts: WorkspaceSettingsDraft
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var catalog = ModelCatalog()
    /// Enabled text models, for the chat/script/vision pickers.
    @State private var textModels: [DiscoveredModel] = []
    /// How many client links the workspace's projects have (asked for by an owner or
    /// administrator against a server; nil from a server that cannot say, and until it answers).
    @State private var shareSummary: ShareLinkSummary?

    private var isDirty: Bool { drafts.general.isDirty }
    private var values: WorkspaceGeneralValues { drafts.general.value }
    private var saving: Bool { drafts.notes["general.saving"] != nil }
    private var note: SettingsNote? { drafts.notes["general"] }

    private func loadShareSummary() async {
        guard canEdit, !app.isLocal else { return }
        shareSummary = try? await app.api.shareLinkSummary(workspaceId: workspace.id)
    }

    var body: some View {
        Form {
            Section(L("common.workspace")) {
                LabeledContent(L("common.name")) {
                    // action: sheets.arbetsytansNamn
                    TextField(L("common.name"), text: $drafts.general.value.name).followsAccessibilityValue($drafts.general.value.name).visibleField().frame(maxWidth: 300)
                }
            }
            // Every share link of the workspace at once, for its owner and administrators.
            if canEdit, !app.isLocal, let shareSummary { WorkspaceShareLinksSection(workspace: workspace, summary: shareSummary) { await loadShareSummary() } }
            Section {
                // action: sheets.standardmodeller
                Picker(L("wsSettings.models.image"), selection: $drafts.general.value.image) {
                    Text(L("wsSettings.models.serverDefault")).tag("")
                    // Keep the saved default selectable even if it isn't in the catalog right now.
                    if !values.image.isEmpty, !catalog.models.contains(where: { $0.id == values.image }) {
                        Text(WorkspaceSettingsText.storedModelLabel(values.image)).tag(values.image)
                    }
                    ForEach(catalog.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                // action: sheets.standardmodeller
                Picker(L("wsSettings.models.video"), selection: $drafts.general.value.video) {
                    Text(L("wsSettings.models.serverDefault")).tag("")
                    if !values.video.isEmpty, !catalog.videoModels.contains(where: { $0.id == values.video }) {
                        Text(WorkspaceSettingsText.storedModelLabel(values.video)).tag(values.video)
                    }
                    ForEach(catalog.videoModels, id: \.id) { Text($0.name).tag($0.id) }
                }
                TextModelPicker(title: L("wsSettings.models.chat"), idTitle: L("wsSettings.models.chat.id"), id: $drafts.general.value.chat, options: textModels)
                TextModelPicker(title: L("wsSettings.models.script"), idTitle: L("wsSettings.models.script.id"), id: $drafts.general.value.script, options: textModels)
                TextModelPicker(title: L("wsSettings.models.vision"), idTitle: L("wsSettings.models.vision.id"), id: $drafts.general.value.vision, options: textModels)
                TextModelPicker(title: L("wsSettings.models.continuity"), idTitle: L("wsSettings.models.continuity.id"), id: $drafts.general.value.continuity, options: textModels)
                    .accessibilityIdentifier("settings.continuityModel")
                // The server runs exactly these and refuses any other (`LipsyncModels`), so there
                // is no "Eget modell-id…" here. A model stored earlier that it cannot run is shown as such.
                // action: sheets.standardmodeller
                Picker(L("wsSettings.models.lipsync"), selection: $drafts.general.value.lipsync) {
                    Text(L("wsSettings.models.none")).tag("")
                    if !values.lipsync.isEmpty, !LipsyncModels.isKnown(values.lipsync) {
                        Text(L("wsSettings.models.cannotRun", values.lipsync)).tag(values.lipsync)
                    }
                    ForEach(LipsyncModels.all, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("settings.lipsyncModel")
                // Lip sync has never answered a real call (the register): said where it is chosen.
                StatusLabel(.info, ServiceRegistry.untriedLine).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.lipsyncModel.untried")
            } header: {
                Text(L("wsSettings.models.defaults"))
            } footer: {
                Text(WorkspaceSettingsText.defaultModelsFooter)
            }
            // Shown by a server that has the setting (videoproducer from 2026-11-16).
            if settings.uploadAccess != nil {
                Section {
                    // action: sheets.falAtkomst
                    Picker(L("wsSettings.fal.access"), selection: $drafts.general.value.falAccess) {
                        ForEach(FalUploadAccess.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("settings.falUploadAccess")
                    .accessibilityHint(FalPrivacyText.accessFooter)
                } header: {
                    Text(L("wsSettings.fal.title"))
                } footer: {
                    Text(FalPrivacyText.accessFooter)
                }
            }
            // Shown by a server that asks for consent; acts at once, not through "Spara ändringar".
            if let consent = settings.audioCloudConsent {
                AudioConsentSection(workspace: workspace, consent: consent, reload: reload)
            }
            // Shown by a server that has the choice (videoproducer from 2026-11-20); acts at once.
            if let analysis = settings.autoAnalysis, analysis.ownKey != nil {
                AutoAnalysisKeySection(workspace: workspace, analysis: analysis, reload: reload)
            }
            Section {
                StatusLabel(.info, L("wsSettings.costNote"), prominent: false)
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .disabled(!canEdit)
        // Always in view, right under the fields it saves.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if canEdit {
                HStack(spacing: 10) {
                    if saving { ProgressView().controlSize(.small) }
                    if let note {
                        StatusLabel(note.failed ? .error : .success, note.text, prominent: note.failed)
                            .lineLimit(2)
                    } else if isDirty {
                        Text(L("wsSettings.unsaved")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    // action: sheets.arbetsytansInstallningarAterstall
                    Button(L("wsSettings.revert")) { drafts.general.revert(); drafts.notes["general"] = nil }
                        .disabled(!isDirty || saving)
                    // action: sheets.arbetsytansNamn, sheets.standardmodeller, sheets.falAtkomst
                    Button(L("wsSettings.save")) { Task { await save() } }
                        .sparkProminentButton()
                        .disabled(!isDirty || saving || values.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .font(.callout)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .onChange(of: values) { if isDirty { drafts.notes["general"] = nil } }
        .task {
            let loaded = WorkspaceGeneralValues(name: settings.name ?? workspace.name,
                                image: settings.defaultModel ?? "", video: settings.defaultVideoModel ?? "",
                                chat: settings.defaultChatModel ?? "", script: settings.defaultScriptModel ?? "",
                                vision: settings.defaultVisionModel ?? "",
                                continuity: settings.defaultContinuityModel ?? "", lipsync: settings.defaultLipsyncModel ?? "",
                                falAccess: settings.uploadAccess ?? .restricted)
            // A clean form follows the server; a changed one keeps what was typed.
            drafts.general.adoptSaved(loaded)
            await loadShareSummary()
            catalog = (try? await app.api.modelCatalog(workspaceId: workspace.id)) ?? ModelCatalog()
            // Names for the text models (a free listing of what the workspace's keys give access to).
            async let discovered = try? app.api.discoverModels(workspace.id)
            async let enabled = try? app.api.enabledModels(workspace.id)
            let on = Set(await enabled ?? [])
            let all = (await discovered ?? []).filter { on.contains($0.id) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            textModels = all.filter { $0.type == "text" || $0.type == "multimodal" }
        }
    }

    private func save() async {
        drafts.notes["general.saving"] = SettingsNote("", failed: false)
        defer { drafts.notes["general.saving"] = nil }
        let saving = WorkspaceSettingsSaving(api: app.api, workspace: workspace, drafts: drafts, work: InFlight<String>(), app: app)
        if await saving.general() { await reload() }
    }
}

/// Whether the Copilot may send a clip's sound to a cloud model: what is sent, where, who pays,
/// who allowed it and when. Turning it off withdraws the consent. Owners and admins change it
/// (the form around it is disabled for everyone else); everyone sees the state.
private struct AudioConsentSection: View {
    let workspace: Workspace
    let consent: AudioCloudConsent
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Section {
            // action: sheets.ljudTillMolnmodellSamtycke
            Toggle(AudioConsentTexts.settingsTitle, isOn: Binding(get: { consent.allowed }, set: { on in Task { await set(on) } }))
                .disabled(saving)
                .accessibilityIdentifier("settings.audioConsent")
            LabeledContent(L("wsSettings.audio.status"), value: AudioConsentTexts.settingsStatus(consent))
                .accessibilityIdentifier("settings.audioConsent.status")
            if let error {
                StatusLabel(.error, error).font(.callout)
            }
        } header: {
            Text(L("wsSettings.audio.title"))
        } footer: {
            Text(AudioConsentTexts.settingsDetail(consent))
        }
    }

    private func set(_ allowed: Bool) async {
        guard allowed != consent.allowed, !saving else { return }
        saving = true; defer { saving = false }
        do {
            _ = try await app.api.setAudioCloudConsent(workspace.id, allowed: allowed)
            error = nil
            await reload()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

/// "Använd vår nyckel för automatisk bildanalys": whether the server's automatic image analysis
/// runs on the workspace's own key in this workspace (videoproducer services/workspace-keys.ts
/// rule 4). Off by default: the server's key, and with none nothing is analysed and nothing is
/// charged. Owners and administrators change it (the form around it is disabled for everyone
/// else, and the server answers them 403); everyone sees whose key it runs on now.
private struct AutoAnalysisKeySection: View {
    let workspace: Workspace
    let analysis: WorkspaceAutoAnalysis
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let by = app.serverInfo?.autoAnalyzeBy
        Section {
            // action: sheets.automatiskAnalysMedEgenNyckel
            Toggle(L("wsSettings.autoAnalyzeOwnKey"), isOn: Binding(get: { analysis.ownKey == true }, set: { on in Task { await set(on) } }))
                .disabled(saving)
                .accessibilityIdentifier("settings.autoAnalyzeOwnKey")
            if analysis.on == false {
                StatusLabel(.info, L("wsSettings.autoAnalysis.serverOff"), prominent: false)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                switch analysis.key {
                case .workspace?:
                    StatusLabel(.info, L("wsSettings.autoAnalysis.key.workspace")).font(.callout)
                        .accessibilityIdentifier("settings.autoAnalysis.key")
                case .server?:
                    StatusLabel(.info, L("wsSettings.autoAnalysis.key.server")).font(.callout)
                        .accessibilityIdentifier("settings.autoAnalysis.key")
                case .noKey?:
                    StatusLabel(.warning, L("wsSettings.autoAnalysis.key.none")).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.autoAnalysis.key")
                case nil:
                    EmptyView()
                }
            }
            if let error {
                StatusLabel(.error, error).font(.callout)
            }
        } header: {
            Text(L("wsSettings.autoAnalyzeOwnKey.title"))
        } footer: {
            Text(L("wsSettings.autoAnalyzeOwnKey.footer", AutoAnalyzeNotice.serviceName(by), AutoAnalyzeNotice.priceText(by)))
        }
    }

    private func set(_ on: Bool) async {
        guard on != (analysis.ownKey == true), !saving else { return }
        saving = true; defer { saving = false }
        do {
            try await app.api.updateWorkspaceSettings(workspace.id, WorkspaceSettingsPatch(autoAnalyzeOwnKey: on))
            error = nil
            await reload()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

// MARK: - API keys

private struct KeysPane: View {
    let workspace: Workspace
    let settings: WorkspaceSettings
    let canEdit: Bool
    /// One call per provider: Spara and Ta bort take no second click while it is on its way.
    let work: InFlight<String>
    /// A pasted key lives above the tabs, only in memory (`WorkspaceSettingsDraft.keys`).
    let drafts: WorkspaceSettingsDraft
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var removing: APIProvider?

    var body: some View {
        Form {
            // For the workspace's owner and administrators (the server tells nobody else): the
            // keys are unencrypted in the server's database, and how that is put right.
            if let warning = KeyStorageNotice.warning(settings.keyStorage) {
                Section {
                    StatusLabel(.warning, warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("wsSettings.keys.storageWarning")
                }
            }
            Section {
                // The register's built services a workspace's key is used for (`ServiceRegistry`).
                ForEach(ServiceRegistry.workspaceProviders) { provider in
                    let masked = settings.apiKeys?[provider.rawValue] ?? nil
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(provider.title).font(.headline)
                            Spacer()
                            if let masked {
                                StatusLabel(.success, masked).font(.callout.monospaced())
                                    .accessibilityLabel(L("wsSettings.keys.saved.spoken", String(masked.suffix(4))))
                            } else {
                                Text(L("wsSettings.keys.none")).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Text(provider.usedFor).font(.caption).foregroundStyle(.secondary)
                        // A service, or a part of it, that has never answered a real call says so (rule 3).
                        if let untried = ServiceRegistry.untriedNote(provider, workspace: true) {
                            StatusLabel(.info, untried).font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("wsSettings.keys.untried.\(provider.rawValue)")
                        }
                        // A stored key the server can no longer read (its encryption key was
                        // changed): an error on this row, never a silent "no key".
                        if let problem = KeyStorageNotice.problem(for: provider, settings.keyStorage) {
                            StatusLabel(.error, problem).font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("wsSettings.keys.problem.\(provider.rawValue)")
                        }
                        // What the provider does with what is sent, where its key is entered. A
                        // server from before the fix does none of what the note says about fal.
                        if let note = provider.termsNote {
                            ProviderTermsNoteView(note: note,
                                                  replacement: provider == .fal && settings.uploadAccess == nil ? FalPrivacyText.oldServerNote : nil,
                                                  identifier: "settings.keys.terms.\(provider.rawValue)")
                        }
                        if canEdit {
                            // The field and its button sit together, so it is clear what Spara saves.
                            HStack(spacing: 8) {
                                // action: sheets.sparaEllerErsattApiNyckel
                                SecureField(masked == nil ? L("wsSettings.keys.new", provider.title) : L("wsSettings.keys.replace", provider.title),
                                            text: Binding(get: { drafts.keys[provider] ?? "" }, set: { drafts.keys[provider] = $0.isEmpty ? nil : $0 }),
                                            prompt: Text(masked == nil ? L("wsSettings.keys.paste") : L("wsSettings.keys.paste.replace")))
                                    .followsAccessibilityValue(Binding(get: { drafts.keys[provider] ?? "" }, set: { drafts.keys[provider] = $0.isEmpty ? nil : $0 }))
                                    .visibleField()
                                    .frame(maxWidth: 380)
                                    .onSubmit { Task { await save(provider) } }
                                // action: sheets.sparaEllerErsattApiNyckel
                                Button(masked == nil ? L("wsSettings.keys.save") : L("wsSettings.keys.replace.button")) { Task { await save(provider) } }
                                    .disabled(!isValid(provider) || work.isWorking(Self.key(provider)))
                                    .accessibilityLabel(masked == nil ? L("wsSettings.keys.save.spoken", provider.title) : L("wsSettings.keys.replace", provider.title))
                                if masked != nil {
                                    // action: sheets.taBortApiNyckel
                                    Button(L("wsSettings.keys.remove"), role: .destructive) { removing = provider }
                                        .disabled(work.isWorking(Self.key(provider)))
                                        .accessibilityLabel(L("wsSettings.keys.remove.spoken", provider.title))
                                        .accessibilityIdentifier("wsSettings.keys.remove.\(provider.rawValue)")
                                }
                                if work.isWorking(Self.key(provider)) { WorkingMark() }
                                Spacer(minLength: 0)
                            }
                        }
                        if let note = drafts.notes[Self.key(provider)] {
                            if note.failed {
                                StatusLabel(.error, note.text).font(.caption)
                            } else {
                                Text(note.text).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text(WorkspaceSettingsText.keysFooter)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(removing.map { L("wsSettings.keys.remove.question", $0.title) } ?? "", item: $removing) { provider in
            // action: sheets.taBortApiNyckel
            Button(L("wsSettings.keys.remove"), role: .destructive) { Task { await remove(provider) } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { provider in
            Text(L("wsSettings.keys.remove.text", provider.title))
        }
    }

    /// The target of a provider's calls: its key is saved or removed one call at a time.
    static func key(_ provider: APIProvider) -> String { "key.\(provider.rawValue)" }

    private func remove(_ provider: APIProvider) async {
        await work.run(Self.key(provider)) {
            do {
                try await app.api.removeAPIKey(workspace.id, provider: provider)
                KeyChangeSignal.shared.workspaceKeysChanged(workspace.id)
                drafts.notes[Self.key(provider)] = SettingsNote(L("wsSettings.keys.removed"), failed: false)
                await reload()
            } catch {
                drafts.notes[Self.key(provider)] = SettingsNote(UserFacingError.message(for: error), failed: true)
            }
        }
    }

    private func isValid(_ provider: APIProvider) -> Bool {
        (drafts.keys[provider] ?? "").trimmingCharacters(in: .whitespaces).count >= 8
    }

    private func save(_ provider: APIProvider) async {
        guard isValid(provider) else { return }
        // A second click or Return while it is on its way does nothing (`work.run(` in the saving).
        let saving = WorkspaceSettingsSaving(api: app.api, workspace: workspace, drafts: drafts, work: work, app: app)
        if await saving.key(provider) { await reload() }
    }
}

// MARK: - Models

private struct ModelsPane: View {
    let workspace: Workspace
    let canEdit: Bool
    @Environment(AppSession.self) private var app
    @State private var models: [DiscoveredModel] = []
    /// What the server had when the list was read.
    @State private var enabled: Set<String> = []
    /// The switches' calls: one at a time, the latest set wins, a failure puts the switch back
    /// (`LatestValueQueue`). Three quick clicks are two calls, in order, the last set last.
    @State private var queue: LatestValueQueue<String, Set<String>>

    init(workspace: Workspace, canEdit: Bool, api: APIClient) {
        self.workspace = workspace
        self.canEdit = canEdit
        let id = workspace.id
        _queue = State(initialValue: LatestValueQueue { _, ids in try await api.setEnabledModels(id, Array(ids)) })
    }

    /// What the switches show: the latest set, at once.
    private var shownEnabled: Set<String> { queue.shown("enabled") ?? enabled }
    @State private var type = "image"
    @State private var search = ""
    /// nil = every provider.
    @State private var provider: String?
    @State private var loading = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // action: chrome.visaEllerDolj
                Picker(L("common.type"), selection: $type) {
                    Text(L("wsSettings.models.image")).tag("image"); Text(L("wsSettings.models.video")).tag("video"); Text(L("wsSettings.models.text")).tag("text")
                }
                .sparkSegmented().fixedSize()
                // action: chrome.visaEllerDolj
                TextField(L("wsSettings.models.search"), text: $search, prompt: Text(L("wsSettings.models.search")))
                    .followsAccessibilityValue($search)
                    .visibleField().frame(maxWidth: 220)
                    .accessibilityLabel(L("wsSettings.models.search"))
                // action: chrome.visaEllerDolj
                Picker(L("wsSettings.models.provider"), selection: $provider) {
                    Text(L("wsSettings.models.allProviders")).tag(String?.none)
                    ForEach(People.providers(of: models), id: \.self) { Text($0).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize()
                .accessibilityIdentifier("settings.models.provider")
                Spacer()
                if queue.isSending("enabled") { WorkingMark() }
                Text(L("wsSettings.models.enabled", count: shownEnabled.count)).foregroundStyle(.secondary)
            }
            .padding(10)
            if let failure = queue.failure("enabled") {
                // Said at the list, and the switch is back where the server has it.
                StatusLabel(.error, L("wsSettings.models.notSaved", UserFacingError.message(for: failure)))
                    .font(.callout).padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wsSettings.models.notSaved")
            }
            List(filtered) { m in
                // action: sheets.slaPaEllerAvModeller
                Toggle(isOn: Binding(get: { shownEnabled.contains(m.id) }, set: { on in toggle(m.id, on) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(m.name)
                            Text(m.provider).font(.caption).padding(.horizontal, 5).background(.quaternary, in: .capsule)
                        }
                        HStack(spacing: 8) {
                            Text(m.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            if let p = price(m) { Text(p).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .disabled(!canEdit)
            }
            .overlay {
                if loading { ProgressView(L("wsSettings.models.loading")) }
                else if filtered.isEmpty { ContentUnavailableView(L("wsSettings.models.empty"), systemImage: "cpu", description: Text(L("wsSettings.models.empty.text"))) }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).padding(6) }
        }
        .task(id: type) { await load() }
    }

    private var filtered: [DiscoveredModel] {
        let q = search.lowercased()
        return models.filter { (type == "video" ? $0.type.hasPrefix("video") : $0.type == type || (type == "text" && $0.type == "multimodal"))
            && (provider == nil || $0.provider == provider)
            && (q.isEmpty || $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q)) }
    }

    private func price(_ m: DiscoveredModel) -> String? {
        guard let p = m.pricing else { return nil }
        // Negative prices mean "varies" (e.g. OpenRouter's routers).
        if let i = p.image ?? p.unitPrice, i >= 0 {
            let unit = (p.unit ?? "image").lowercased()
            let amount = CostEstimate.format(i, fractionDigits: 3)
            if unit.hasPrefix("image") { return L("wsSettings.price.perImage", amount) }
            if unit.hasPrefix("second") { return L("wsSettings.price.perSecond", amount) }
            if unit.hasPrefix("video") { return L("wsSettings.price.perVideo", amount) }
            return L("wsSettings.price.perUnit", amount, unit)
        }
        if let prompt = p.prompt, prompt >= 0 {
            return L("wsSettings.price.perMillionTokens", CostEstimate.format(prompt * 1_000_000, fractionDigits: 2))
        }
        return nil
    }

    private func load() async {
        loading = true; defer { loading = false }
        do {
            async let list = app.api.discoverModels(workspace.id)
            async let on = app.api.enabledModels(workspace.id)
            let (l, e) = try await (list, on)
            models = l.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            enabled = Set(e)
            queue.adopt("enabled", enabled)
        } catch { message = UserFacingError.message(for: error) }
    }

    /// Shows the new set at once; the server gets one call at a time, the latest set last.
    private func toggle(_ id: String, _ on: Bool) {
        var next = shownEnabled
        if on { next.insert(id) } else { next.remove(id) }
        queue.set("enabled", next, confirmed: enabled)
    }
}

// MARK: - Members

private struct MembersPane: View {
    let workspace: Workspace
    let settings: WorkspaceSettings
    let canEdit: Bool
    /// A member's role and Lägg till: one call at a time, no second click.
    let work: InFlight<String>
    /// The address being typed lives above the tabs (`WorkspaceSettingsDraft.memberEmail`).
    @Bindable var drafts: WorkspaceSettingsDraft
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var role = "editor"
    @State private var message: String?
    @State private var memberSearch = ""
    @State private var presence: [PresenceUser] = []

    var body: some View {
        Form {
            Section {
                if (settings.members ?? []).count > 5 {
                    TextField(L("members.search"), text: $memberSearch, prompt: Text(L("members.search.prompt")))
                        .followsAccessibilityValue($memberSearch)
                        .visibleField()
                        .accessibilityLabel(L("members.search"))
                        .accessibilityIdentifier("settings.members.search")
                }
                let shown = People.filter(settings.members ?? [], query: memberSearch)
                if shown.isEmpty, !memberSearch.isEmpty {
                    Text(L("members.noMatch", memberSearch)).foregroundStyle(.secondary)
                }
                ForEach(shown) { m in
                    let status = People.status(of: m.userId, in: presence)
                    HStack {
                        PresenceDot(status: status)
                        VStack(alignment: .leading) {
                            Text(m.displayName)
                            if let email = m.userEmail, m.userName?.isEmpty == false { Text(email).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if m.role == "owner" {
                            Text(L("project.role.owner")).foregroundStyle(.secondary)
                        } else {
                            // action: sheets.bytMedlemsroll
                            Picker(L("members.role.spoken", m.displayName), selection: Binding(get: { m.role }, set: { r in Task { await setRole(m, r) } })) {
                                Text(L("members.role.admin")).tag("admin"); Text(L("project.role.editor")).tag("editor"); Text(L("members.role.viewer")).tag("viewer")
                            }
                            .labelsHidden().fixedSize().disabled(!canEdit || work.isWorking("role.\(m.id)"))
                            if work.isWorking("role.\(m.id)") { WorkingMark() }
                        }
                    }
                }
            } header: {
                Text(L("members.title"))
            } footer: {
                let online = (settings.members ?? []).filter { People.status(of: $0.userId, in: presence) != nil }.count
                Text(online == 0 ? L("members.online.none") : L("members.online", count: online))
            }
            // Invite links: only the owner and administrators, on a server that has them.
            if canEdit, app.serverInfo?.invites == true {
                InviteLinksSection(workspace: workspace)
            }
            if canEdit {
                Section {
                    HStack {
                        // action: sheets.laggTillMedlem
                        TextField(L("login.email"), text: $drafts.memberEmail, prompt: Text(L("members.email.prompt")))
                            .followsAccessibilityValue($drafts.memberEmail)
                            .visibleField().onSubmit { Task { await add() } }
                            .help(L("members.email.help"))
                            .accessibilityLabel(L("members.email.spoken"))
                            .accessibilityIdentifier("workspaceMembers.email")
                        // action: sheets.laggTillMedlem
                        Picker(L("members.role"), selection: $role) {
                            Text(L("members.role.admin")).tag("admin"); Text(L("project.role.editor")).tag("editor"); Text(L("members.role.viewer")).tag("viewer")
                        }
                        .labelsHidden().fixedSize()
                        .accessibilityIdentifier("workspaceMembers.role")
                        // action: sheets.laggTillMedlem
                        Button(L("common.add")) { Task { await add() } }.disabled(!drafts.memberEmail.contains("@") || work.isWorking("member.add"))
                            .accessibilityIdentifier("workspaceMembers.add")
                        if work.isWorking("member.add") { WorkingMark() }
                    }
                } header: {
                    Text(L("members.addExisting"))
                } footer: {
                    Text(app.serverInfo?.invites == true ? L("members.addExisting.footer") : L("members.invite.footer"))
                }
            }
            // A failure (the only thing `message` holds here), in the colour of every other error.
            if let message = message ?? drafts.notes["members"].map(\.text) {
                StatusLabel(.error, message)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wsSettings.members.error")
            }
        }
        .formStyle(.grouped)
        .task {
            // Who is online (free; refreshed while the pane is open).
            while !Task.isCancelled {
                presence = (try? await app.api.presence(workspaceId: workspace.id)) ?? presence
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func setRole(_ m: WorkspaceSettings.Member, _ r: String) async {
        await work.run("role.\(m.id)") {
            do { try await app.api.setWorkspaceMemberRole(workspace.id, memberId: m.id, role: r); await reload() } catch { message = UserFacingError.message(for: error) }
        }
    }

    private func add() async {
        let saving = WorkspaceSettingsSaving(api: app.api, workspace: workspace, drafts: drafts, work: work, app: app)
        message = nil
        if await saving.member(role: role) { await reload() }
    }
}

// MARK: - Invite links

/// "Bjud in…": makes a link that lets one person join (with a new account or one they have),
/// and the open links with "Återkalla". The token is shown once, when the link is made; the
/// list never has it (the server never sends it again).
private struct InviteLinksSection: View {
    let workspace: Workspace
    @Environment(AppSession.self) private var app
    @State private var invites: [WorkspaceInvite] = []
    @State private var creating = false
    @State private var revoking: WorkspaceInvite?
    @State private var message: String?

    private var open: [WorkspaceInvite] { invites.filter(\.isOpen) }

    var body: some View {
        Section {
            if open.isEmpty {
                Text(L("members.invites.none")).foregroundStyle(.secondary)
            }
            ForEach(open) { invite in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.summary(invite))
                        Text(Self.detail(invite)).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    // action: sheets.draInInbjudan
                    Button(L("members.invites.revoke"), role: .destructive) { revoking = invite }
                        .accessibilityLabel(L("members.invites.revoke.spoken", Self.summary(invite)))
                        .accessibilityIdentifier("workspaceInvites.revoke.\(invite.id)")
                }
            }
            HStack {
                Spacer()
                // action: sheets.skapaInbjudningslank
                Button(L("members.invites.button")) { creating = true }
                    .accessibilityIdentifier("workspaceInvites.create")
            }
            if let message {
                StatusLabel(.error, message).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("workspaceInvites.error")
            }
        } header: {
            Text(L("members.invites.title"))
        } footer: {
            Text(L("members.invites.footer"))
        }
        .task { await load() }
        .appSheet(isPresented: $creating, onDismiss: { Task { await load() } }) {
            InviteCreateSheet(workspace: workspace).environment(app)
        }
        .confirmationDialog(L("members.invites.revoke.question"), isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }), presenting: revoking) { invite in
            // action: sheets.draInInbjudan
            Button(L("members.invites.revoke"), role: .destructive) { Task { await revoke(invite) } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { _ in
            Text(L("members.invites.revoke.text"))
        }
    }

    /// "Redigerare", or "Redigerare · anna@example.com" for a link locked to an address.
    static func summary(_ invite: WorkspaceInvite) -> String {
        let role = InviteRole.title(of: invite.role)
        return invite.email.map { L("members.invites.locked", role, $0) } ?? role
    }

    static func detail(_ invite: WorkspaceInvite) -> String {
        let expires = invite.expiresAt?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)) ?? "–"
        return L("members.invites.detail", invite.createdBy?.name ?? "–", expires)
    }

    private func load() async {
        do { invites = try await app.api.invites(workspace.id); message = nil } catch { message = UserFacingError.message(for: error) }
    }

    private func revoke(_ invite: WorkspaceInvite) async {
        do { try await app.api.revokeInvite(workspace.id, inviteId: invite.id); await load() } catch { message = UserFacingError.message(for: error) }
    }
}

/// The role, and an address to lock the link to if one wants; then the link, ONCE, with "Kopiera".
private struct InviteCreateSheet: View {
    let workspace: Workspace
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var role: InviteRole = .editor
    @State private var locksEmail = false
    @State private var email = ""
    @State private var isWorking = false
    @State private var made: (link: String, expires: Date?)?
    @State private var copied = false
    @State private var message: String?
    /// Klar before the link was copied: asked, since the link is never shown again.
    @State private var confirmClose = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("invite.create.title", workspace.name)).font(.title3.bold())
            if let made {
                Text(L("invite.create.link")).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Text(verbatim: made.link)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("inviteCreate.link")
                    Spacer(minLength: 8)
                    // The default button while the link is shown: Return copies it, and never closes
                    // the only view of it.
                    // action: sheets.kopieraInbjudningslank
                    Button(copied ? L("share.copied") : L("common.copy")) { copy(made.link) }
                        .sparkDefaultAction()
                        .accessibilityIdentifier("inviteCreate.copy")
                }
                StatusLabel(.info, L("invite.create.shownOnce", made.expires?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)) ?? "–"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // action: sheets.skapaInbjudningslank
                Picker(L("invite.create.role"), selection: $role) {
                    ForEach(InviteRole.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("inviteCreate.role")
                // action: sheets.skapaInbjudningslank
                Toggle(L("invite.create.lock"), isOn: $locksEmail)
                    .accessibilityIdentifier("inviteCreate.lock")
                if locksEmail {
                    TextField(L("login.email"), text: $email, prompt: Text(L("login.email.prompt")))
                        .followsAccessibilityValue($email)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(L("invite.create.lock"))
                        .accessibilityIdentifier("inviteCreate.email")
                }
                Text(L("members.invites.footer")).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                StatusLabel(.error, message).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inviteCreate.error")
            }
            HStack {
                Spacer()
                if made == nil {
                    // action: chrome.stangUtanAndring
                    Button(L("common.cancel"), role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    // action: sheets.skapaInbjudningslank
                    Button(L("invite.create.make")) { Task { await create() } }
                        .sparkDefaultAction()
                        .disabled(isWorking || (locksEmail && !AccountRules.looksLikeEmail(email)))
                        .accessibilityIdentifier("inviteCreate.make")
                } else {
                    // action: chrome.stangUtanAndring
                    Button(L("common.done")) { if copied { dismiss() } else { confirmClose = true } }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("inviteCreate.done")
                }
            }
        }
        .padding(24)
        .frame(width: 480)
        .confirmationDialog(L("invite.create.closeUncopied.question"), isPresented: $confirmClose, titleVisibility: .visible) {
            // action: chrome.stangUtanAndring
            Button(L("invite.create.closeUncopied.close"), role: .destructive) { dismiss() }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("invite.create.closeUncopied.text"))
        }
    }

    private func create() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        // A server a link cannot point to (plain http, except 127.0.0.1 in a Debug build) gets no
        // invite at all: said before one is made whose token could not be handed on.
        let server = app.api.baseURL
        guard InviteLink.canPoint(to: server) else {
            message = InviteLinkProblem.notHTTPS.localizedDescription
            return
        }
        do {
            let created = try await app.api.createInvite(workspace.id, role: role, email: locksEmail ? email : nil)
            guard let link = InviteLink.make(server: server, token: created.token) else {
                message = InviteLinkProblem.malformedToken.localizedDescription
                return
            }
            made = (link.absoluteString, created.invite.expiresAt)
            message = nil
        } catch {
            message = UserFacingError.message(for: error)
        }
    }

    /// Marked as concealed, so that a clipboard history keeps no copy of the link.
    private func copy(_ link: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(link, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        copied = true
    }
}

// MARK: - Custom models

private struct CustomModelsPane: View {
    let workspace: Workspace
    let canEdit: Bool
    /// Lägg till: one model per click, however many clicks.
    let work: InFlight<String>
    /// A half-written model lives above the tabs (`WorkspaceSettingsDraft.custom`); its key only in memory.
    @Bindable var drafts: WorkspaceSettingsDraft
    @Environment(AppSession.self) private var app
    @State private var models: [CustomModel] = []
    @State private var message: String?
    @State private var removing: CustomModel?

    var body: some View {
        Form {
            Section(L("wsSettings.custom.title")) {
                if models.isEmpty { Text(L("wsSettings.custom.empty")).foregroundStyle(.secondary) }
                ForEach(models) { m in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m.name)
                            Text(verbatim: [m.modelId, m.baseUrl].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let problem = KeyStorageNotice.problem(reason: m.keyProblem) {
                            StatusSymbol(.error, label: problem).help(problem)
                        }
                        if let k = m.apiKeyMasked { Text(k).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        if canEdit {
                            // action: sheets.taBortEgenModell
                            Button(L("common.delete.named", m.name), systemImage: "trash", role: .destructive) { removing = m }
                                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                                .help(L("common.delete.named", m.name))
                        }
                    }
                }
            }
            if canEdit {
                Section(L("common.add")) {
                    LabeledContent(L("common.name")) {
                        // action: sheets.laggTillEgenModellMed
                        TextField(L("common.name"), text: $drafts.custom.name, prompt: Text(L("wsSettings.custom.name.prompt"))).followsAccessibilityValue($drafts.custom.name).visibleField()
                    }
                    LabeledContent(L("wsSettings.custom.modelId")) {
                        TextField(L("wsSettings.custom.modelId"), text: $drafts.custom.modelId, prompt: Text(L("wsSettings.custom.modelId.prompt")))
                            .followsAccessibilityValue($drafts.custom.modelId)
                            .visibleField().font(.body.monospaced()).autocorrectionDisabled()
                    }
                    LabeledContent(L("wsSettings.custom.baseURL")) {
                        TextField(L("wsSettings.custom.baseURL"), text: $drafts.custom.baseUrl, prompt: Text(verbatim: "https://api.example.com/v1"))
                            .followsAccessibilityValue($drafts.custom.baseUrl)
                            .visibleField().font(.body.monospaced()).autocorrectionDisabled()
                    }
                    LabeledContent(L("wsSettings.custom.apiKey")) {
                        SecureField(L("wsSettings.custom.apiKey"), text: $drafts.custom.apiKey)
                            .followsAccessibilityValue($drafts.custom.apiKey)
                            .visibleField()
                    }
                    HStack {
                        Spacer()
                        if work.isWorking("custom.add") { WorkingMark() }
                        // action: sheets.laggTillEgenModellMed
                        Button(L("wsSettings.custom.add")) { Task { await add() } }
                            .sparkProminentButton()
                            .disabled(!drafts.custom.isComplete || work.isWorking("custom.add"))
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let note = drafts.notes["custom"] {
                StatusLabel(note.failed ? .error : .success, note.text, prominent: note.failed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(removing.map { L("confirm.delete.unnamed", $0.name) } ?? L("wsSettings.custom.delete.question"), item: $removing) { model in
            // action: sheets.taBortEgenModell
            Button(L("common.delete"), role: .destructive) { Task { await remove(model) } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { _ in
            Text(L("wsSettings.custom.delete.text"))
        }
        .task { models = (try? await app.api.customModels(workspace.id)) ?? [] }
    }

    private func add() async {
        // One model per click, however many clicks (`work.run(` in the saving).
        let saving = WorkspaceSettingsSaving(api: app.api, workspace: workspace, drafts: drafts, work: work, app: app)
        if await saving.custom() { models = (try? await app.api.customModels(workspace.id)) ?? models }
    }

    private func remove(_ m: CustomModel) async {
        do {
            try await app.api.deleteCustomModel(workspace.id, id: m.id)
            await app.localCustomModelRemoved(id: m.id)
            models.removeAll { $0.id == m.id }
        } catch { message = UserFacingError.message(for: error) }
    }
}

/// Who has access to one project.
struct ProjectMembersSheet: View {
    let session: ProjectSession
    @State private var members: [ProjectMember] = []
    @State private var email = ""
    @State private var role = "editor"
    @State private var message: String?
    @State private var removing: ProjectMember?
    /// Lägg till: one call at a time, no second click.
    @State private var work = InFlight<String>()

    private var isOwner: Bool { session.project.myRole == .owner }

    var body: some View {
        Form {
            Section(L("members.title")) {
                if members.isEmpty, message == nil { Text(L("members.empty")).foregroundStyle(.secondary) }
                ForEach(members) { m in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(m.user.displayName)
                            if let email = m.user.email, m.user.name?.isEmpty == false { Text(email).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(roleTitle(m.role)).foregroundStyle(.secondary)
                        if isOwner, m.role != "owner" {
                            // action: sheets.taBortProjektmedlem
                            Button(L("members.remove.spoken", m.user.displayName), systemImage: "person.badge.minus",
                                   role: .destructive) { removing = m }
                                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                                .help(L("members.remove.help"))
                                .accessibilityIdentifier("projectMembers.remove.\(m.id)")
                        }
                    }
                }
            }
            if isOwner {
                Section {
                    HStack {
                        // action: sheets.laggTillProjektmedlem
                        TextField(L("members.email.spoken"), text: $email, prompt: Text(L("members.email.prompt")))
                            .followsAccessibilityValue($email)
                            .labelsHidden().textFieldStyle(.roundedBorder).onSubmit { Task { await add() } }
                            .help(L("members.email.help"))
                            .accessibilityIdentifier("projectMembers.email")
                        // action: sheets.laggTillProjektmedlem
                        Picker(L("members.role"), selection: $role) { Text(L("project.role.editor")).tag("editor"); Text(L("members.role.viewer")).tag("viewer") }
                            .labelsHidden().fixedSize()
                            .accessibilityIdentifier("projectMembers.role")
                        // action: sheets.laggTillProjektmedlem
                        Button(L("common.add")) { Task { await add() } }.disabled(!email.contains("@") || work.isWorking("member.add"))
                            .accessibilityIdentifier("projectMembers.add")
                        if work.isWorking("member.add") { WorkingMark() }
                    }
                } header: {
                    Text(L("members.invite"))
                } footer: {
                    Text(L("members.invite.footer"))
                }
            }
            // A failure (the only thing `message` holds here), in the colour of every other error.
            if let message {
                StatusLabel(.error, message)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("members.error")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(removing.map { L("members.remove.question", $0.user.displayName) } ?? L("members.remove.question.unnamed"),
                            item: $removing) { member in
            // action: sheets.taBortProjektmedlem
            Button(L("common.remove"), role: .destructive) { Task { await remove(member) } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { _ in
            Text(L("members.remove.text", session.project.name))
        }
        .task { await load() }
        .toolSheet(L("members.project.title"), subtitle: session.project.name, size: .small)
    }

    private func roleTitle(_ r: String) -> String {
        switch r { case "owner": L("project.role.owner"); case "viewer": L("members.role.viewer"); default: L("project.role.editor") }
    }

    private func load() async {
        do { members = try await session.api.projectMembers(session.project.id) } catch { message = UserFacingError.message(for: error) }
    }

    private func add() async {
        guard email.contains("@") else { return }
        let typed = email
        await work.run("member.add") {
            do {
                try await session.api.addProjectMember(session.project.id, email: typed.trimmingCharacters(in: .whitespaces), role: role)
                if email == typed { email = "" }
                message = nil
                await load()
            } catch { message = UserFacingError.message(for: error) }
        }
    }

    private func remove(_ m: ProjectMember) async {
        do { try await session.api.removeProjectMember(session.project.id, memberId: m.id); await load() } catch { message = UserFacingError.message(for: error) }
    }
}

/// "Delningslänkar" in the workspace's settings, for its owner and administrators: how many
/// client links the workspace's projects have, and "Dra tillbaka alla länkar…", which asks
/// first and says how many go (`ShareRevokeAll`). A server that cannot say how many (an older
/// one) shows nothing.
private struct WorkspaceShareLinksSection: View {
    let workspace: Workspace
    let summary: ShareLinkSummary
    /// Reads the numbers again (after the links went).
    let reload: () async -> Void
    @Environment(AppSession.self) private var app
    @State private var asking = false
    @State private var working = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Section {
            Text(ShareRevokeAll.count(summary.total)).accessibilityIdentifier("wsSettings.shareLinks.count")
            HStack {
                if working { ProgressView().controlSize(.small) }
                // action: sheets.draInAllaDelningslankarI
                Button(L("share.revokeAll.button"), role: .destructive) { asking = true }
                    .disabled(summary.total == 0 || working)
                    .accessibilityIdentifier("wsSettings.shareLinks.revokeAll")
                Spacer()
            }
            if let message {
                if failed { StatusLabel(.error, message).font(.caption) } else {
                    Text(message).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("wsSettings.shareLinks.message")
                }
            }
        } header: {
            Text(L("wsSettings.shareLinks.title"))
        } footer: {
            Text(L("wsSettings.shareLinks.help"))
        }
        // The app's own sheet, so that its buttons have identifiers, and the question says the number.
        .appSheet(isPresented: $asking) {
            ConfirmSheet(title: ShareRevokeAll.title(.workspace, count: summary.total) ?? ShareRevokeAll.nothing, message: ShareRevokeAll.message,
                         actionTitle: L("share.revokeAll.confirm"), identifier: "share.revokeAll") { Task { await revokeAll() } }
        }
    }

    private func revokeAll() async {
        working = true
        defer { working = false }
        do {
            let revoked = try await app.api.revokeAllShareLinks(workspaceId: workspace.id)
            failed = false
            message = ShareRevokeAll.done(revoked)
        } catch {
            failed = true
            message = UserFacingError.message(for: error)
        }
        await reload()
    }
}
