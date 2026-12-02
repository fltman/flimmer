import Foundation
import Observation

/// What the server refused, said where it happened: a change of a shot that
/// was refused goes back, as before, and the card, the row, the cell and the inspector say why
/// ("Ändringen sparades inte: …"), not only the window's subtitle. The next change of the same
/// thing that goes through takes the line away, and Stäng does too.
@MainActor
@Observable
public final class Refusals {
    private var messages: [String: String] = [:]

    public init() {}

    public func report(_ key: String, _ error: any Error) {
        report(key, message: Self.describe(error))
    }

    public func report(_ key: String, message: String) {
        messages[key] = L("refusal.notSaved", message)
    }

    public func message(for key: String) -> String? { messages[key] }

    public func clear(_ key: String) { messages[key] = nil }

    /// The server's own words when it gave any, else the system's.
    nonisolated static func describe(_ error: any Error) -> String {
        if case APIError.server(_, let message, _) = error, !message.isEmpty { return message }
        return error.localizedDescription
    }
}

/// A shot's length as typed in the shot list: "4,5", "4.5", " 6 " and "1:30" (90 s) are lengths;
/// "abc", "1:75", 0 and negative numbers are not, and are not saved (the field says why).
public enum ShotLengthText {
    public enum Parsed: Equatable, Sendable { case seconds(Double), empty, invalid }

    public static func parse(_ text: String) -> Parsed {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .empty }
        if t.contains(":") {
            let parts = t.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let m = Int(parts[0]), m >= 0,
                  let s = Double(parts[1].replacingOccurrences(of: ",", with: ".")), s >= 0, s < 60 else { return .invalid }
            let total = Double(m) * 60 + s
            return total > 0 ? .seconds(total) : .invalid
        }
        guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), v.isFinite, v > 0 else { return .invalid }
        return .seconds(v)
    }

    /// "Skriv längden i sekunder, till exempel 4,5 eller 1:30."
    public static var help: String { L("shotLength.help") }

    /// For a field's `validate`: the help when the text is no length; nil when it is one, or
    /// when the field is empty (it goes back to what is stored).
    public static func validate(_ text: String) -> String? {
        parse(text) == .invalid ? help : nil
    }

    /// A stored length as a field shows it: "4", "4,5" (the region's way, at most two decimals),
    /// or empty for none.
    public static func text(_ seconds: Double?, locale: Locale = Localization.locale) -> String {
        seconds.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale)) } ?? ""
    }

    /// `shot` with the length a field holds: its text when editing ended, or when the shot
    /// inspector is left while it is being typed. An empty or invalid text leaves the shot as it is.
    public static func applying(_ text: String?, to shot: Shot) -> Shot {
        guard let text, case .seconds(let seconds) = parse(text) else { return shot }
        var edited = shot
        if abs((shot.duration ?? -1) - seconds) > 0.0005 { edited.duration = seconds }
        return edited
    }
}
