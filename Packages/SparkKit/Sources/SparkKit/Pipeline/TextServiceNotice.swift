import Foundation
import Observation

// Text requests do not ask every time (the series' shared rules,
// the exception for text requests, the owner's decision of 2026-11-25; Glimmer's AIController+TextGate is the
// model). The first text request to a service shows a notice that says what is sent there, and
// Skicka is remembered for that service. A notice agreed to without pictures is shown again the
// first time pictures go. Inställningar › AI lists the services, each with Visa igen. A model on
// a local model server (Ollama) gets no notice: nothing goes to a paid service.

/// The pictures a text request sends with its text. The answer is text all the same.
public enum TextRequestPictures: String, Sendable, Hashable, CaseIterable {
    /// The selected picture (Promptinfo's picture analysis).
    case selected
    /// The mood board's pictures (Analysera… in the look development).
    case moodBoard
    /// The picture the user attached in the AI writer.
    case attachment
}

/// The services the user has been told about, kept in `UserDefaults` (it is a setting, shown in
/// Inställningar › AI, where Visa igen takes it back).
@MainActor
@Observable
public final class TextServiceNotice {
    /// The services whose notice has been answered Skicka.
    public static let shownKey = "paid.textNotice.shownServices"
    /// Those of them whose notice said that pictures go too.
    public static let picturesKey = "paid.textNotice.shownServicesWithPictures"
    /// The app's own; tests make theirs with their own defaults.
    public static let shared = TextServiceNotice(defaults: .standard)

    @ObservationIgnored private let defaults: UserDefaults
    /// The ids, sorted, as stored.
    public private(set) var shown: [String]
    public private(set) var shownWithPictures: [String]

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        shown = (defaults.stringArray(forKey: Self.shownKey) ?? []).sorted()
        shownWithPictures = (defaults.stringArray(forKey: Self.picturesKey) ?? []).sorted()
    }

    /// The services to list in Inställningar, by name.
    public var services: [PaidService] {
        shown.map(PaidService.init(id:)).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Whether the user has been told what goes to `service`; with `pictures`, by a notice that
    /// said pictures go too. Someone told while only text went is told again when pictures go.
    public func hasBeenShown(_ service: PaidService, pictures: Bool) -> Bool {
        shown.contains(service.id) && (!pictures || shownWithPictures.contains(service.id))
    }

    /// Whether the notice was agreed to with pictures, for the row in Inställningar.
    public func includesPictures(_ service: PaidService) -> Bool { shownWithPictures.contains(service.id) }

    /// Skicka in the notice: kept for `service` (and that pictures go, when they did).
    public func record(_ service: PaidService, pictures: Bool) {
        if !shown.contains(service.id) {
            shown = (shown + [service.id]).sorted()
            defaults.set(shown, forKey: Self.shownKey)
        }
        if pictures, !shownWithPictures.contains(service.id) {
            shownWithPictures = (shownWithPictures + [service.id]).sorted()
            defaults.set(shownWithPictures, forKey: Self.picturesKey)
        }
    }

    /// Visa igen: the next text request to `service` shows the notice again.
    public func reset(_ service: PaidService) {
        if shown.contains(service.id) {
            shown.removeAll { $0 == service.id }
            defaults.set(shown, forKey: Self.shownKey)
        }
        if shownWithPictures.contains(service.id) {
            shownWithPictures.removeAll { $0 == service.id }
            defaults.set(shownWithPictures, forKey: Self.picturesKey)
        }
    }

    /// What `PaidActionPolicy.decide` needs to know about a text request to `service` (nil: a
    /// local model server) with `pictures`.
    public func gate(service: PaidService?, pictures: TextRequestPictures?, unknownPrice: UnknownPriceConsent) -> TextRequestGate {
        TextRequestGate(service: service, pictures: pictures,
                        noticeShown: service.map { hasBeenShown($0, pictures: pictures != nil) } ?? true,
                        unknownPriceAccepted: unknownPrice.isAccepted(service))
    }

    // MARK: The words

    /// "Skicka till OpenRouter?"
    public static func title(_ service: PaidService) -> String { L("textNotice.title", service.displayName) }

    /// What goes to `service`: the text, and, when pictures go this time, "the text and the
    /// pictures" and which pictures. Then where it can be read again.
    public static func message(_ service: PaidService, pictures: TextRequestPictures?) -> String {
        var parts = [L("textNotice.text", service.displayName)]
        switch pictures {
        case .selected: parts.append(L("textNotice.pictures.selected", service.displayName))
        case .moodBoard: parts.append(L("textNotice.pictures.moodBoard", service.displayName))
        case .attachment: parts.append(L("textNotice.pictures.attachment", service.displayName))
        case nil: break
        }
        parts.append(L("textNotice.again"))
        return parts.joined(separator: " ")
    }

    /// The line by the send button and in a tool's pane, every time the price of a text request
    /// is unknown, also once the tick for the service is made (the series' shared rules).
    public static var unknownPriceLine: String { L("textNotice.unknownPrice") }
}
