import Foundation

/// The body of POST /api/events, as Siri's calendar schema (native/ios/CalendarSchema.swift) and
/// Add an event fill it: timed events as instants; all-day ones as the household's days, the end
/// the day after the last (Kinwall's ends are exclusive). Empty fields are left out.
public struct NewEvent: Encodable, Equatable, Sendable {
    public let title: String
    public let start: String
    public let end: String
    public let allDay: Bool
    /// nil: the family's default calendar for new events.
    public var calendarId: String?
    public var location: String?
    public var description: String?
    public var memberIds: [String]?
    public var rrule: String?

    /// `end` nil (or before the start): the family's usual length (`usualMinutes`), or a single day.
    public init(title: String, start: Date, end: Date?, allDay: Bool, timeZone: TimeZone, usualMinutes: Int = 60,
                location: String? = nil, notes: String? = nil, memberIds: [String] = []) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.allDay = allDay
        let end = end.flatMap { $0 >= start ? $0 : nil }
        if allDay {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            let first = cal.startOfDay(for: start)
            let last = cal.startOfDay(for: end ?? start)
            self.start = Self.day(first, timeZone)
            self.end = Self.day(cal.date(byAdding: .day, value: 1, to: last) ?? last, timeZone)
        } else {
            let iso = ISO8601DateFormatter()
            self.start = iso.string(from: start)
            self.end = iso.string(from: end.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(Double(usualMinutes) * 60))
        }
        self.location = location?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.description = notes?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.memberIds = memberIds.isEmpty ? nil : memberIds
    }

    private static func day(_ date: Date, _ tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Siri's repeat as an RRULE, or nil for one Kinwall can't keep (more often than daily, or
    /// limits it has no field for): the event is then saved once rather than with a wrong repeat.
    @available(macOS 15.2, iOS 18.2, watchOS 11.2, *)
    public static func rrule(_ rule: Calendar.RecurrenceRule) -> String? {
        let freq: String
        switch rule.frequency {
        case .daily: freq = "DAILY"
        case .weekly: freq = "WEEKLY"
        case .monthly: freq = "MONTHLY"
        case .yearly: freq = "YEARLY"
        default: return nil
        }
        guard rule.months.isEmpty, rule.daysOfTheMonth.isEmpty, rule.daysOfTheYear.isEmpty, rule.weeks.isEmpty,
              rule.hours.isEmpty, rule.minutes.isEmpty, rule.seconds.isEmpty, rule.setPositions.isEmpty else { return nil }
        var parts = ["FREQ=\(freq)"]
        if rule.interval > 1 { parts.append("INTERVAL=\(rule.interval)") }
        if !rule.weekdays.isEmpty {
            let codes: [Locale.Weekday: String] = [.monday: "MO", .tuesday: "TU", .wednesday: "WE", .thursday: "TH", .friday: "FR", .saturday: "SA", .sunday: "SU"]
            var days: [String] = []
            for w in rule.weekdays {
                switch w {
                case .every(let d): if let c = codes[d] { days.append(c) }
                case .nth(let n, let d): if let c = codes[d] { days.append("\(n)\(c)") }
                @unknown default: return nil
                }
            }
            parts.append("BYDAY=\(days.joined(separator: ","))")
        }
        if let count = rule.end.occurrences { parts.append("COUNT=\(count)") }
        else if let until = rule.end.date {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            parts.append("UNTIL=\(f.string(from: until))")
        }
        return parts.joined(separator: ";")
    }
}
