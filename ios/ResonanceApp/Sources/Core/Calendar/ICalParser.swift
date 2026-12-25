import Foundation

// Parses the supported, deliberately small iCalendar event subset used by calendar subscriptions.

/// A normalized occurrence of a VEVENT. All-day events run from local midnight to local midnight.
struct ICalEvent {
    let id: String
    let summary: String
    let startDate: Date
    let endDate: Date
    let location: String?
}

struct ICalFeed {
    let events: [ICalEvent]
    /// Events or series that could not be read and are therefore missing from `events`.
    let omitted: Int
}

/// Keeps subscription parsing intentionally narrow and leaves out what it cannot read correctly.
enum ICalParser {
    /// Keeps a series with no end from filling the store.
    static let maxOccurrences = 5_000
    /// Dates that may be looked at for all series of a feed together.
    static let maxSteps = 200_000

    private struct Property {
        let parameters: [String: String]
        let value: String
    }

    private typealias Component = [String: [Property]]

    private struct Moment {
        let date: Date
        let isDateOnly: Bool
        let timeZone: TimeZone
        /// The day as it is written, such as 20260309, whatever the zone.
        let day: Int
    }

    /// Days follow the calendar across a clock change; seconds are elapsed time.
    private struct Length {
        let days: Int
        let seconds: TimeInterval

        func end(from start: Date, calendar: Calendar) -> Date {
            (calendar.date(byAdding: .day, value: days, to: start) ?? start).addingTimeInterval(seconds)
        }
    }

    /// Series are expanded from one year before `now` to one year after it.
    static func parse(_ raw: String, now: Date = Date(), localTimeZone: TimeZone = .current) -> ICalFeed {
        let components = eventComponents(in: raw)
        var omitted = 0
        var events: [String: ICalEvent] = [:]
        var replaced: [String: [Moment]] = [:]
        var steps = maxSteps
        var masters: [Component] = []

        func add(_ component: Component, start: Date, length: Length, timeZone: TimeZone) {
            guard events.count < maxOccurrences else {
                omitted += 1
                return
            }
            let uid = component["UID"]?.first?.value ?? UUID().uuidString
            let id = "\(uid)/\(Int(start.timeIntervalSince1970))"
            let summary = text(component["SUMMARY"]) ?? String(localized: "Event without a title")
            events[id] = ICalEvent(
                id: id, summary: summary, startDate: start,
                endDate: length.end(from: start, calendar: calendar(timeZone)), location: text(component["LOCATION"])
            )
        }

        // Changed and cancelled occurrences first, so that their series leaves those dates free.
        for component in components {
            guard let property = component["RECURRENCE-ID"]?.first else {
                masters.append(component)
                continue
            }
            guard let original = moment(property, local: localTimeZone) else {
                omitted += 1
                continue
            }
            // A change of this and all later occurrences is not supported; the one date is still shown.
            if property.parameters["RANGE"] != nil { omitted += 1 }
            replaced[component["UID"]?.first?.value ?? "", default: []].append(original)
            guard !isCancelled(component) else { continue }
            guard let (start, length) = span(of: component, local: localTimeZone) else {
                omitted += 1
                continue
            }
            add(component, start: start.date, length: length, timeZone: start.timeZone)
        }

        let window = ICalWindow(around: now)
        for component in masters where !isCancelled(component) {
            guard let (start, length) = span(of: component, local: localTimeZone) else {
                omitted += 1
                continue
            }
            // Extra dates are not supported; the event itself is still shown.
            if component["RDATE"] != nil { omitted += 1 }
            guard let rule = component["RRULE"]?.first else {
                add(component, start: start.date, length: length, timeZone: start.timeZone)
                continue
            }
            let calendar = calendar(start.timeZone)
            guard let recurrence = ICalRecurrence(rule.value, start: start.date, calendar: calendar),
                  let excluded = excludedDates(component["EXDATE"] ?? [], local: localTimeZone),
                  let starts = recurrence.starts(in: window, steps: &steps, endingAfter: { length.end(from: $0, calendar: calendar) })
            else {
                omitted += 1
                continue
            }
            let left = excluded + (replaced[component["UID"]?.first?.value ?? ""] ?? [])
            let dates = Set(left.filter { !$0.isDateOnly }.map(\.date))
            // A bare date means the whole day, in the zone of the series.
            let days = Set(left.filter(\.isDateOnly).map(\.day))
            let remaining = starts.filter { date in
                !dates.contains(date) && !days.contains(dayNumber(date, calendar))
            }
            guard events.count + remaining.count <= maxOccurrences else {
                omitted += 1
                continue
            }
            for date in remaining { add(component, start: date, length: length, timeZone: start.timeZone) }
        }

        let sorted = events.values.sorted { ($0.startDate, $0.id) < ($1.startDate, $1.id) }
        return ICalFeed(events: sorted, omitted: omitted)
    }

