import SwiftData
import SwiftUI

// The practice journal of one course: every entry, newest first, with where it stands.

struct EntryListView: View {
    let courseId: String
    @Query private var entries: [LocalPracticeEntry]
    @Query private var queueItems: [SyncQueueItem]
    @EnvironmentObject private var authManager: AuthManager
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @EnvironmentObject private var syncManager: SyncManager
    @Environment(\.capturePresentation) private var capturePresentation
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.refreshCourses) private var refreshCourses
    @State private var showNewEntry = false
    @State private var showsSyncQueue = false
    @State private var journalDays: [JournalDay] = []

    init(courseId: String) {
        self.courseId = courseId
        _entries = Query(
            filter: #Predicate { $0.courseId == courseId && $0.deletedAt == nil },
            sort: \LocalPracticeEntry.practiceDate,
            order: .reverse
        )
    }

    var body: some View {
        let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let submissions = submissions
        let failedIDs = failedEntryIDs(submissions: submissions)
        List {
            if !failedIDs.isEmpty {
                Notice(
                    .problem, title: Self.attentionTitle(failedIDs.count),
                    message: String(localized: "What was not sent is saved on this device.")
                ) {
                    Button("Try again", action: syncManager.retryFailedItems).buttonStyle(.secondaryCompact)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(AppTheme.paper)
            }
            ForEach(journalDays) { day in
                Section {
                    ForEach(day.entryIDs, id: \.self) { entryID in
                        if let entry = entriesByID[entryID] {
                            JournalRow(entry: entry, status: status(of: entry, submissions: submissions, failedIDs: failedIDs))
                        }
                    }
                } header: {
                    Text(verbatim: day.label)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.soft)
                        .textCase(nil)
                }
                .listRowBackground(AppTheme.paper)
                .listRowSeparatorTint(AppTheme.line)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AppTheme.paper)
        .refreshable { await refreshCourses() }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .navigationDestination(for: String.self) { entryId in
            if let entry = entries.first(where: { $0.id == entryId }) {
                EntryDetailView(entry: entry)
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No entries yet", systemImage: "music.note.list",
                    description: Text("Record a passage, write down what you noticed and submit it to your course."))
            }
        }
        .sheet(isPresented: $showNewEntry) { NewEntryView(courseId: courseId) }
        .sheet(isPresented: $showsSyncQueue) { SyncQueueView() }
        .onChange(of: journalIndex, initial: true) { _, index in
            journalDays = JournalSectionPlanner.makeDays(from: index)
        }
        .onChange(of: failedIDs.count) { previous, count in
            if count > previous { AccessibilityNotification.Announcement(Self.attentionTitle(count)).post() }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            // With a sidebar next to the journal, the bar already stands there.
            if horizontalSizeClass == .compact, !capturePresentation {
                TransferStatusBar(
                    isOnline: networkMonitor.isOnline,
                    pendingCount: syncManager.pendingQueueCount,
                    failedCount: syncManager.failedQueueCount,
                    openQueue: { showsSyncQueue = true }
                )
            }
            SectionRule()
            Button("New entry") { showNewEntry = true }
                .buttonStyle(.primaryAction)
                .frame(maxWidth: AppTheme.readingWidth)
                .padding(.horizontal, 20)
                .padding(.vertical, AppTheme.Spacing.medium)
        }
        .frame(maxWidth: .infinity)
        .background(AppTheme.paper)
    }

    private static func attentionTitle(_ count: Int) -> String {
        String(localized: "\(count) entries not sent")
    }

    private var submissions: [String: DeliveryProgress] {
        guard let ownerID = authManager.session?.userId else { return [:] }
        return OutboxSummary.submissions(in: queueItems, ownerId: ownerID)
    }

    /// A submission, a recording or a change that failed all need the student.
    private func failedEntryIDs(submissions: [String: DeliveryProgress]) -> Set<String> {
        let ownerID = authManager.session?.userId
        var failed = Set(submissions.filter { $0.value == .failed }.keys)
        failed.formUnion(queueItems.filter { $0.ownerId == ownerID && $0.queueStatus == .failed }.compactMap(\.entryID))
        failed.formUnion(entries.filter { $0.artifacts.contains { $0.syncPhase == .failed } }.map(\.id))
        return failed.intersection(entries.map(\.id))
    }

    private func status(
        of entry: LocalPracticeEntry, submissions: [String: DeliveryProgress], failedIDs: Set<String>
    ) -> LifecycleStatus {
        if failedIDs.contains(entry.id) { return .failed }
        return entry.status.studentLifecycle(
            isRemoteBacked: entry.remoteUpdatedAt != nil, submission: submissions[entry.id])
    }

    private var journalIndex: [JournalEntryIndex] {
        let calendar = Calendar.autoupdatingCurrent
        return entries.map {
            JournalEntryIndex(id: $0.id, day: calendar.startOfDay(for: $0.practiceDate))
        }
    }
}

struct JournalEntryIndex: Equatable {
    let id: String
    let day: Date
}

struct JournalDay: Identifiable, Equatable {
    let date: Date
    let entryIDs: [String]
    var id: Date { date }

    var label: String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        return date.formatted(.dateTime.day().month(.wide).year())
    }
}

enum JournalSectionPlanner {
    static func makeDays(from index: [JournalEntryIndex]) -> [JournalDay] {
        Dictionary(grouping: index, by: \.day)
            .map { day, entries in
                JournalDay(date: day, entryIDs: entries.map(\.id))
            }
            .sorted { $0.date > $1.date }
    }
}
