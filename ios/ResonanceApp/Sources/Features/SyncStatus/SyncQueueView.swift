import SwiftData
import SwiftUI

// What has not reached the server yet, and what can be done about it.

struct SyncQueueView: View {
    /// Values only, because the dialog outlives the item it discards.
    private struct DiscardRequest {
        let itemID: String
        let message: String
    }

    @EnvironmentObject private var syncManager: SyncManager
    @EnvironmentObject private var authManager: AuthManager
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @Environment(\.apiClient) private var apiClient
    @Environment(\.capturePresentation) private var capturePresentation
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SyncQueueItem.createdAt, order: .reverse) private var queueItems: [SyncQueueItem]
    @Environment(\.modelContext) private var modelContext
    @Query private var entries: [LocalPracticeEntry]
    @Query private var courses: [LocalCourse]
    /// Goals of entries that are only on the server, by entry ID.
    @State private var serverGoals: [String: String] = [:]
    @State private var isSending = false
    @State private var hasSent = false
    @State private var discarding: DiscardRequest?
    /// The entry to delete, by ID.
    @State private var deleting: String?
    @State private var problem: String?

    /// Capture builds show a fixed queue that belongs to no session.
    private var items: [SyncQueueItem] {
        guard !capturePresentation else { return queueItems }
        return queueItems.filter { $0.ownerId == authManager.session?.userId }
    }

    var body: some View {
        NavigationStack {
            content
                .background(AppTheme.paper)
                .foregroundStyle(AppTheme.ink)
                .navigationTitle("Transfer status")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !items.isEmpty { sendBar }
                }
                .task(id: items.map(\.id)) { await loadServerGoals() }
                .onChange(of: items.isEmpty) { _, isEmpty in
                    if isEmpty, hasSent { announce(String(localized: "Everything has arrived.")) }
                }
                .confirmationDialog(
                    "Discard this change?",
                    isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                    titleVisibility: .visible, presenting: discarding
                ) { request in
                    Button("Discard change", role: .destructive) { discard(request.itemID) }
                    Button("Cancel", role: .cancel) {}
                } message: { request in
                    Text(verbatim: request.message)
                }
                .confirmationDialog(
                    "Delete this entry?",
                    isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                    titleVisibility: .visible, presenting: deleting
                ) { entryID in
                    Button("Delete entry", role: .destructive) { deleteEntry(entryID) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("The entry and its recordings are deleted from this device. This cannot be undone.")
                }
        }
        .tint(AppTheme.ink)
    }

    @ViewBuilder private var content: some View {
        if items.isEmpty {
            ContentUnavailableView(
                hasSent ? "Everything has arrived" : "Nothing is waiting",
                systemImage: "checkmark.circle",
                description: Text("Changes that have not reached the server appear here."))
        } else {
            List {
                if !networkMonitor.isOnline {
                    Notice(
                        .waiting, title: String(localized: "You are offline"),
                        message: String(localized: "Everything is saved on this device and sent when you are connected.")
                    )
                }
                if let problem { Notice(.problem, title: problem) }
                ForEach(items) { item in
                    row(item)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ item: SyncQueueItem) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                Text(verbatim: name(of: item)).font(.headline)
                Text(verbatim: kind(of: item)).font(.subheadline).foregroundStyle(AppTheme.soft)
                StatusLabel(status: status(of: item))
            }
            .accessibilityElement(children: .combine)
            if item.queueStatus == .failed {
                Text(verbatim: SyncErrorText.message(for: item.lastError, task: item.taskType))
                    .font(.subheadline)
                // The same version would be refused again and again.
                if item.lastError != SyncErrorCode.versionConflict {
                    Button("Try again", action: syncManager.retryFailedItems)
                        .buttonStyle(.secondaryAction)
                }
                if let entry = entryOfLeftCourse(item) {
                    FootNote("You are no longer in the course of this entry, so it cannot be sent.")
                    Button("Delete entry", role: .destructive) { deleting = entry.id }
                        .buttonStyle(.destructiveAction)
                } else if item.canBeDiscarded {
                    Button("Discard change", role: .destructive) {
                        discarding = DiscardRequest(
                            itemID: item.id,
                            message: String(localized: "\(name(of: item)). \(consequence(of: item))"))
                    }
                    .buttonStyle(.destructiveAction)
                } else if let hint = hint(for: item) {
                    FootNote(hint)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, AppTheme.Spacing.small)
        .listRowBackground(Color.clear)
    }

    private var sendBar: some View {
        VStack(spacing: AppTheme.Spacing.small) {
            SectionRule()
            if isSending {
                ProgressView("Sending")
            }
            Button("Send now", action: sendNow)
                .buttonStyle(.primaryAction)
                .disabled(isSending || !items.contains { $0.queueStatus != .failed })
                .padding(.horizontal, AppTheme.Spacing.standard)
                .padding(.bottom, AppTheme.Spacing.medium)
        }
        .background(AppTheme.paper)
    }

    // MARK: - Actions

    private func sendNow() {
        guard !capturePresentation else { return }
        guard networkMonitor.isOnline else {
            announce(String(localized: "You are offline. Everything is saved on this device."))
            return
        }
        isSending = true
        hasSent = true
        Task {
            await syncManager.processQueue()
            isSending = false
        }
    }

    private func discard(_ itemID: String) {
        guard !capturePresentation, let item = items.first(where: { $0.id == itemID }) else { return }
        // An empty list now means that something was thrown away, not that it arrived.
        hasSent = false
        problem = nil
        Task {
            do { try await syncManager.discardFailedItem(item) } catch {
                let message = ErrorText.message(for: error)
                problem = message
                announce(message)
            }
        }
    }

    private func deleteEntry(_ entryID: String) {
        guard !capturePresentation, let entry = entries.first(where: { $0.id == entryID }) else { return }
        hasSent = false
        problem = nil
        Task {
            do { try await syncManager.deleteEntry(entry, modelContext: modelContext) } catch {
                let message = ErrorText.message(for: error)
                problem = message
                announce(message)
            }
        }
    }

    private func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }

    // MARK: - Naming

    private func payload(of item: SyncQueueItem) -> OutboxPayload? {
        guard let type = item.taskType else { return nil }
        return try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: type).envelope.payload
    }

    /// The entry or recording a change is about.
    private func subjectID(of item: SyncQueueItem) -> String? {
        let payload = payload(of: item)
        return payload?.targetID ?? payload?.entryID ?? payload?.artifactID
    }

    private func localEntry(for id: String) -> LocalPracticeEntry? {
        entries.first { entry in entry.id == id || entry.artifacts.contains { $0.id == id } }
    }

    /// Entries open from their course, so one whose course is gone can only be given up here.
    private func entryOfLeftCourse(_ item: SyncQueueItem) -> LocalPracticeEntry? {
        guard !capturePresentation, let entry = subjectID(of: item).flatMap(localEntry(for:)),
              !courses.contains(where: { $0.id == entry.courseId }) else { return nil }
        return entry
    }

    private func name(of item: SyncQueueItem) -> String {
        guard let id = subjectID(of: item) else { return String(localized: "An entry") }
        return localEntry(for: id)?.goalText ?? ReviewEntryNames.name(for: id) ?? serverGoals[id]
            ?? String(localized: "An entry")
    }

    /// A teacher's device holds no entries, so after a restart the goal comes from the server.
    private func loadServerGoals() async {
        guard !capturePresentation, networkMonitor.isOnline else { return }
        let unnamed = items.compactMap(subjectID).filter {
            localEntry(for: $0) == nil && ReviewEntryNames.name(for: $0) == nil && serverGoals[$0] == nil
        }
        for id in Set(unnamed) {
            let entry = try? await authManager.withAccessToken { [apiClient] token in
                try await apiClient.fetchEntry(accessToken: token, entryId: id)
            }
            if let entry { serverGoals[id] = entry.goalText }
        }
    }

    private func kind(of item: SyncQueueItem) -> String {
        switch item.taskType {
        case .createEntry: String(localized: "New entry")
        case .updateEntry: String(localized: "Changes to the entry")
        case .submitEntry: String(localized: "Submission")
        case .deleteEntry: String(localized: "Deletion")
        case .postFeedback: String(localized: "Feedback")
        case .syncArtifact: String(localized: "Recording")
        case .syncCaptureProfile: String(localized: "Camera view")
        case .syncCaptureMarkers: String(localized: "Marks in the recording")
        case .discardArtifact: String(localized: "Removal of a recording")
        case .withdrawVideo: String(localized: "Withdrawal of a video")
        case nil: String(localized: "Change")
        }
    }

    private func consequence(of item: SyncQueueItem) -> String {
        switch item.taskType {
        case .postFeedback: String(localized: "The feedback you wrote is deleted and does not reach the student.")
        case .deleteEntry: String(localized: "The entry is not deleted on the server.")
        case .updateEntry: String(localized: "Your changes are lost, and the entry goes back to the version on the server.")
        case .submitEntry: String(localized: "The entry is not submitted and becomes a draft again.")
        case .discardArtifact: String(localized: "The recording stays on the server and may appear again.")
        case .withdrawVideo: String(localized: "Your teachers can still see the video.")
        default: String(localized: "It is not sent. What is on this device stays here.")
        }
    }

    /// Where work is solved that cannot simply be dropped here.
    private func hint(for item: SyncQueueItem) -> LocalizedStringKey? {
        switch item.taskType {
        case .createEntry: "To give this entry up, open it and delete it."
        case .syncArtifact, .syncCaptureMarkers: "To give this recording up, remove it in the entry."
        default: nil
        }
    }

    private func status(of item: SyncQueueItem) -> LifecycleStatus {
        switch item.queueStatus {
        case .pending: .queued
        case .processing: .processing
        case .failed: .failed
        }
    }
}
