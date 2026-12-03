import SwiftUI
import SparkKit

/// Inställningar > Arbetssätt: "Arbeta på den här Macen" or "Anslut till en server", and in
/// local mode where the projects and their backups are, when the latest backup was taken and
/// how much room the backups take, and the user's own AI keys.
struct ModeSettingsPane: View {
    @Environment(AppSession.self) private var session
    @State private var pending: AppMode?
    @State private var switching = false
    private let navigation = SettingsNavigation.shared

    var body: some View {
        ScrollViewReader { proxy in form(proxy) }
    }

    private func form(_ proxy: ScrollViewProxy) -> some View {
        Form {
            Section {
                // No mode yet (the first-start question is still open): NEITHER is shown as chosen.
                // (`?? .local` used to show "Arbeta på den här Macen" as chosen for a session
                // without a mode, also one that was connected to a server.)
                // action: sheets.bytLageServerEllerMacen
                Picker(L("settings.tab.mode"), selection: Binding<AppMode?>(get: { session.mode }, set: { new in
                    if let new, new != session.mode { pending = new }
                })) {
                    ForEach(AppMode.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.radioGroup)
                .disabled(switching || session.phase == .choosingMode)
                .accessibilityIdentifier("settings.mode")
                if switching { ProgressView().controlSize(.small) }
            } footer: {
                Text(session.isLocal
                     ? L("localSettings.mode.local")
                     : L("localSettings.mode.server"))
            }
            if session.isLocal {
                LocalLibrarySection()
                LocalAIKeysSection()
            }
        }
        .formStyle(.grouped)
        // A key row that was asked for from elsewhere ("Lägg in nyckeln…") is brought into
        // view; the row itself takes the keyboard focus.
        .onChange(of: navigation.keyRequest, initial: true) { _, request in
            if let request { proxy.scrollTo(LocalAIKeysSection.rowID(request), anchor: .center) }
        }
        .confirmationDialog(pending == .server ? L("localSettings.switch.toServer.question") : L("localSettings.switch.toLocal.question"),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { mode in
            // action: sheets.bytLageServerEllerMacen
            Button(mode.title) {
                switching = true
                Task {
                    await session.switchMode(to: mode)
                    switching = false
                }
            }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
        } message: { mode in
            Text(mode == .server
                 ? L("localSettings.switch.toServer.text")
                 : L("localSettings.switch.toLocal.text"))
        }
    }
}

/// Where the local projects and their backups are, when the latest backup was taken, how much
/// room the backups take, and a backup on demand.
private struct LocalLibrarySection: View {
    @Environment(AppSession.self) private var session
    @State private var summary = LocalBackupSummary(report: nil)
    @State private var working = false
    @State private var message: String?
    /// The latest check for media files that are missing on disk.
    @State private var missing: LocalMissingMedia?
    @State private var restoring = false
    @State private var restoreMessage: String?

    var body: some View {
        Section {
            LabeledContent(L("localSettings.folder")) {
                // AppKit buttons in this pane: their text is their accessibility title (`TitledButton`).
                // action: sheets.paMacenVisaMappen
                TitledButton(L("local.showFolder"), identifier: "settings.local.showFolder", label: L("localSettings.folder.show.spoken")) { LocalFolders.reveal() }
            }
            SelectableTextGroup(label: L("localSettings.folder.path"),
                                value: Self.abbreviated(AppSession.localPaths.dataDirectory.deletingLastPathComponent().path),
                                identifier: "settings.local.path") {
                Text(Self.abbreviated(AppSession.localPaths.dataDirectory.deletingLastPathComponent().path))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .help(L("localSettings.folder.help"))
            LabeledContent(L("localSettings.backup.latest")) {
                HStack {
                    Text(summary.latestText())
                        .foregroundStyle(summary.latest == nil ? .secondary : .primary)
                        .accessibilityIdentifier("settings.local.latestBackup")
                    if working { ProgressView().controlSize(.small).accessibilityLabel(L("localSettings.backup.working")) }
                    // action: sheets.paMacenSakerhetskopieraNu
                    TitledButton(L("localSettings.backup.now"), identifier: "settings.local.backupNow") { backUp() }
                        .disabled(working || session.phase != .signedIn)
                }
            }
            LabeledContent(L("localSettings.backup.size")) {
                HStack {
                    Text(summary.sizeText)
                        .foregroundStyle(summary.count == 0 ? .secondary : .primary)
                        .accessibilityIdentifier("settings.local.backupSize")
                    // action: sheets.paMacenVisaMappen
                    TitledButton(L("local.showFolder"), identifier: "settings.local.showBackups", label: L("localSettings.backup.show.spoken")) { LocalFolders.revealBackups() }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(summary.accessibilityText())
            if let detail = summary.detailText {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.local.backupDetail")
            }
            if let copy = summary.mediaCopyText {
                Text(copy).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.local.mediaCopy")
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("settings.local.backupMessage") }
            // Media files the projects refer to that are not on disk. Nothing is shown when none are missing.
            if let line = LocalMissingMediaText.summary(missing) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        StatusSymbol(.warning)
                        // A text of its own: its value is then read everywhere (a combined
                        // element's value is not).
                        Text(line)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(L("localSettings.missing.spoken"))
                            .accessibilityValue(LocalMissingMediaText.accessibilityText(missing))
                            .accessibilityIdentifier("settings.local.missingMedia")
                        Spacer(minLength: 8)
                        if restoring { ProgressView().controlSize(.small).accessibilityLabel(L("localSettings.missing.restoring")) }
                        // action: sheets.paMacenAterstallSaknadeFiler
                        TitledButton(L("localSettings.missing.restore"), identifier: "settings.local.restoreMissing") { restoreMissing() }
                            .disabled(restoring || !LocalMissingMediaText.canRestore(missing) || session.phase != .signedIn)
                            .help(LocalMissingMediaText.canRestore(missing)
                                  ? L("localSettings.missing.restore.help")
                                  : L("localSettings.missing.restore.none"))
                    }
                    if let names = LocalMissingMediaText.names(missing) {
                        SelectableTextGroup(label: L("localSettings.missing.names"), value: names, identifier: "settings.local.missingNames") {
                            Text(names).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                        }
                    }
                }
            }
            if let restoreMessage {
                Text(restoreMessage).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(L("localSettings.missing.result.spoken"))
                    .accessibilityValue(restoreMessage)
                    .accessibilityIdentifier("settings.local.restoreMessage")
            }
        } header: {
            Text(L("localSettings.header"))
        } footer: {
            Text(Self.footer).sparkMarkdownLinks()
        }
        .task(id: session.phase) { await load() }
    }

    private static var footer: AttributedString {
        Localization.markdown(L("localSettings.footer", FlimmerLinks.localModeTitle, FlimmerLinks.localModeManual.absoluteString))
    }

    /// The path as Finder shows it, with `~` for the user's real home folder. (Inside the
    /// sandbox `NSHomeDirectory()` is the app's container, which would hide where it really is.)
    static func abbreviated(_ path: String) -> String {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return path }
        let home = String(cString: dir)
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private func load() async {
        guard session.phase == .signedIn, session.isLocal else { return }
        let report = try? await session.api.localBackups()
        // What the folder really takes (blocks shared with the originals not counted): read
        // from the file system, off the main actor. Metadata only.
        let folder = AppSession.localPaths.backupDirectory
        let onDisk = await Task.detached(priority: .utility) { DiskFootprint.measure(folder) }.value
        summary = LocalBackupSummary(report: report, onDisk: report == nil ? nil : onDisk)
        // The helper's latest answer at once, then a check of the disk as it is now.
        if let known = report?.missingMedia { missing = known }
        if let fresh = try? await session.api.localMissingMedia() { missing = fresh }
    }

    private func restoreMissing() {
        restoring = true
        restoreMessage = nil
        Task {
            defer { restoring = false }
            do {
                let result = try await session.api.localRestoreMissingMedia()
                missing = result.missingMedia
                restoreMessage = LocalMissingMediaText.result(result)
            } catch { restoreMessage = UserFacingError.message(for: error) }
        }
    }

    private func backUp() {
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                try await session.api.localBackupNow()
                message = L("localSettings.backup.done")
                await load()
            } catch { message = UserFacingError.message(for: error) }
        }
    }
}

