import SwiftUI
import SparkKit

/// The one confirmation for everything that costs money: what will run, the estimated price
/// and "Kör (kostar ca 0,42 kr)" / "Avbryt". A text request (`PaidActionKind.isTextRequest`)
/// does not ask every time: the first one to a service shows the notice "Skicka till
/// <tjänst>?" (`TextNoticeSheet`), and after that it runs, at an unknown price only once the
/// tick for the service is made; the line about the unknown price is by the send button and in
/// the tool's pane (`TextPriceLine`).
///
/// The decision (ask, tell, run at once, refuse) and the wording live in SparkKit
/// (`PaidActionPolicy`, `TextServiceNotice`, `UnknownPriceConsent`, `PaidPriceText`); this is
/// only the dialogs.
///
///     @State private var paid = PaidActionPresenter()
///     …
///     Button("Skriv om") { paid.ask(.rewrite(…)) { Task { await rewrite() } } }
///     …
///     .paidConfirmation(paid)
///
/// Attach `.paidConfirmation` in the same view hierarchy that asks (inside a sheet when the
/// asking view is in one), so the dialog can be presented. The prompt bar asks too: the price
/// on its send button is not a confirmation (`ProjectSession.submitPrompt`).
@MainActor
@Observable
final class PaidActionPresenter {
    struct Pending: Identifiable {
        let action: PaidAction
        let run: () -> Void
        /// Avbryt: for a caller that goes on without the action (the Copilot's listening).
        var cancelled: (() -> Void)? = nil
        var id: UUID { action.id }
    }

    /// The notice before the first text request to a service: what is sent, and where.
    struct Notice: Identifiable {
        let action: PaidAction
        let service: PaidService
        let pictures: TextRequestPictures?
        let run: () -> Void
        var cancelled: (() -> Void)? = nil
        var id: UUID { action.id }
    }

    var pending: Pending?
    var notice: Notice?
    /// The key the action that was asked about cannot run without (local mode): shown instead
    /// of the confirmation, with where to add it. Nothing was sent.
    var missingKey: MissingProviderKey?
    /// The services the user has been told about (kept; Inställningar › AI).
    @ObservationIgnored let textNotice: TextServiceNotice
    /// The services the user has said yes to an unknown price for (kept; Inställningar › AI).
    @ObservationIgnored let unknownPrice: UnknownPriceConsent
    @ObservationIgnored let keys: ProviderKeyGate
    /// Asks the server once more which providers the workspace has a key for, and records the
    /// answer in `keys`. A report can be minutes old, and a key may have been added since.
    @ObservationIgnored var refreshServerReport: @MainActor (_ workspaceId: String) async -> Void

    init(textNotice: TextServiceNotice = .shared, keys: ProviderKeyGate = .shared, unknownPrice: UnknownPriceConsent = .shared,
         refreshServerReport: (@MainActor (String) async -> Void)? = nil) {
        self.textNotice = textNotice
        self.unknownPrice = unknownPrice
        self.keys = keys
        self.refreshServerReport = refreshServerReport ?? { workspaceId in
            guard let api = AppSession.current?.api, let catalog = try? await api.modelCatalog(workspaceId: workspaceId) else { return }
            // Who may add a key is asked only when nobody has said (`WorkspaceAccess`).
            let canManage = keys.knowsKeyManager(workspaceId: workspaceId) ? nil
                : await api.canManageWorkspace(workspaceId, userId: AppSession.current?.user?.id)
            keys.recordServerReport(workspaceId: workspaceId, providers: catalog.providersWithKey, canManageKeys: canManage)
        }
    }

