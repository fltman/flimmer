import SwiftUI
import SparkKit

/// The user's own ElevenLabs price, live from `UserDefaults`: views that read `value` update
/// when it is edited. No ElevenLabs price until the user enters the price of their plan (0
/// here): an ElevenLabs run's price is then unknown (`CostRates`). Prices are always shown in
/// US dollars, the provider's own figure: there is no currency setting and no exchange rate.
struct StoredCostRates: DynamicProperty {
    @AppStorage(CostRates.elevenLabsDefaultsKey) var elevenLabs: Double = 0

    var value: CostRates {
        CostRates(elevenLabsUSDPer1000Characters: elevenLabs > 0 ? elevenLabs : nil)
    }

    /// The ElevenLabs price as a field edits it: empty when none is entered.
    var elevenLabsField: Binding<Double?> {
        Binding(get: { elevenLabs > 0 ? elevenLabs : nil }, set: { elevenLabs = max(0, $0 ?? 0) })
    }
}

/// The one component for "this costs money": a small estimate next to a paid action,
/// "≈ $0,12", "Gratis" or "kostnad okänd", in US dollars, with a spoken form for VoiceOver.
/// Menus that can't host a view use the same wording through `CostEstimate.menuBadge`.
///
///     CostBadge(.image(model, count: 4))
///     CostBadge(.image(model), icon: true)          // with the payment symbol in front
///     CostBadge(elevenLabsCharacters: play.billableCharacters)
struct CostBadge: View {
    /// The symbol that means "paid" everywhere in the app.
    static let symbol = "creditcard"

    private enum Source {
        case fixed(CostEstimate)
        /// The characters, the voice model's price, and the model's name when the server states its price is unknown.
        case elevenLabs(Int, ListedPrice?, statedUnknown: String?)
    }

    private let source: Source
    /// Shows the payment symbol in front of the amount (a question mark when unknown).
    var icon = false
    private var rates = StoredCostRates()

    /// A line more for the help (the prompt bar: how a resolution was chosen from the size).
    var note: String? = nil

    init(_ estimate: CostEstimate, icon: Bool = false, note: String? = nil) {
        source = .fixed(estimate)
        self.icon = icon
        self.note = note
    }

    /// ElevenLabs voices for this many characters, at the voice model's price (`price`, the
    /// register's), else at the user's price per 1 000, unless the server states the model's
    /// price is unknown (`statedUnknown`: its name; `VoiceModels.statedUnknown`).
    init(elevenLabsCharacters: Int, price: ListedPrice? = nil, statedUnknown: String? = nil, icon: Bool = false) {
        source = .elevenLabs(elevenLabsCharacters, price, statedUnknown: statedUnknown)
        self.icon = icon
    }

    private var estimate: CostEstimate {
        switch source {
        case .fixed(let estimate): estimate
        case .elevenLabs(let characters, let price, let unknown): .elevenLabs(characters: characters, price: price, rates: rates.value, ownRate: unknown == nil)
        }
    }

