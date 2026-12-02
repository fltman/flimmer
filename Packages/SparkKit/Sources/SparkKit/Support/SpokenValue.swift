import Foundation

/// The values VoiceOver reads for sliders and toggles (`accessibilityValue`), in the app's
/// language and the user's region, so the same quantity sounds the same everywhere:
/// "80 %", "1,5 sekunder", "på"/"av" in Swedish, "80%", "1.5 seconds", "on"/"off" in English.
public enum SpokenValue {

    /// A 0…1 fraction as a whole percentage: 0.8 → "80 %". Values outside 0…1 are not clamped
    /// (a gain above 100 % is real).
    public static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .toNearestOrAwayFromZero).grouping(.never).locale(Localization.locale))
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Seconds with at most one decimal, in the region's format: 1.5 → "1,5 sekunder",
    /// 1 → "1 sekund". (A number with decimals has no count for the catalog's plural, so the
    /// two forms are two keys.)
    public static func seconds(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        let number = Localization.number(rounded, fractionDigits: 0...1)
        return rounded == 1 ? L("spoken.seconds.one", number) : L("spoken.seconds.other", number)
    }

    /// A count with its noun: (1, "gemensam scen", "gemensamma scener") → "1 gemensam scen",
    /// 3 → "3 gemensamma scener". For steppers, whose bare number says nothing. The nouns are
    /// the caller's, already in the app's language; a new text uses `L("…", count:)` instead.
    public static func count(_ n: Int, _ singular: String, _ plural: String) -> String {
        "\(n) \(n == 1 ? singular : plural)"
    }

    /// A shot by its name, said once: "Shot 5" for a shot named "Shot 5" (the name every new
    /// shot gets), "Shot 1A" for one named "1A". Without this a default name was read "Shot Shot 5".
    public static func shot(named name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Shot" }
        let lower = trimmed.lowercased()
        let saysShot = lower == "shot" || lower.hasPrefix("shot ") || lower.hasPrefix("shot:")
            || (lower.hasPrefix("shot") && lower.dropFirst(4).first?.isNumber == true)
        return saysShot ? trimmed : "Shot \(trimmed)"
    }

    /// A shot by its number in the scene and its name, without saying either twice:
    /// "Shot 5" when the name is "Shot 5", "Shot 5: Hamnen" otherwise.
    public static func shot(number: Int, name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "shot \(number)" { return "Shot \(number)" }
        return "Shot \(number): \(trimmed)"
    }

    /// A toggle's state.
    public static func onOff(_ on: Bool) -> String { on ? L("spoken.on") : L("spoken.off") }
}
