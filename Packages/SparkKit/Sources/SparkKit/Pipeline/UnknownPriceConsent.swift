import Foundation
import Observation

// "Priset är okänt – jag vill fortsätta ändå", ONCE PER SERVICE (the series' shared rules, "Okänt
// pris"): no paid action with an unknown price starts in the window until the user has ticked
// that the price is not known in advance. The tick is made once for each service, is kept, and
// stands in Inställningar where it can be taken back. The line that says the price is unknown
// is shown every time all the same. An agent's request never uses this: it carries
// `allowUnknownPrice` itself, every time (`UnknownPriceRule.agentRefusal`).

/// Who is paid: a provider (fal.ai, OpenAI …), a sibling app whose own service is paid, or the
/// Flimmer server's own work. The tick for an unknown price is made per service.
public struct PaidService: Sendable, Hashable, Identifiable {
    /// Stable: what is stored. `provider.fal`, `sibling.glimmer`, `server`.
    public let id: String

    public init(id: String) { self.id = id }

    public static func provider(_ provider: APIProvider) -> PaidService { PaidService(id: "provider.\(provider.rawValue)") }
    public static func sibling(_ sibling: Sibling) -> PaidService { PaidService(id: "sibling.\(sibling.slug)") }
    /// What the Flimmer server computes or sends on a key of its own that the app cannot name.
    public static let server = PaidService(id: "server")

    /// The service a catalogue provider id stands for ("fal", "fal-ai", "google" …); a provider
    /// that is none of the known ones (a custom model's) is a service of its own, by its id.
    public static func catalogProvider(_ name: String) -> PaidService {
        if let known = ProviderName.keyProvider(for: name) { return .provider(known) }
        return PaidService(id: "provider.\(name.lowercased())")
    }

    /// The service's name as the user knows it: "fal.ai", "Glimmer". Names of products are not translated.
    public var displayName: String {
        if id == Self.server.id { return L("paid.service.server") }
        let parts = id.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return id }
        switch parts[0] {
        case "provider": return APIProvider(rawValue: parts[1])?.title ?? parts[1]
        case "sibling": return Sibling.named(slug: parts[1])?.displayName ?? parts[1]
        default: return id
        }
    }
}

/// The services the user has said yes to an unknown price for. Kept in `UserDefaults` (it is a
/// setting, and is shown as one), so it lasts until it is taken back.
@MainActor
@Observable
public final class UnknownPriceConsent {
    public static let defaultsKey = "paid.unknownPrice.acceptedServices"
    /// The app's own; tests make theirs with their own defaults.
    public static let shared = UnknownPriceConsent(defaults: .standard)

    @ObservationIgnored private let defaults: UserDefaults
    /// The ids, sorted, as stored.
    public private(set) var accepted: [String]

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        accepted = (defaults.stringArray(forKey: Self.defaultsKey) ?? []).sorted()
    }

    /// The services to list in Inställningar, by name.
    public var services: [PaidService] {
        accepted.map(PaidService.init(id:)).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    public func isAccepted(_ service: PaidService?) -> Bool {
        guard let service else { return false }
        return accepted.contains(service.id)
    }

    public func accept(_ service: PaidService) {
        guard !accepted.contains(service.id) else { return }
        accepted = (accepted + [service.id]).sorted()
        defaults.set(accepted, forKey: Self.defaultsKey)
    }

    /// Takes the yes back: the next action with an unknown price from the service asks for the tick again.
    public func revoke(_ service: PaidService) {
        guard accepted.contains(service.id) else { return }
        accepted.removeAll { $0 == service.id }
        defaults.set(accepted, forKey: Self.defaultsKey)
    }
}

/// The rule itself, without a window: what the paid dialog shows and when it may be confirmed.
public enum UnknownPriceRule {
    /// What the dialog shows for an estimate (nil: the price is still being read).
    public struct Dialog: Sendable, Equatable {
        /// The line "Priset är okänt. …": EVERY time the price is unknown, also when the tick was made long ago.
        public var showsUnknownLine: Bool
        /// The box to tick: only until it has been ticked once for the service. An action whose
        /// service the app cannot name gets the box every time (nothing to remember it under).
        public var showsAcceptanceBox: Bool
        /// The line that says the tick is already made for the service, and where it can be taken back.
        public var showsAcceptedNote: Bool
    }

    public static func dialog(_ estimate: CostEstimate?, service: PaidService?, acceptedForService: Bool) -> Dialog {
        guard estimate == .unknown else { return Dialog(showsUnknownLine: false, showsAcceptanceBox: false, showsAcceptedNote: false) }
        let accepted = service != nil && acceptedForService
        return Dialog(showsUnknownLine: true, showsAcceptanceBox: !accepted, showsAcceptedNote: accepted)
    }

    /// Whether the dialog may be confirmed: never while the price is being read; a known price
    /// at once; an unknown one only with the tick, made now or once before for the service.
    public static func canConfirm(_ estimate: CostEstimate?, service: PaidService?, acceptedForService: Bool, tickedNow: Bool) -> Bool {
        guard let estimate else { return false }
        if estimate != .unknown { return true }
        return tickedNow || (service != nil && acceptedForService)
    }

    /// What to keep when the dialog is confirmed: the service, when the box was ticked in a
    /// dialog that showed an unknown price. Nothing for a known price or an unnamed service.
    public static func serviceToRemember(_ estimate: CostEstimate?, service: PaidService?, tickedNow: Bool) -> PaidService? {
        guard estimate == .unknown, tickedNow else { return nil }
        return service
    }

    /// An agent's paid request whose price the app does not know: refused (422 `unprocessable`,
    /// reason `unknown_price`) unless THIS request has `"allowUnknownPrice": true`. Nothing is
    /// remembered for an agent, and the user's own tick for the service does not count for it.
    public static func agentRefusal(operation: String, priceKnown: Bool, allowUnknownPrice: Bool, what: String) -> AgentAPIError? {
        guard !priceKnown, !allowUnknownPrice else { return nil }
        return AgentAPIError.unprocessable(
            unknownPriceReason,
            "\(operation): Flimmer does not know what \(what) costs, and \"allowPaid\": true does not mean \"whatever it costs\". "
            + "Nothing was sent. Send \"allowUnknownPrice\": true as well, in this request, only if the user has accepted a price that is not known in advance.")
    }

    public static let unknownPriceReason = "unknown_price"

    /// A sibling's paid step whose price the sibling does not state: `allowUnknownPrice` may be
    /// sent only when the user has said yes to an unknown price for THAT sibling in Flimmer.
    /// `needed`: some paid operation in the request has no known price.
    public enum SiblingDecision: Sendable, Equatable {
        /// Send the request; `allowUnknownPrice` is whether the field goes with it.
        case send(allowUnknownPrice: Bool)
        /// Not sent: the user has not accepted an unknown price for the sibling.
        case refuse
    }

    public static func sibling(needed: Bool, allowPaid: Bool, acceptedForSibling: Bool) -> SiblingDecision {
        guard needed else { return .send(allowUnknownPrice: false) }
        return allowPaid && acceptedForSibling ? .send(allowUnknownPrice: true) : .refuse
    }
}
