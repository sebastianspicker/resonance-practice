import SwiftData
import SwiftUI

// A teacher's submissions of one course: a list with a pushed detail, or three panes side by side.

enum TeacherQueuePresentation: Equatable {
    case list
    case workspace
}

struct TeacherQueueView: View {
    let courseId: String
    let presentation: TeacherQueuePresentation
    let initialSelectedEntryID: String?
    let initialFeedback: FeedbackPrefill?
    let selectsInitialSubmission: Bool
    /// False for the fixed local list of capture builds, which never reaches a server.
    private let isLive: Bool
    private let presetQueued: Set<String>

    @Environment(\.apiClient) private var apiClient
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var authManager: AuthManager
    @EnvironmentObject private var syncManager: SyncManager
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @Query private var queueItems: [SyncQueueItem]
    @Query private var writtenFeedback: [LocalFeedback]
    @Query private var feedbackDrafts: [LocalFeedbackDraft]
    @StateObject private var model: ReviewQueueModel
    @State private var status: ReviewQueueStatus

    init(
        courseId: String,
        reviewStatus: ReviewQueueStatus = .submitted,
        presetQueue: [ReviewQueueEntry]? = nil,
        initiallyQueuedFeedback: Set<String> = [],
        presentation: TeacherQueuePresentation = .list,
        initialSelectedEntryID: String? = nil,
        initialFeedback: FeedbackPrefill? = nil,
        selectsInitialSubmission: Bool = true
    ) {
        self.courseId = courseId
        self.presentation = presentation
        self.initialSelectedEntryID = initialSelectedEntryID
        self.initialFeedback = initialFeedback
        self.selectsInitialSubmission = selectsInitialSubmission
        isLive = presetQueue == nil
        presetQueued = initiallyQueuedFeedback
        _model = StateObject(wrappedValue: ReviewQueueModel(fixedEntries: presetQueue))
        _status = State(initialValue: reviewStatus)
    }

    var body: some View {
        content
            .background(AppTheme.paper)
            .task(id: ReviewQueueModel.Scope(courseID: courseId, status: status)) {
                model.show(.init(courseID: courseId, status: status))
                await refresh()
            }
            // Sent feedback moves an entry to the other tab.
            .onChange(of: syncManager.lastSyncedAt) { Task { await refresh() } }
            .onChange(of: networkMonitor.isOnline) { _, isOnline in
                guard isOnline, model.phase != .loaded else { return }
                Task { await refresh() }
            }
            .onChange(of: outbox.deletions) { previous, current in
                removeDeleted(previous: previous, current: current)
                if current.contains(where: { $0.value == .failed && previous[$0.key] != .failed }) {
                    AccessibilityNotification.Announcement(String(localized: "A submission was not deleted.")).post()
                }
            }
            .onChange(of: outbox.feedback) { previous, current in
                if current.contains(where: { $0.value == .failed && previous[$0.key] != .failed }) {
                    AccessibilityNotification.Announcement(String(localized: "Feedback was not sent.")).post()
                }
            }
    }

    @ViewBuilder private var content: some View {
        if presentation == .workspace {
            HStack(spacing: 0) {
                listPane.frame(width: 320)
                PaneDivider()
                destination(layout: .columns)
            }
        } else {
            listPane
                .navigationDestination(
                    isPresented: Binding(
                        get: { model.selection != nil },
                        set: { if !$0 { model.selection = nil } }
                    )
                ) {
                    destination(layout: .stacked)
                }
        }
    }

    private func destination(layout: ReviewDetailView.Layout) -> ReviewDestination {
        ReviewDestination(
            model: model, layout: layout, presetQueued: presetQueued, prefill: initialFeedback, isLive: isLive
        )
    }

    private var listPane: some View {
        ReviewQueueList(
            model: model,
            status: $status,
            outbox: outbox,
            highlightsSelection: presentation == .workspace,
            refresh: refresh,
            loadMore: { await model.loadMore(using: fetch) }
        )
    }

    private var ownerId: String { authManager.session?.userId ?? "" }

    private var outbox: ReviewOutbox {
        ReviewOutbox.current(
            items: queueItems, written: writtenFeedback, ownerId: ownerId, queued: presetQueued,
            drafts: Set(feedbackDrafts.filter { $0.ownerId == ownerId }.map(\.entryId))
        )
    }

    private var fetch: ReviewQueueModel.Fetch {
        { [apiClient, authManager] scope, cursor in
            try await authManager.withAccessToken { token in
                try await apiClient.fetchReviewQueue(
                    accessToken: token, courseId: scope.courseID, status: scope.status, limit: 50, cursor: cursor
                )
            }
        }
    }

    private func refresh() async {
        await model.refresh(using: fetch)
        // Here, so that a load which replaced an earlier one still fills the workspace.
        selectInitialEntry()
    }

    /// The workspace never starts with two empty panes.
    private func selectInitialEntry() {
        guard selectsInitialSubmission, presentation == .workspace, model.selection == nil else { return }
        model.selection = model.entries.first { $0.id == initialSelectedEntryID } ?? model.entries.first
    }

    /// A waiting deletion only disappears from the queue once the server has confirmed it. A failed one
    /// can also be dropped by hand, and then the submission stays.
    private func removeDeleted(previous: [String: DeliveryProgress], current: [String: DeliveryProgress]) {
        let confirmed = Set(previous.filter { $0.value == .waiting && current[$0.key] == nil }.keys)
        guard !confirmed.isEmpty else { return }
        model.remove(confirmed)
        let drafts = FeedbackDraftStore(modelContext: modelContext, ownerId: ownerId)
        confirmed.forEach { try? drafts.discard(entryId: $0) }
        AccessibilityNotification.Announcement(String(localized: "The submission was deleted.")).post()
    }
}

/// Observes the selection itself, because a pushed destination does not follow its presenter reliably.
private struct ReviewDestination: View {
    @ObservedObject var model: ReviewQueueModel
    let layout: ReviewDetailView.Layout
    let presetQueued: Set<String>
    let prefill: FeedbackPrefill?
    let isLive: Bool

    var body: some View {
        if let selection = model.selection {
            ReviewDetailView(
                entry: selection, layout: layout, model: model, presetQueued: presetQueued, prefill: prefill,
                isLive: isLive
            )
            .id(selection.id)
        } else if layout == .columns {
            ContentUnavailableView("Select a submission", systemImage: "music.note.list")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