    /// Asks, then runs `run` on "Kör". Runs at once when no question is needed (a text request
    /// to a service the user has been told about, or an agent sent `allowPaid`); never for a
    /// refused agent. A text request to a service the user has not been told about shows the
    /// notice first, and Skicka runs it (after the dialog for an unknown price, until its tick).
    /// Avbryt in either runs nothing and leaves what the user typed where it is; `cancelled` is
    /// then called, also when the key the action needs is missing (nothing ran either way).
    ///
    /// Before any of that: when the provider key the action needs is missing (`ProviderKeyGate`),
    /// nothing is asked and nothing runs. In local mode the app knows its own keys: the user
    /// is told which key, with a button to the settings row; an agent gets nothing shown.
    /// Against a server the user's own action goes by what the server reports for the
    /// workspace: when that says no provider that would do has a key, the server is asked
    /// once more (a key may have been added since), and if it still says so the user is told,
    /// with what THEY can do: add it (an owner or administrator) or ask the owner. The paid
    /// dialog with "Kör (priset är okänt)" is not offered for something that cannot run. An agent's request is not judged from the report: the server answers it.
    func ask(_ action: PaidAction, origin: PaidActionOrigin = .user, run: @escaping () -> Void, cancelled: (() -> Void)? = nil) {
        // A text request is told about and priced from the workspace's settings: read them first
        // (free), so that the notice names the service it really goes to.
        if origin == .user, action.kind.isTextRequest, let workspaceId = action.workspaceId, !workspaceId.isEmpty,
           PriceBookStore.of(workspaceId: workspaceId).book == nil, let api = AppSession.current?.api {
            Task {
                await PriceBookStore.of(workspaceId: workspaceId).load(api: api, workspaceId: workspaceId)
                askWithPrices(action, origin: origin, run: run, cancelled: cancelled)
            }
            return
        }
        askWithPrices(action, origin: origin, run: run, cancelled: cancelled)
    }

    private func askWithPrices(_ action: PaidAction, origin: PaidActionOrigin, run: @escaping () -> Void, cancelled: (() -> Void)?) {
        // Text goes to the service of the text model the workspace has chosen (its settings, in
        // the price book), else to OpenRouter or OpenAI (`PaidAction.needs(book:)`).
        let book = action.workspaceId.flatMap { $0.isEmpty ? nil : PriceBookStore.of(workspaceId: $0).book }
        let needs = action.needs(book: book)
        if let missing = keys.missing(for: needs) {
            if origin == .user { missingKey = missing }
            cancelled?()
            return
        }
        if origin == .user, !keys.isLocal, let workspaceId = action.workspaceId, !workspaceId.isEmpty,
           keys.missing(for: needs, workspaceId: workspaceId) != nil {
            Task {
                await refreshServerReport(workspaceId)
                if let still = keys.missing(for: needs, workspaceId: workspaceId) {
                    missingKey = still
                    cancelled?()
                } else {
                    decide(action, origin: origin, run: run, cancelled: cancelled)
                }
            }
            return
        }
        decide(action, origin: origin, run: run, cancelled: cancelled)
    }

    /// Whether the app can say what `action` costs now. Not while the workspace's prices are
    /// unread: then it is asked about, and the dialog shows the price when it has it.
    func priceKnown(_ action: PaidAction) -> Bool {
        let book = action.workspaceId.flatMap { $0.isEmpty ? nil : PriceBookStore.of(workspaceId: $0).book }
        if action.price.needsPriceBook, book == nil { return false }
        guard let estimate = action.price.estimate(book: book, rates: StoredCostRates().value) else { return false }
        return estimate != .unknown
    }

    /// What is known about a text request before it goes: its service, the pictures with it,
    /// whether the user has been told, and the tick for an unknown price. Nil for anything else.
    func gate(_ action: PaidAction) -> TextRequestGate? {
        guard action.kind.isTextRequest else { return nil }
        let book = action.workspaceId.flatMap { $0.isEmpty ? nil : PriceBookStore.of(workspaceId: $0).book }
        return textNotice.gate(service: action.textService(book: book), pictures: action.pictures, unknownPrice: unknownPrice)
    }

    private func decide(_ action: PaidAction, origin: PaidActionOrigin, run: @escaping () -> Void, cancelled: (() -> Void)? = nil) {
        let gate = gate(action)
        switch PaidActionPolicy.decide(action.kind, origin: origin, priceKnown: priceKnown(action), text: gate) {
        case .run: run()
        case .confirm: pending = Pending(action: action, run: run, cancelled: cancelled)
        case .notice(let service, let pictures): notice = Notice(action: action, service: service, pictures: pictures, run: run, cancelled: cancelled)
        case .refuse: cancelled?()
        }
    }

    /// Skicka in the notice: kept for the service (with the pictures, when they went), then the
    /// request is decided again, so an unknown price still needs its tick. The dialog for that
    /// comes after the notice has gone (two sheets of one view cannot overlap).
    func sendAfterNotice() {
        guard let notice else { return }
        self.notice = nil
        textNotice.record(notice.service, pictures: notice.pictures != nil)
        if PaidActionPolicy.decide(notice.action.kind, origin: .user, priceKnown: priceKnown(notice.action), text: gate(notice.action)) == .run {
            return notice.run()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            decide(notice.action, origin: .user, run: notice.run, cancelled: notice.cancelled)
        }
    }

