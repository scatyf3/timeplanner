import Foundation

/// Which template a day uses (same keys as templates/day-templates.json).
public enum DayKind: String, Codable, CaseIterable, Sendable {
    case weekday, saturday, sunday

    public var label: String {
        switch self {
        case .weekday: return "工作日"
        case .saturday: return "周六"
        case .sunday: return "周日"
        }
    }
}

/// Day arithmetic shared with the web app and the desktop: a day runs from 4:00 to 4:00 the next morning, and
/// times inside it are minutes from its midnight (25:30 = 1:30 the next morning).
public enum Day {
    public static let startHour = 4

    /// Midnight of the day `now` belongs to (before 4 am it is still the day before).
    public static func logical(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now.addingTimeInterval(-Double(startHour) * 3600))
    }

    public static func key(_ day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func minutes(_ date: Date, day: Date) -> Int {
        Int((date.timeIntervalSince(day) / 60).rounded())
    }

    public static func date(minutes: Int, day: Date) -> Date {
        day.addingTimeInterval(Double(minutes) * 60)
    }

    /// "9:05", "0:30" — like the web app's hm().
    public static func hm(_ m: Int) -> String {
        "\((m / 60) % 24):" + String(format: "%02d", ((m % 60) + 60) % 60)
    }

    public static func kind(_ day: Date, calendar: Calendar = .current) -> DayKind {
        switch calendar.component(.weekday, from: day) {
        case 7: return .saturday
        case 1: return .sunday
        default: return .weekday
        }
    }

    /// 0 = Sunday … 6 = Saturday (JavaScript getDay), for rules ported from the web app.
    public static func jsWeekday(_ day: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.weekday, from: day) - 1
    }

    /// Which chores rotate in this week — the web app's odd().
    public static func oddWeek(_ day: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let d = utc.date(from: c) else { return false }
        let days = Int((d.timeIntervalSince1970 / 86400).rounded(.down))
        return ((days + 3) / 7) % 2 == 1
    }
}
