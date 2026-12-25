import Foundation

// Sorts stored events into days, coming ones apart from past ones.

struct CalendarAgendaDay: Identifiable {
    let date: Date
    let events: [CalendarEvent]
    var id: Date { date }
}

enum CalendarAgenda {
    /// Coming days, soonest first. An event that already runs is listed under today.
    static func upcoming(_ events: [CalendarEvent], now: Date, calendar: Calendar) -> [CalendarAgendaDay] {
        let today = calendar.startOfDay(for: now)
        let coming = events.filter { !isPast($0, now: now) }.sorted { $0.startDate < $1.startDate }
        return days(coming) { max(calendar.startOfDay(for: $0.startDate), today) }
            .sorted { $0.date < $1.date }
    }

    /// Past days, latest first.
    static func past(_ events: [CalendarEvent], now: Date, calendar: Calendar) -> [CalendarAgendaDay] {
        let over = events.filter { isPast($0, now: now) }.sorted { $0.startDate < $1.startDate }
        return days(over) { calendar.startOfDay(for: $0.startDate) }
            .sorted { $0.date > $1.date }
    }

    /// From a midnight to a later midnight.
    static func isAllDay(_ event: CalendarEvent, calendar: Calendar) -> Bool {
        event.endDate > event.startDate
            && event.startDate == calendar.startOfDay(for: event.startDate)
            && event.endDate == calendar.startOfDay(for: event.endDate)
    }

    private static func isPast(_ event: CalendarEvent, now: Date) -> Bool {
        event.endDate > event.startDate ? event.endDate <= now : event.startDate < now
    }

    private static func days(_ events: [CalendarEvent], day: (CalendarEvent) -> Date) -> [CalendarAgendaDay] {
        Dictionary(grouping: events, by: day).map { CalendarAgendaDay(date: $0.key, events: $0.value) }
    }
}