    // MARK: - Lines

    /// The properties of every VEVENT, without those of alarms and other parts nested in it.
    private static func eventComponents(in raw: String) -> [Component] {
        var result: [Component] = []
        var current: Component?
        var nested = 0
        for line in unfoldLines(raw) {
            guard let (name, property) = property(line) else { continue }
            let kind = property.value.uppercased()
            if current == nil {
                if name == "BEGIN", kind == "VEVENT" { current = [:] }
            } else if name == "BEGIN" {
                nested += 1
            } else if name == "END" {
                if nested > 0 {
                    nested -= 1
                } else if let component = current {
                    result.append(component)
                    current = nil
                }
            } else if nested == 0 {
                current?[name, default: []].append(property)
            }
        }
        return result
    }

    private static func unfoldLines(_ raw: String) -> [String] {
        // Normalize line endings: CRLF and bare CR to LF
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result: [String] = []
        var buffer = ""
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.first == " " || line.first == "\t" {
                buffer += line.dropFirst()
            } else {
                if !buffer.isEmpty {
                    result.append(buffer)
                }
                buffer = String(line)
            }
        }
        if !buffer.isEmpty {
            result.append(buffer)
        }
        return result
    }

    /// `NAME;PARAM="a:b":value`. Separators inside quotes belong to the parameter.
    private static func property(_ line: String) -> (String, Property)? {
        var parts: [String] = []
        var part = ""
        var quoted = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                quoted.toggle()
            } else if !quoted, character == ";" {
                parts.append(part)
                part = ""
            } else if !quoted, character == ":" {
                parts.append(part)
                var parameters: [String: String] = [:]
                for parameter in parts.dropFirst() {
                    let pair = parameter.split(separator: "=", maxSplits: 1).map(String.init)
                    if pair.count == 2 { parameters[pair[0].uppercased()] = pair[1] }
                }
                let value = String(line[line.index(after: index)...])
                return (parts[0].uppercased(), Property(parameters: parameters, value: value))
            } else {
                part.append(character)
            }
            index = line.index(after: index)
        }
        return nil
    }

    private static func text(_ properties: [Property]?) -> String? {
        guard let value = properties?.first?.value else { return nil }
        var result = ""
        var escaped = false
        for character in value {
            if escaped {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func isCancelled(_ component: Component) -> Bool {
        component["STATUS"]?.first?.value.uppercased() == "CANCELLED"
    }

    // MARK: - Times

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func span(of component: Component, local: TimeZone) -> (Moment, Length)? {
        guard let property = component["DTSTART"]?.first, let start = moment(property, local: local) else { return nil }
        let length: Length
        if let property = component["DTEND"]?.first {
            guard let end = moment(property, local: local), end.isDateOnly == start.isDateOnly,
                  end.date >= start.date else { return nil }
            if start.isDateOnly {
                let days = calendar(local).dateComponents([.day], from: start.date, to: end.date).day ?? 0
                length = Length(days: max(days, 1), seconds: 0)
            } else {
                length = Length(days: 0, seconds: end.date.timeIntervalSince(start.date))
            }
        } else if let value = component["DURATION"]?.first?.value {
            guard let duration = duration(value) else { return nil }
            length = duration
        } else {
            length = Length(days: start.isDateOnly ? 1 : 0, seconds: 0)
        }
        return (start, length)
    }

    private static func dayNumber(_ date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    private static func moment(_ property: Property, local: TimeZone) -> Moment? {
        moment(property.value, zoneName: property.parameters["TZID"], local: local)
    }

    private static func moment(_ value: String, zoneName: String?, local: TimeZone) -> Moment? {
        var digits = Substring(value)
        var timeZone = local
        if digits.hasSuffix("Z") {
            guard let utc = TimeZone(identifier: "UTC") else { return nil }
            digits = digits.dropLast()
            timeZone = utc
        } else if let zoneName, digits.count > 8 {
            guard let named = zone(named: zoneName) else { return nil }
            timeZone = named
        }
        let isDateOnly = digits.count == 8
        let characters = Array(digits)
        guard isDateOnly || (characters.count == 15 && characters[8] == "T") else { return nil }

        func number(_ range: Range<Int>) -> Int? {
            let text = String(characters[range])
            return text.allSatisfy(\.isNumber) ? Int(text) : nil
        }
        guard let year = number(0..<4), let month = number(4..<6), let day = number(6..<8) else { return nil }
        var components = DateComponents(year: year, month: month, day: day)
        if !isDateOnly {
            guard let hour = number(9..<11), let minute = number(11..<13), let second = number(13..<15),
                  hour < 24, minute < 60, second <= 60 else { return nil }
            (components.hour, components.minute, components.second) = (hour, minute, second)
        }
        let calendar = calendar(timeZone)
        // Calendar would turn a 30 February into a day in March.
        guard let date = calendar.date(from: components),
              calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month
        else { return nil }
        return Moment(date: date, isDateOnly: isDateOnly, timeZone: timeZone, day: year * 10_000 + month * 100 + day)
    }

    /// Exchange and Outlook write Windows names instead of the usual ones.
    private static let windowsZones = [
        "W. Europe Standard Time": "Europe/Berlin",
        "Central Europe Standard Time": "Europe/Budapest",
        "Central European Standard Time": "Europe/Warsaw",
        "Romance Standard Time": "Europe/Paris",
        "GMT Standard Time": "Europe/London"
    ]

    /// Some exporters put a path in front of the zone, such as `/mozilla.org/.../Europe/Berlin`.
    private static func zone(named name: String) -> TimeZone? {
        if let zone = TimeZone(identifier: windowsZones[name] ?? name) { return zone }
        let parts = name.split(separator: "/")
        return [3, 2].lazy
            .compactMap { parts.count >= $0 ? TimeZone(identifier: parts.suffix($0).joined(separator: "/")) : nil }
            .first
    }

    /// `P1D`, `PT1H30M`, `P2W`. Negative lengths are not events.
    private static func duration(_ value: String) -> Length? {
        var text = Substring(value.uppercased())
        if text.hasPrefix("+") { text = text.dropFirst() }
        guard text.hasPrefix("P"), text.count > 2 else { return nil }
        var days = 0
        var seconds = 0
        var number = ""
        var inTime = false
        for character in text.dropFirst() {
            if character.isNumber {
                number.append(character)
                continue
            }
            if character == "T", !inTime, number.isEmpty {
                inTime = true
                continue
            }
            guard let amount = Int(number), amount <= 100_000 else { return nil }
            number = ""
            switch (character, inTime) {
            case ("W", false): days += amount * 7
            case ("D", false): days += amount
            case ("H", true): seconds += amount * 3_600
            case ("M", true): seconds += amount * 60
            case ("S", true): seconds += amount
            default: return nil
            }
        }
        return number.isEmpty ? Length(days: days, seconds: TimeInterval(seconds)) : nil
    }

    /// Nil when one date cannot be read, because the series would then show a removed occurrence.
    private static func excludedDates(_ properties: [Property], local: TimeZone) -> [Moment]? {
        var result: [Moment] = []
        for property in properties {
            for value in property.value.split(separator: ",") {
                guard let date = moment(String(value), zoneName: property.parameters["TZID"], local: local) else { return nil }
                result.append(date)
            }
        }
        return result
    }
}