    /// Avbryt in the notice: nothing is sent, nothing is kept, and the draft stays.
    func cancelNotice() {
        guard let notice else { return }
        self.notice = nil
        notice.cancelled?()
    }

    /// `rememberUnknownPriceFor`: the service whose box the user ticked in a dialog that showed
    /// an unknown price (`UnknownPriceRule.serviceToRemember`): kept from now on, before `run`,
    /// so that what runs can see it (a sibling's `allowUnknownPrice`).
    func confirm(rememberUnknownPriceFor service: PaidService? = nil) {
        guard let pending else { return }
        self.pending = nil
        if let service { unknownPrice.accept(service) }
        pending.run()
    }

    func cancel() {
        guard let pending else { return }
        self.pending = nil
        pending.cancelled?()
    }
}

extension View {
    /// Presents `presenter`'s question as a sheet over this view, the notice before a text
    /// request's first use of a service, or, when the action's provider key is missing, which
    /// key that is and where to add it.
    func paidConfirmation(_ presenter: PaidActionPresenter) -> some View {
        appSheet(item: Binding(get: { presenter.pending }, set: { if $0 == nil { presenter.cancel() } })) { pending in
            PaidActionSheet(pending: pending, presenter: presenter)
        }
        .appSheet(item: Binding(get: { presenter.notice }, set: { if $0 == nil { presenter.cancelNotice() } })) { notice in
            TextNoticeSheet(notice: notice, presenter: presenter)
        }
        .appSheet(item: Binding(get: { presenter.missingKey }, set: { if $0 == nil { presenter.missingKey = nil } })) { missing in
            MissingKeySheet(missing: missing) { presenter.missingKey = nil }
        }
    }
}

