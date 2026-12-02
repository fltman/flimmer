import Foundation

/// How a number field reads, steps and shows its value (the series'
/// rule "Sifferfält tar emot inskrivning och piltangenter (⇧ för större steg)"): what is typed in the
/// app's language, with or without its unit, the arrow keys one step and ⇧ ten, onto the step's
/// grid and within the range. The app's `NumberField` shows it; `NumberFieldState` holds what is typed.
public struct NumberEntry: Sendable, Equatable {
    public enum Unit: Sendable, Equatable {
        case none, seconds, percent, pixels, millimeters, aperture
        /// An amount; the code or sign may be typed with it ("12 kr", "0,30 US$").
        case currency(String)
    }

    public var unit: Unit
    /// ↑ and ↓.
    public var step: Double
    /// ⇧↑ and ⇧↓: ten steps unless said.
    public var bigStep: Double
    public var range: ClosedRange<Double>
    /// How many decimals the field shows.
    public var fractionDigits: ClosedRange<Int>
    /// What is typed is the value times this (percent: 80 is 0,8).
    public var scale: Double = 1
    /// An empty field is a value of its own: no value (a shot's length may be no length).
    public var allowsEmpty = false

    public init(unit: Unit, step: Double, bigStep: Double? = nil, range: ClosedRange<Double>,
                fractionDigits: ClosedRange<Int>, scale: Double = 1, allowsEmpty: Bool = false) {
        self.unit = unit
        self.step = step
        self.bigStep = bigStep ?? step * 10
        self.range = range
        self.fractionDigits = fractionDigits
        self.scale = scale
        self.allowsEmpty = allowsEmpty
    }

    // MARK: Kinds

    /// Seconds: "1,5", "1,5 s", "1:30".
    public static func seconds(step: Double, range: ClosedRange<Double>) -> Self {
        Self(unit: .seconds, step: step, range: range, fractionDigits: 0...2)
    }

    /// A shot's length: 0,5 s, ⇧ 5 s, more than nothing, and an empty field is no length. Reads as
    /// the shot list's length cell does (`ShotLengthText`), "1:30" too.
    public static let shotLength: Self = {
        var entry = NumberEntry.seconds(step: 0.5, range: 0.01...86_400)
        entry.allowsEmpty = true
        return entry
    }()

    /// A 0…1 fraction shown as a percentage: 1 %, ⇧ 10 %.
    public static func percent(range: ClosedRange<Double> = 0...1) -> Self {
        Self(unit: .percent, step: 0.01, range: range, fractionDigits: 0...0, scale: 100)
    }

    /// Whole numbers (pixels unless said): 1, ⇧ 10.
    public static func whole(range: ClosedRange<Double>, unit: Unit = .pixels) -> Self {
        Self(unit: unit, step: 1, range: range, fractionDigits: 0...0)
    }

    /// An f-number, f/1.2–f/22 in tenths: "f/2,8", "f/2.8", "2,8".
    public static let aperture = Self(unit: .aperture, step: 0.1, bigStep: 1, range: 1.2...22, fractionDigits: 0...1)

    /// A focal length in whole millimetres: "35", "35 mm".
    public static func millimeters(range: ClosedRange<Double>) -> Self {
        Self(unit: .millimeters, step: 1, range: range, fractionDigits: 0...0)
    }

    // MARK: Reading

    /// The app's language: "4,5" in Swedish, "4.5" in English; the unit may be typed ("1,5 s", "80 %",
    /// "80\u{00A0}%", "f/2.8", "35 mm"); seconds take "1:30". nil: not a
    /// number, or outside the range.
    public func parse(_ text: String) -> Double? {
        guard let value = number(text), range.contains(value) else { return nil }
        return value
    }

    /// The number typed, without looking at the range; nil when it is not a number.
    func number(_ text: String) -> Double? {
        var t = Self.trimmed(text)
        if t.isEmpty { return nil }
        if unit == .seconds, t.contains(":") {
            if case .seconds(let s) = ShotLengthText.parse(t) { return s }
            return nil
        }
        t = stripUnit(t)
        guard let typed = Self.decimal(t) else { return nil }
        let value = typed / scale
        return value.isFinite ? value : nil
    }

    /// Typing is under way and may still become a number ("-", "f/", a number below a range that
    /// starts above zero, which more digits can reach): not an error yet.
    func isUnderWay(_ text: String) -> Bool {
        let t = stripUnit(Self.trimmed(text))
        if t.isEmpty || t == "-" || t == "+" { return true }
        guard let value = number(text) else { return false }
        return value >= 0 && value < range.lowerBound
    }

