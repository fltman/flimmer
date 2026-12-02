import SwiftUI
import SparkKit

/// "Skicka till <tjänst>?": before the first text request to a service, what is sent there
/// (the text, and "the text and the pictures" with which pictures when pictures go), and where
/// to read it again (`TextServiceNotice`). Skicka is kept for the service and sends; Avbryt
/// sends nothing and leaves what the user typed where it was. Return chooses neither: Skicka
/// costs.
struct TextNoticeSheet: View {
    let notice: PaidActionPresenter.Notice
    let presenter: PaidActionPresenter

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: notice.pictures == nil ? "text.bubble" : "photo.on.rectangle")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(TextServiceNotice.title(notice.service)).font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("textNotice.title")
                    Text(TextServiceNotice.message(notice.service, pictures: notice.pictures))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("textNotice.message")
                }
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(L("common.cancel"), role: .cancel) { presenter.cancelNotice() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("textNotice.cancel")
                Button(PaidPriceText.send) { presenter.sendAfterNotice() }
                    .sparkProminentButton()
                    .accessibilityIdentifier("textNotice.send")
            }
        }
        .padding(20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The line about an unknown price by a text request's send button, and in a tool's pane: shown
/// EVERY time the price of the request is unknown, also when the tick for the service is made and
/// no dialog comes (the series' shared rules). Nothing for a known price, while the
/// prices are read, or for a model on a local model server (nothing billed).
///
///     TextPriceLine(.assistant(.chat, inputCharacters: 0, outputCharacters: 0), workspaceId: session.project.workspaceId)
struct TextPriceLine: View {
    let price: PaidPrice
    let workspaceId: String?
    @Environment(AppSession.self) private var app: AppSession?
    /// The attempt to read the workspace's prices has ended (with or without prices).
    @State private var pricesRead = false
    private var rates = StoredCostRates()

    init(_ price: PaidPrice, workspaceId: String?) {
        self.price = price
        self.workspaceId = workspaceId.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var store: PriceBookStore? { workspaceId.map(PriceBookStore.of(workspaceId:)) }

    /// True when the price is unknown and something is billed.
    private var unknown: Bool {
        let book = store?.book
        // The same action the paid question judges, for the service it goes to.
        let action = PaidAction(.analysis, title: "", detail: "", price: price, workspaceId: workspaceId)
        guard action.textService(book: book) != nil else { return false }
        if price.needsPriceBook, book == nil { return store == nil || pricesRead }
        return price.estimate(book: book, rates: rates.value) == .unknown
    }

    var body: some View {
        Group {
            if unknown {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    StatusSymbol(.warning)
                    Text(TextServiceNotice.unknownPriceLine)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(StatusKind.warning.spoken(TextServiceNotice.unknownPriceLine))
                .accessibilityIdentifier("textPrice.unknown")
            }
        }
        .task(id: workspaceId) {
            defer { pricesRead = true }
            guard price.needsPriceBook, let store, let workspaceId, let api = app?.api else { return }
            await store.load(api: api, workspaceId: workspaceId)
        }
    }
}