/// "Det här behöver en nyckel från fal.ai" and what this user can do about it. Shown before
/// anything is sent.
///
/// - On this Mac: "Lägg in nyckeln…", which opens Inställningar › Arbetssätt at that provider's row.
/// - Against a server, for an owner or administrator of the workspace: "Lägg till API-nyckel…"
///   (the prompt bar's button), which opens the workspace's settings on API-nycklar.
/// - For anyone else, and for what runs on the server's own key: who to ask, and "OK".
struct MissingKeySheet: View {
    let missing: MissingProviderKey
    let close: () -> Void
    @Environment(\.openSettings) private var openSettings
    @Environment(WorkflowNavigation.self) private var nav: WorkflowNavigation?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "key.slash")
                    .font(.system(size: 28))
                    .foregroundStyle(StatusKind.warning.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(missing.message).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("missingKey.message")
                    Text(missing.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                // The workspace's settings are a sheet of the project browser: without it
                // (a window that has none) the text says where they are, and "OK" closes.
                if let title = missing.actionTitle, missing.place == .thisMac || nav != nil {
                    Button(L("common.cancel"), role: .cancel, action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("missingKey.cancel")
                    Button(title) {
                        close()
                        if missing.place == .thisMac {
                            MissingKeySheet.openKeySettings(for: missing, openSettings)
                        } else if let nav {
                            nav.settingsOpenOnKeys = true
                            nav.showSettings = true
                        }
                    }
                    .sparkDefaultAction()
                    .sparkProminentButton()
                    .accessibilityIdentifier("missingKey.open")
                } else {
                    Button(L("common.ok"), action: close)
                        .sparkDefaultAction()
                        .sparkProminentButton()
                        .accessibilityIdentifier("missingKey.ok")
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Opens Flimmer > Inställningar… on Arbetssätt, at the row of the missing key.
    @MainActor
    static func openKeySettings(for missing: MissingProviderKey, _ openSettings: OpenSettingsAction) {
        SettingsNavigation.shared.showKey(for: missing.providers)
        openSettings()
    }
}

/// The dialog itself.
struct PaidActionSheet: View {
    let pending: PaidActionPresenter.Pending
    let presenter: PaidActionPresenter
    @Environment(AppSession.self) private var app: AppSession?
    /// The user ticked "Priset är okänt – jag vill fortsätta ändå": without it an action whose
    /// price is unknown cannot be confirmed.
    @State private var acceptedUnknown = false
    /// The attempt to read the workspace's prices has ended (with or without prices).
    @State private var pricesRead = false
    private var rates = StoredCostRates()

    init(pending: PaidActionPresenter.Pending, presenter: PaidActionPresenter) {
        self.pending = pending
        self.presenter = presenter
    }

    private var action: PaidAction { pending.action }

    private var workspaceId: String? { action.workspaceId.flatMap { $0.isEmpty ? nil : $0 } }
    private var store: PriceBookStore? { workspaceId.map(PriceBookStore.of(workspaceId:)) }

    /// Nil while the workspace's prices load.
    private var estimate: CostEstimate? {
        if action.price.needsPriceBook, store == nil { return .unknown }
        // The prices could not be read (offline, refused): unknown, said as that, not "loading" for ever.
        return action.price.estimate(book: store?.book, rates: rates.value) ?? (pricesRead ? .unknown : nil)
    }

    var body: some View {
        let estimate = estimate
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: estimate == .unknown ? "questionmark.circle" : CostBadge.symbol)
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(action.title).font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(action.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // An unknown price is a warning: the triangle beside the line, and the state
                    // as a word for a screen reader. A known price is the line alone.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if estimate == .unknown { StatusSymbol(.warning) }
                        Text(PaidPriceText.summary(estimate))
                            .font(.callout.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(estimate == .unknown ? StatusKind.warning.spoken(PaidPriceText.summary(estimate))
                                                                     : PaidPriceText.summary(estimate))
                            .accessibilityIdentifier("paid.price")
                    }
                    // Where a known price comes from and how old it is, when the server says; for a
                    // price of the register also the provider's own rule and how it was worked out.
                    if let estimate, estimate != .unknown, let origin = action.price.origin(book: store?.book) {
                        let reckoned = action.price.reckoning(book: store?.book)
                        VStack(alignment: .leading, spacing: 2) {
                            if let reckoned {
                                Text(PaidPriceText.calculation(reckoned))
                                    .accessibilityIdentifier("paid.priceCalculation")
                            }
                            if let rule = reckoned?.rule ?? origin.rule {
                                Text(PaidPriceText.rule(rule))
                                    .accessibilityIdentifier("paid.priceRule")
                            }
                            Text(PaidPriceText.origin(origin))
                                .accessibilityIdentifier("paid.priceOrigin")
                            // A resolution chosen from the size (Wan 2.5): the rule, which fal does not state.
                            if reckoned?.resolutionFromSize == true {
                                Text(PaidPriceText.resolutionNote)
                                    .accessibilityIdentifier("paid.priceResolution")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    // An upper bound (a price per megapixel, or a sum with one): why the real price may be lower.
                    if let estimate, estimate.isUpperBound {
                        Text(PaidPriceText.atMostNote(estimate))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("paid.priceAtMost")
                    }
                    if let estimate, estimate != .unknown, estimate.isPaid {
                        Text(L("paidUI.estimateNote.usd"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // An unknown price is never confirmed as if it were known: the words have to be
            // accepted, once per service. The line above says "the price is unknown" every time,
            // also when the box was ticked long ago; then a note says so in the box's place.
            // For a text request, the service it goes to: the one its notice named.
            let service = action.service(book: store?.book)
            let rule = UnknownPriceRule.dialog(estimate, service: service, acceptedForService: presenter.unknownPrice.isAccepted(service))
            if rule.showsAcceptanceBox {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(PaidPriceText.unknownAcceptance, isOn: $acceptedUnknown)
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("paid.unknownPrice.accept")
                    if let service {
                        Text(PaidPriceText.unknownRememberNote(service))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 20)
                            .accessibilityIdentifier("paid.unknownPrice.rememberNote")
                    }
                }
            } else if rule.showsAcceptedNote, let service {
                Text(PaidPriceText.unknownAcceptedNote(service))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paid.unknownPrice.accepted")
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(L("common.cancel"), role: .cancel) { presenter.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("paid.cancel")
                // Never the default button: Return in the field that opened this question, or a
                // second Return, must not run what costs money. Esc is Avbryt.
                Button(PaidPriceText.button(estimate, verb: action.verb)) {
                    presenter.confirm(rememberUnknownPriceFor: UnknownPriceRule.serviceToRemember(estimate, service: service, tickedNow: acceptedUnknown))
                }
                .sparkProminentButton()
                // Not while the price is being read, and not for an unknown price until it is accepted.
                .disabled(!UnknownPriceRule.canConfirm(estimate, service: service, acceptedForService: presenter.unknownPrice.isAccepted(service),
                                                       tickedNow: acceptedUnknown))
                .accessibilityIdentifier("paid.confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            defer { pricesRead = true }
            guard action.price.needsPriceBook, let store, let workspaceId, let api = app?.api else { return }
            await store.load(api: api, workspaceId: workspaceId)
        }
    }
}