/// Which part of Inställningar a button elsewhere asked for ("Lägg in nyckeln…" opens the
/// window on Arbetssätt, at the provider's row).
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()

    enum Tab: Hashable { case general, account, mode, server, costs, ai, agents }

    var tab: Tab = .general
    /// The key row to bring into view and give the keyboard focus; the row clears it.
    var keyRequest: LocalAIKeys.Provider?
    /// Keys pasted on this Mac but not saved yet, only in memory: they outlive a switch of tabs
    /// in the Settings window, and the window asks Spara / Släng / Avbryt before
    /// it closes with one in it (SparkKit `SettingsCloseGuard`). Never written anywhere.
    var localKeyDrafts: [LocalAIKeys.Provider: String] {
        get { SettingsCloseGuard.shared.drafts.localKeys }
        set { SettingsCloseGuard.shared.drafts.localKeys = newValue }
    }

    /// Arbetssätt, at the row of `provider` (the first of the providers a key can be added for).
    func showKey(for providers: [APIProvider]) {
        tab = .mode
        keyRequest = providers.lazy.compactMap(LocalAIKeys.Provider.init).first ?? .openRouter
    }
}

/// The user's own provider keys in local mode: one row per provider whose features work on
/// this Mac. A key is stored in Flimmer's Keychain and handed to the local helper in memory when
/// the helper starts; it is never written to a file or to the database, and a stored key is
/// never shown (only that there is one, and how it ends). Saving restarts the helper, once for
/// everything that was filled in, so it gets the new keys.
struct LocalAIKeysSection: View {
    /// What the section shows of a stored key: never the key.
    private struct Stored: Equatable {
        var masked: String
        var description: String
    }

