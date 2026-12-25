import SwiftData
import SwiftUI

// The timetable from a calendar subscription: what comes next, and past events one step away.

struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CalendarEvent.startDate) private var events: [CalendarEvent]
    @StateObject private var calendarService = CalendarService()
    @State private var link = CalendarSubscriptionStore.load()
    @State private var isRefreshing = false
    @State private var problem: String?
    @State private var omittedCount = 0

    var body: some View {
        NavigationStack {
            Group {
                if link.isEmpty, events.isEmpty {
                    linkEditor(isPushed: false)
                } else {
                    agenda
                }
            }
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !link.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                            .disabled(isRefreshing)
                    }
                }
            }
        }
        .tint(AppTheme.ink)
    }

    private func linkEditor(isPushed: Bool) -> some View {
        CalendarLinkEditor(
            isPushed: isPushed, storedLink: link, isRefreshing: isRefreshing, problem: problem,
            save: save, remove: remove)
    }

    private var agenda: some View {
        let calendar = Calendar.autoupdatingCurrent
        let upcoming = CalendarAgenda.upcoming(events, now: Date(), calendar: calendar)
        let past = CalendarAgenda.past(events, now: Date(), calendar: calendar)
        return List {
            Group {
                if isRefreshing {
                    HStack(spacing: AppTheme.Spacing.small) {
                        ProgressView()
                        Text("Loading events")
                    }
                    .accessibilityElement(children: .combine)
                }
                if let problem {
                    Notice(.problem, title: String(localized: "Calendar not loaded"), message: problem) {
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.secondaryCompact)
                            .disabled(isRefreshing || link.isEmpty)
                    }
                }
                if omittedCount > 0 {
                    Text("\(omittedCount) events were left out because they could not be read.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.soft)
                }
                if upcoming.isEmpty, !isRefreshing, problem == nil {
                    Text("No upcoming events.").foregroundStyle(AppTheme.soft)
                }
            }
            .listRowSeparator(.hidden)
            CalendarDaySections(days: upcoming)
            Section {
                if !past.isEmpty {
                    NavigationLink("Past events") {
                        List { CalendarDaySections(days: past) }
                            .listStyle(.plain)
                            .navigationTitle("Past events")
                    }
                }
                NavigationLink("Calendar link") { linkEditor(isPushed: true).navigationTitle("Calendar link") }
            }
            .listRowSeparatorTint(AppTheme.line)
        }
        .listStyle(.plain)
        .refreshable { await refresh() }
    }

    /// Stores the link only once it is one the app may load.
    private func save(_ text: String) -> Bool {
        do {
            let url = try CalendarService.normalizedURL(from: text)
            try CalendarSubscriptionStore.save(url.absoluteString)
            link = url.absoluteString
            omittedCount = 0
            Task { await refresh() }
            return true
        } catch {
            report(ErrorText.message(for: error))
            return false
        }
    }

    private func remove() -> Bool {
        do {
            try calendarService.removeSubscription(modelContext: modelContext)
            link = ""
            problem = nil
            omittedCount = 0
            AccessibilityNotification.Announcement(String(localized: "Calendar removed")).post()
            return true
        } catch {
            report(ErrorText.message(for: error))
            return false
        }
    }

    private func refresh() async {
        guard !isRefreshing, !link.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        problem = nil
        let source = link
        do {
            let url = try CalendarService.normalizedURL(from: source)
            omittedCount = try await calendarService.refresh(
                from: url, modelContext: modelContext, isCurrent: { CalendarSubscriptionStore.load() == source })
            AccessibilityNotification.Announcement(String(localized: "Calendar updated")).post()
        } catch is CancellationError {
            // Another link, or none, took its place.
        } catch {
            report(ErrorText.message(for: error))
        }
    }

    private func report(_ message: String) {
        problem = message
        AccessibilityNotification.Announcement(message).post()
    }
}

private struct CalendarDaySections: View {
    let days: [CalendarAgendaDay]

    var body: some View {
        ForEach(days) { day in
            Section {
                ForEach(day.events) { CalendarEventRow(event: $0) }
            } header: {
                Text(verbatim: title(day.date))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.soft)
                    .textCase(nil)
            }
            .listRowSeparatorTint(AppTheme.line)
        }
    }

    private func title(_ date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
}

private struct CalendarEventRow: View {
    let event: CalendarEvent

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
            Text(verbatim: event.summary).font(.headline)
            Text(verbatim: time)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AppTheme.soft)
            if let location = event.location {
                Text(verbatim: location)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.soft)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, AppTheme.Spacing.tight)
        .accessibilityElement(children: .combine)
    }

    private var time: String {
        let calendar = Calendar.autoupdatingCurrent
        let (start, end) = (event.startDate, event.endDate)
        if CalendarAgenda.isAllDay(event, calendar: calendar) {
            // The stored end is the midnight after the last day.
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? end
            if calendar.isDate(last, inSameDayAs: start) { return String(localized: "All day") }
            let from = start.formatted(date: .abbreviated, time: .omitted)
            let until = last.formatted(date: .abbreviated, time: .omitted)
            return String(localized: "All day, \(from) to \(until)")
        }
        guard end > start else { return start.formatted(date: .omitted, time: .shortened) }
        return (start..<end).formatted(date: calendar.isDate(start, inSameDayAs: end) ? .omitted : .abbreviated, time: .shortened)
    }
}

/// Where the subscription link is entered, changed and removed.
private struct CalendarLinkEditor: View {
    let isPushed: Bool
    let storedLink: String
    let isRefreshing: Bool
    let problem: String?
    let save: (String) -> Bool
    let remove: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        FlowPage(showsActions: !isFocused) {
            Text("Paste the calendar link of your timetable, for example from ASIMUT.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Calendar link", text: $text, axis: .vertical)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)
                .outlinedField()
                .accessibilityLabel("Calendar link")
                .onChange(of: text) { _, value in
                    // A field with several lines takes Return as text; here it means done.
                    guard value.contains("\n") else { return }
                    text = value.replacingOccurrences(of: "\n", with: "")
                    isFocused = false
                }
            if let problem {
                Notice(.problem, title: problem)
            }
        } actions: {
            Button("Save link") { if save(text) { leave() } }
                .buttonStyle(.primaryAction)
                .disabled(isRefreshing || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if !storedLink.isEmpty {
                Button("Remove calendar") { if remove() { leave() } }
                    .buttonStyle(.destructiveAction)
                    .disabled(isRefreshing)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isFocused = false }
            }
        }
        .onAppear { if text.isEmpty { text = storedLink } }
    }

    /// Goes back to the list when the editor was pushed; as the first screen it stays.
    private func leave() {
        isFocused = false
        // Dismissing the first screen would close the sheet.
        if isPushed { dismiss() }
    }
}