    private func stripUnit(_ text: String) -> String {
        var t = text
        func dropSuffix(_ words: [String]) {
            for word in words where t.lowercased().hasSuffix(word) {
                t = String(t.dropLast(word.count)); break
            }
        }
        switch unit {
        case .none: break
        case .seconds: dropSuffix(["sekunder", "sekund", "seconds", "second", "sek", "sec", "s"])   // i18n:ok: what may be typed after a number in either language, never shown
        case .percent: dropSuffix(["%"])
        case .pixels: dropSuffix(["px"])
        case .millimeters: dropSuffix(["mm"])
        case .aperture:
            for prefix in ["f/", "ƒ/", "f", "ƒ"] where t.lowercased().hasPrefix(prefix) {
                t = String(t.dropFirst(prefix.count)); break
            }
        case .currency(let code):
            if !code.isEmpty {
                for edge in [code, code.lowercased()] {
                    if t.hasSuffix(edge) { t = String(t.dropLast(edge.count)) }
                    if t.hasPrefix(edge) { t = String(t.dropFirst(edge.count)) }
                }
            }
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: "$€£"))
        }
        return Self.trimmed(t)
    }

    /// Spaces, including the no-break spaces the catalog and the region write.
    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{00A0}\u{202F}")))
    }

    /// A plain decimal number in the region's way: in Swedish "4,5" (and "4.5"), the thousands
    /// separated by a space; in English "4.5", "1,920" (and "2,8", which can only be a decimal).
    private static func decimal(_ text: String) -> Double? {
        var t = text.filter { $0 != " " && $0 != "\u{00A0}" && $0 != "\u{202F}" }
        if Localization.locale.decimalSeparator == "," {
            t = t.replacingOccurrences(of: ",", with: ".")
        } else if t.wholeMatch(of: /[+-]?\d{1,3}(,\d{3})+(\.\d*)?/) != nil {
            t = t.replacingOccurrences(of: ",", with: "")
        } else {
            t = t.replacingOccurrences(of: ",", with: ".")
        }
        t = t.replacingOccurrences(of: "−", with: "-")
        guard t.wholeMatch(of: /[+-]?(\d+\.?\d*|\.\d+)/) != nil else { return nil }
        return Double(t)
    }

    // MARK: Stepping and showing

    /// One step up or down (⇧: bigStep), onto the step's grid, within `range`: 4,3 ↑ is 4,5 with
    /// steps of 0,5, and ⇧ is ten steps of that grid.
    public func stepped(_ value: Double, up: Bool, shift: Bool) -> Double {
        guard step > 0 else { return clamped(value) }
        let steps = shift ? max(1, (bigStep / step).rounded()) : 1
        let position = value / step
        let index: Double
        if abs(position - position.rounded()) < 1e-6 {
            index = position.rounded() + (up ? steps : -steps)
        } else {
            index = up ? position.rounded(.up) + (steps - 1) : position.rounded(.down) - (steps - 1)
        }
        return clamped(Self.tidy(index * step))
    }

    /// The value as the field shows it, in the app's language (percent through SpokenValue.percent;
    /// an f-number as "f/2,8").
    public func text(_ value: Double) -> String {
        switch unit {
        case .percent where scale == 100: return SpokenValue.percent(value)
        case .aperture: return "f/" + Localization.number(value, fractionDigits: fractionDigits)
        default: return Localization.number(value * scale, fractionDigits: fractionDigits)
        }
    }

    /// The help when what is typed is not a value here: "Skriv ett tal från 16 till 8192." (a
    /// shot's length: "Skriv längden i sekunder, till exempel 4,5 eller 1:30.").
    public var help: String {
        if self == .shotLength { return ShotLengthText.help }
        return L("numberField.range", text(range.lowerBound), text(range.upperBound))
    }

    func clamped(_ value: Double) -> Double { min(max(value, range.lowerBound), range.upperBound) }

    /// 0,1 × 7 is 0,7000000000000001: rounded off far below anything a field shows.
    private static func tidy(_ value: Double) -> Double { (value * 1e9).rounded() / 1e9 }
}

