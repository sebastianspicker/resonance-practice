import Foundation

// The simple repetitions of a timetable: daily or weekly, with interval, count, end date and weekdays.

struct ICalWindow {
    let start: Date
    let end: Date

    /// One year back for past events, one year ahead for coming ones.
    init(around now: Date) {
        let year: TimeInterval = 366 * 86_400
        start = now.addingTimeInterval(-year)
        end = now.addingTimeInterval(year)
    }
}

struct ICalRecurrence {
    private static let weekdayNames = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    private let start: Date
    private let calendar: Calendar
    private let isWeekly: Bool
    private let interval: Int
    private let count: Int?
    private let until: Date?
    private let weekdays: Set<Int>
    private let weekStart: Int

    /// Nil for any rule this type would expand wrongly.
    init?(_ rule: String, start: Date, calendar: Calendar) {
        var parts: [String: String] = [:]
        for part in rule.uppercased().split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return nil }
            parts[pair[0]] = pair[1]
        }
        guard Set(parts.keys).isSubset(of: ["FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "WKST"]),
              let frequency = parts["FREQ"], frequency == "DAILY" || frequency == "WEEKLY",
              let interval = Int(parts["INTERVAL"] ?? "1"), (1...1_000).contains(interval) else { return nil }
        var count: Int?
        if let value = parts["COUNT"] {
            guard let number = Int(value), number > 0 else { return nil }
            count = number
        }
        var until: Date?
        if let value = parts["UNTIL"] {
            guard let date = Self.lastInstant(value, calendar: calendar) else { return nil }
            until = date
        }
        var weekdays: Set<Int> = []
        for name in parts["BYDAY"]?.split(separator: ",") ?? [] {
            guard let weekday = Self.weekdayNames[String(name)] else { return nil }
            weekdays.insert(weekday)
        }
        guard let weekStart = Self.weekdayNames[parts["WKST"] ?? "MO"] else { return nil }
        self.start = start
        self.calendar = calendar
        isWeekly = frequency == "WEEKLY"
        self.interval = interval
        self.count = count
        self.until = until
        self.weekdays = weekdays
        self.weekStart = weekStart
    }

    /// Starts of the occurrences that reach into the window. Every step costs one of `steps`, which all
    /// series of a feed share, so that no feed can keep the app busy. Nil when they are used up.
    func starts(in window: ICalWindow, steps: inout Int, endingAfter end: (Date) -> Date) -> [Date]? {
        let startWeekday = calendar.component(.weekday, from: start)
        let weekOffsets = (weekdays.isEmpty ? [startWeekday] : weekdays)
            .map { ($0 - weekStart + 7) % 7 }
            .sorted()
        let intoWeek = (startWeekday - weekStart + 7) % 7
        let periodDays = isWeekly ? 7 * interval : interval
        // Without a count, the periods long before the window need no visit.
        let daysBefore = calendar.dateComponents([.day], from: start, to: window.start).day ?? 0
        let first = count == nil ? max(0, daysBefore / periodDays - 2) : 0

        var result: [Date] = []
        var seen = 0
        for period in first... {
            let base = period * periodDays
            let offsets = isWeekly ? weekOffsets.map { base + $0 - intoWeek } : [base]
            for offset in offsets where offset >= 0 {
                steps -= 1
                guard steps >= 0 else { return nil }
                guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
                if date > window.end || until.map({ date > $0 }) == true { return result }
                if !isWeekly, !weekdays.isEmpty, !weekdays.contains(calendar.component(.weekday, from: date)) { continue }
                seen += 1
                if let count, seen > count { return result }
                if end(date) >= window.start { result.append(date) }
            }
        }
        return nil
    }

    /// `UNTIL` includes its value; a bare date includes the whole day.
    private static func lastInstant(_ value: String, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC") : calendar.timeZone
        if value.count == 8 {
            formatter.dateFormat = "yyyyMMdd"
            return formatter.date(from: value).flatMap {
                calendar.date(byAdding: .day, value: 1, to: $0)?.addingTimeInterval(-1)
            }
        }
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter.date(from: value.hasSuffix("Z") ? String(value.dropLast()) : value)
    }
}