    @Environment(AppSession.self) private var session
    @State private var stored: [LocalAIKeys.Provider: Stored] = [:]
    @State private var working = false
    @State private var message: String?
    /// The key whose deletion is being asked about (as a workspace's key asks).
    @State private var removing: LocalAIKeys.Provider?
    @FocusState private var focused: LocalAIKeys.Provider?
    private let navigation = SettingsNavigation.shared

    var body: some View {
        Section {
            ForEach(LocalAIKeys.Provider.allCases) { provider in
                row(provider).id(Self.rowID(provider))
            }
            if working {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("localSettings.keys.saving")).font(.caption).foregroundStyle(.secondary) }
                    .accessibilityElement(children: .combine)
            } else if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.local.keyMessage")
            }
        } header: {
            Text(L("localSettings.keys.title"))
        } footer: {
            Text(L("localSettings.keys.note"))
        }
        .task { await load() }
        .task(id: navigation.keyRequest) { showRequestedRow() }
        .confirmDestructive(L("localSettings.keys.remove.question", removing?.title ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            message: L("localSettings.keys.remove.message")) {
            if let provider = removing { remove(provider) }
        }
    }

    static func rowID(_ provider: LocalAIKeys.Provider) -> String { "settings.local.keyRow.\(provider.rawValue)" }

    private func row(_ provider: LocalAIKeys.Provider) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            keyRow(provider)
            // A service, or a part of it, that has never answered a real call says so (rule 3).
            if let untried = ServiceRegistry.untriedNote(provider.apiProvider, workspace: false) {
                StatusLabel(.info, untried).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.local.keyUntried.\(provider.rawValue)")
            }
            // What the provider does with what is sent, where its key is entered. The helper is
            // this app's own, so what the note says of Flimmer holds for it.
            if let note = provider.apiProvider.termsNote {
                ProviderTermsNoteView(note: note, identifier: "settings.local.keyTerms.\(provider.rawValue)")
            }
            // ElevenLabs only here, with the user's own key (the series' provider rules).
            if ServiceRegistry.localOnlyProviders.contains(provider.apiProvider) {
                StatusLabel(.info, L("localSettings.keys.personal", provider.apiProvider.title)).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.local.keyPersonal.\(provider.rawValue)")
            }
        }
    }

    private func keyRow(_ provider: LocalAIKeys.Provider) -> some View {
        let kept = stored[provider]
        return LabeledContent {
            HStack {
                SecureField(L("localSettings.keys.field", provider.title), text: draft(provider), prompt: Text(kept?.masked ?? L("localSettings.keys.paste")))
                    .followsAccessibilityValue(draft(provider))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    // An API key, never one of the user's saved logins.
                    .textContentType(.none)
                    .autocorrectionDisabled()
                    .frame(maxWidth: 200)
                    .focused($focused, equals: provider)
                    .onSubmit(save)
                    // Whether a key is stored and how it ends; never the key, stored or typed.
                    .accessibilityValue(trimmed(provider).isEmpty ? (kept?.description ?? LocalAIKeys.storedDescription(nil)) : L("localSettings.keys.typed"))
                    .accessibilityHint(provider.usage)
                    .accessibilityIdentifier(provider == .openRouter ? "settings.local.openRouterKey" : "settings.local.key.\(provider.rawValue)")
                // action: sheets.paMacenSparaNyckel
                TitledButton(L("common.save"), identifier: provider == .openRouter ? "settings.local.saveKey" : "settings.local.saveKey.\(provider.rawValue)",
                             label: L("localSettings.keys.save.spoken", provider.title), action: save)
                    .disabled(trimmed(provider).isEmpty || working)
                if kept != nil {
                    // action: sheets.paMacenRaderaNyckel
                    TitledButton(L("common.delete"), destructive: true,
                                 identifier: provider == .openRouter ? "settings.local.removeKey" : "settings.local.removeKey.\(provider.rawValue)",
                                 label: L("localSettings.keys.delete.spoken", provider.title)) { removing = provider }
                        .disabled(working)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.title)
                Text(provider.usage).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func draft(_ provider: LocalAIKeys.Provider) -> Binding<String> {
        Binding(get: { navigation.localKeyDrafts[provider] ?? "" }, set: { navigation.localKeyDrafts[provider] = $0 })
    }

    private func trimmed(_ provider: LocalAIKeys.Provider) -> String {
        (navigation.localKeyDrafts[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What is stored, read off the main thread; only the masked form and its description are kept.
    private func load() async {
        stored = await Task.detached { Self.read() }.value
    }

    private nonisolated static func read() -> [LocalAIKeys.Provider: Stored] {
        let keys = LocalAIKeys()
        var result: [LocalAIKeys.Provider: Stored] = [:]
        for provider in LocalAIKeys.Provider.allCases {
            guard let key = keys.key(for: provider) else { continue }
            result[provider] = Stored(masked: LocalAIKeys.masked(key, for: provider), description: LocalAIKeys.storedDescription(key))
        }
        return result
    }

    /// "Lägg in nyckeln…" elsewhere asked for a row: the keyboard focus goes to its field, which
    /// also brings it into view.
    private func showRequestedRow() {
        guard let provider = navigation.keyRequest else { return }
        navigation.keyRequest = nil
        focused = provider
    }

    /// "Spara" (on any row, or Return in a field) saves every field that was filled in, and the
    /// running helper is handed all of them at once.
    private func save() {
        let changes = Dictionary(uniqueKeysWithValues: LocalAIKeys.Provider.allCases.compactMap { provider -> (LocalAIKeys.Provider, String?)? in
            let value = trimmed(provider)
            return value.isEmpty ? nil : (provider, value)
        })
        guard !changes.isEmpty, !working else { return }
        apply(changes, done: L("settings.keys.saved", count: changes.count))
    }

    private func remove(_ provider: LocalAIKeys.Provider) {
        guard !working else { return }
        apply([provider: nil], done: L("localSettings.keys.deleted", provider.title))
    }

    private func apply(_ changes: [LocalAIKeys.Provider: String?], done: String) {
        working = true
        message = nil
        Task {
            let stored = await Self.storeKeys(changes, session: session)
            await load()
            working = false
            message = stored ? done : L("localSettings.keys.saveFailed")
        }
    }

    /// Stores the keys in Flimmer's Keychain, and nowhere else, then hands them to the running
    /// helper (nothing is restarted); the saved ones leave the drafts. Also Spara in the
    /// Settings window's question. False when the Keychain refused: the drafts stay.
    static func storeKeys(_ changes: [LocalAIKeys.Provider: String?], session: AppSession) async -> Bool {
        do {
            try await Task.detached { try LocalAIKeys().set(changes) }.value
        } catch {
            return false
        }
        for provider in changes.keys { SettingsNavigation.shared.localKeyDrafts[provider] = nil }
        await session.applyLocalKeyChanges()
        return true
    }
}