/// What one number field holds while it is edited (mönster 12 and 17): what is
/// typed shows at once (`live`, `onLive`: a preview, the slider beside it, a sheet's check), but it
/// is sent ONCE: at Return, Tab or when focus leaves (`submit`), or when a run of arrow presses has
/// been quiet. Three presses are one change and one ⌘Z, not three; a
/// field that sends from its binding used to send "1" and then "1,5". Esc (`cancel`) puts back
/// what was there and sends nothing, as `FieldDraft`.
@MainActor
public final class NumberFieldState {
    public let entry: NumberEntry
    /// What is stored: the value the field started from, or the last one sent.
    public private(set) var value: Double?
    /// What the field and its slider show now.
    public private(set) var live: Double?
    private var draft: FieldDraft
    private let onLive: ((Double?) -> Void)?
    private let commit: (_ before: Double?, _ after: Double?) -> Void
    private var quiet: QuietCommit<Int, Double?>?
    private var discarding = false

    public init(entry: NumberEntry, value: Double?, onLive: ((Double?) -> Void)? = nil,
                commit: @escaping (_ before: Double?, _ after: Double?) -> Void) {
        self.entry = entry
        self.value = value
        self.live = value
        self.onLive = onLive
        self.commit = commit
        draft = FieldDraft(original: Self.shown(value, entry))
    }

    /// What the field shows.
    public var text: String { draft.text }

    /// What is typed is not a number here (a red frame and `entry.help`); typing that is still
    /// under way ("-", the first digit of 1920) is not.
    public var isInvalid: Bool {
        let t = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        return entry.parse(t) == nil && !entry.isUnderWay(t)
    }

    /// The field reads differently from what is stored, or arrows wait to be sent: Esc belongs to
    /// the field first.
    public var isEditing: Bool { draft.isEditing || quiet?.isPending == true }

    /// Typed: `live` follows when the text is a number; nothing is sent. A run of arrows before it
    /// is sent first (that was a gesture of its own).
    public func typed(_ text: String) {
        quiet?.flush()
        draft.text = text
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            if entry.allowsEmpty { show(nil) }
        } else if let parsed = entry.parse(t) {
            show(parsed)
        }
    }

    /// ↑ or ↓ (⇧: ten steps): shown at once; the run is sent when it has been quiet.
    public func arrow(up: Bool, shift: Bool) {
        // An empty field (no length yet) starts from the bottom of the range.
        let next = live.map { entry.stepped($0, up: up, shift: shift) }
            ?? (up ? entry.stepped(entry.range.lowerBound, up: true, shift: shift) : entry.range.lowerBound)
        show(next)
        draft.text = Self.shown(next, entry)
        quiets().push(0, before: value, after: next)
    }

    /// Return, Tab, the field loses focus: one commit if the value changed. What is not a value
    /// here is not sent, and the field shows the value again.
    public func submit() {
        quiet?.flush()
        let t = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let next: Double?
        if t.isEmpty, entry.allowsEmpty {
            next = nil
        } else if let parsed = entry.parse(t) {
            next = parsed
        } else {
            settle(value)
            return
        }
        send(value, next)
        settle(next)
    }

    /// Esc: back to what is stored, nothing sent (also not a run of arrows still waiting).
    public func cancel() {
        discarding = true
        quiet?.flush()
        discarding = false
        settle(value)
    }

    /// The view goes away: what waits is sent.
    public func flush() {
        quiet?.flush()
        if draft.isEditing { submit() }
    }

    /// The model changed from elsewhere (the server, another window): taken only while nothing
    /// is being typed or waits to be sent.
    public func external(_ value: Double?) {
        guard !isEditing else { return }
        self.value = value
        settle(value)
    }

    // MARK: Inside

    private func quiets() -> QuietCommit<Int, Double?> {
        if let quiet { return quiet }
        let made = QuietCommit<Int, Double?> { [weak self] _, before, after in
            guard let self, !self.discarding else { return }
            self.send(before, after)
            self.draft = FieldDraft(original: Self.shown(after, self.entry))
        }
        quiet = made
        return made
    }

    private func send(_ before: Double?, _ after: Double?) {
        guard before != after else { return }
        value = after
        commit(before, after)
    }

    /// The field shows `value` and is no longer being edited.
    private func settle(_ value: Double?) {
        show(value)
        draft = FieldDraft(original: Self.shown(value, entry))
    }

    private func show(_ next: Double?) {
        guard next != live else { return }
        live = next
        onLive?(next)
    }

    private static func shown(_ value: Double?, _ entry: NumberEntry) -> String {
        value.map(entry.text) ?? ""
    }
}