    private var explanation: String {
        var parts: [String] = []
        if case .elevenLabs(let characters, let price, let unknown) = source {
            if let unknown, price == nil {
                parts.append(L("cost.elevenLabs.notListed", unknown))
            } else if let price, let reckoned = price.reckon(PriceCall(characters: max(1, characters))) {
                parts.append(L("cost.elevenLabs.registerRate", characters.formatted(.number.locale(Localization.locale)),
                               ListedPrice.unit(reckoned.unitPrice), price.origin.date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? ""))
            } else if let rate = rates.value.elevenLabsUSDPer1000Characters {
                parts.append(L("cost.elevenLabs.rate", characters.formatted(.number.locale(Localization.locale)), CostEstimate.format(rate)))
            } else {
                parts.append(L("cost.elevenLabs.noRate"))
            }
        }
        if estimate.isUpperBound { parts.append(PaidPriceText.atMostNote(estimate)) }
        if let note { parts.append(note) }
        if estimate == .unknown {
            parts.append(L("cost.badge.priceUnknown"))
        } else {
            parts.append(L("cost.badge.estimate"))
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        let estimate = estimate
        HStack(spacing: 4) {
            if icon, estimate.isPaid {
                Image(systemName: estimate == .unknown ? "questionmark.circle" : Self.symbol)
                    .imageScale(.small)
            }
            Text(estimate.label())
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize()
        .help(explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(estimate.spokenLabel().capitalizedFirst)
    }
}

extension String {
    /// "kostar ungefär $1" → "Kostar ungefär $1".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// "This costs" line with an estimate, for use where `PaidNote` is used today.
struct CostNote: View {
    var text = L("costNote.default")
    let badge: CostBadge

    init(_ text: String = L("costNote.default"), estimate: CostEstimate) {
        self.text = text
        badge = CostBadge(estimate)
    }

    init(_ text: String, elevenLabsCharacters: Int) {
        self.text = text
        badge = CostBadge(elevenLabsCharacters: elevenLabsCharacters)
    }

    var body: some View {
        HStack(spacing: 6) {
            Label(text, systemImage: CostBadge.symbol).font(.caption).foregroundStyle(.secondary)
            badge
        }
    }
}

/// The prices of a workspace (model catalog, text models, default models), loaded once per
/// workspace and shared by every estimate. Loading is free.
@Observable
final class PriceBookStore {
    private(set) var book: ModelPriceBook?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var loadedAt: Date?

    private static var stores: [String: PriceBookStore] = [:]

    static func of(workspaceId: String) -> PriceBookStore {
        if let store = stores[workspaceId] { return store }
        let store = PriceBookStore()
        stores[workspaceId] = store
        return store
    }

    /// Loads on first use and again when the prices are older than ten minutes. `again`: now,
    /// whatever their age (the workspace's keys changed, `KeyChangeSignal`), after a load that
    /// was already on its way, which may have begun before the change.
    func load(api: APIClient, workspaceId: String, again: Bool = false) async {
        if again, let loading { await loading.value }
        if !again, let loadedAt, Date().timeIntervalSince(loadedAt) < 600 { return }
        if let loading { return await loading.value }
        let task = Task {
            book = await api.priceBook(workspaceId: workspaceId)
            loadedAt = Date()
            loading = nil
        }
        loading = task
        await task.value
    }
}

/// Estimate for an LLM call on the workspace's default model: `characters` of input and the
/// expected length of the answer.
///
///     LLMCostBadge(session: session, role: .script, characters: text.count, answerCharacters: 3000)
struct LLMCostBadge: View {
    let session: ProjectSession
    var role: ModelPriceBook.TextRole = .script
    let characters: Int
    var answerCharacters = 2000

    private var store: PriceBookStore { .of(workspaceId: session.project.workspaceId) }

    var body: some View {
        Group {
            if let book = store.book {
                CostBadge(book.llm(role, inputCharacters: characters, outputCharacters: answerCharacters))
                    .help(book.modelId(for: role).map { L("llmCost.help.model", $0, String(CostEstimate.tokens(forCharacters: characters + answerCharacters))) }
                          ?? L("llmCost.help.noModel"))
            } else {
                Text("…").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .task { await store.load(api: session.api, workspaceId: session.project.workspaceId) }
    }
}

/// Editor for the user's own ElevenLabs price. Drop it into any settings form.
struct CostRatesEditor: View {
    private var rates = StoredCostRates()

    var body: some View {
        Section {
            LabeledContent(L("costRates.elevenLabs.label")) {
                TextField(L("costRates.elevenLabs.field"), value: rates.elevenLabsField, format: .number.precision(.fractionLength(2...4)), prompt: Text(L("costRates.elevenLabs.none")))
                    .followsAccessibilityValue()
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
            }
            Button(L("costRates.reset")) {
                rates.elevenLabs = 0
            }
            .disabled(rates.value == CostRates())
        } header: {
            Text(L("costRates.header"))
        } footer: {
            Text(L("costRates.footer"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
