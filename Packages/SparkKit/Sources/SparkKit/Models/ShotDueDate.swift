import Foundation

/// A shot's due date is a calendar day. The server stores it as 12:00 UTC of that day, so the
/// day reads the same in every time zone; these helpers convert between that and the dates a
/// date picker works with (midday in the user's calendar).
public enum ShotDueDate {
    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// The day as the server takes it: `2026-11-20`.
    public static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 1, d.day ?? 1)
    }

    /// The day a stored due date is (it is kept as 12:00 UTC of that day): `2026-11-20`.
    public static func storedDayString(_ stored: Date) -> String { dayString(stored, calendar: utc) }

    /// The stored day as a date in `calendar` (midday, so a picker shows that day).
    public static func localDate(fromStored stored: Date, calendar: Calendar = .current) -> Date {
        var d = utc.dateComponents([.year, .month, .day], from: stored)
        d.hour = 12
        return calendar.date(from: d) ?? stored
    }

    /// True when the day has passed (before today in `calendar`) and the shot is not finished.
    public static func isOverdue(_ stored: Date?, status: ShotStatus, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let stored, status != .done, status != .approved else { return false }
        let due = utc.dateComponents([.year, .month, .day], from: stored)
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        return (due.year!, due.month!, due.day!) < (today.year!, today.month!, today.day!)
    }

    /// Short label such as "20 nov." (with the year when it is not this year's).
    public static func label(_ stored: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = Localization.locale) -> String {
        let local = localDate(fromStored: stored, calendar: calendar)
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day().month(.abbreviated)
        if calendar.component(.year, from: local) != calendar.component(.year, from: now) { style = style.year() }
        return local.formatted(style)
    }
}
