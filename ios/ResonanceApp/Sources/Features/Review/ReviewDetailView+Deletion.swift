import SwiftData
import SwiftUI

// Deleting a submission for everyone. Only a confirmed request reaches the queue.

extension ReviewDetailView {
    var actionsMenu: some View {
        Menu("Submission actions", systemImage: "ellipsis.circle") {
            Button("Delete submission", systemImage: "trash", role: .destructive) {
                Task { await prepareDeletion() }
            }
            .disabled(!isLive || isPreparingDeletion || outbox.deletions[entry.id] == .waiting)
        }
    }

    var deletionMessage: String {
        let date = entry.practiceDate.formatted(date: .long, time: .omitted)
        return String(localized: "\(entry.studentName), \(date): \(entry.goalText). The recording and all its feedback are deleted for everyone and cannot be recovered.")
    }

    /// The server deletes only the version that is named, so it has to be known before asking.
    private func prepareDeletion() async {
        deletionProblem = nil
        // The newest one known, from the list or from a reload after a conflict.
        if let version = [reloadedVersion, entry.version].compactMap({ $0 }).max() {
            deletionVersion = version
            return
        }
        isPreparingDeletion = true
        defer { isPreparingDeletion = false }
        if let version = await currentVersion() { deletionVersion = version }
    }

    private func currentVersion() async -> Int? {
        do {
            if let version = try await loadEntry().version { return version }
        } catch {
            // The message below covers every reason.
        }
        deletionProblem = String(localized: "The submission could not be loaded. Connect to the internet and try again.")
        return nil
    }

    func deleteSubmission(version: Int) {
        guard isLive else { return }
        guard syncManager.deleteSubmission(entryID: entry.id, version: version) else {
            deletionProblem = String(localized: "The deletion could not be saved for sending. Sign in again and retry.")
            return
        }
        AccessibilityNotification.Announcement(String(localized: "The submission is being deleted.")).post()
    }

    private var failedDeletions: [SyncQueueItem] {
        queueItems.filter { item in
            guard item.taskType == .deleteEntry, item.queueStatus == .failed,
                  item.ownerId == authManager.session?.userId,
                  let decoded = try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: .deleteEntry)
            else { return false }
            return decoded.envelope.payload.entryID == entry.id
        }
    }

    /// After a version conflict the teacher sees the current state and decides again.
    private func reload() async {
        deletionProblem = nil
        guard let version = await currentVersion() else { return }
        reloadedVersion = version
        syncManager.keepSubmission(entryID: entry.id)
        await reloadFeedback()
    }

    @ViewBuilder var deletionNotice: some View {
        if let deletionProblem {
            Notice(.problem, title: deletionProblem)
        }
        if outbox.deletions[entry.id] == .waiting {
            Notice(.waiting, title: String(localized: "Being deleted"))
        } else if let failed = failedDeletions.first {
            if failed.lastError == SyncErrorCode.versionConflict {
                Notice(
                    .problem, title: String(localized: "Not deleted"),
                    message: String(localized: "The submission changed since you loaded it. Reload it and try again.")
                ) {
                    Button("Reload") { Task { await reload() } }.buttonStyle(.secondaryCompact)
                }
            } else {
                Notice(
                    .problem, title: String(localized: "Not deleted"),
                    message: SyncErrorText.message(for: failed.lastError)
                ) {
                    ViewThatFits(in: .horizontal) {
                        HStack { retryButtons }
                        VStack(alignment: .leading) { retryButtons }
                    }
                }
            }
        }
    }

    @ViewBuilder private var retryButtons: some View {
        Button("Try again", action: syncManager.retryFailedItems).buttonStyle(.secondaryCompact)
        Button("Keep submission") { syncManager.keepSubmission(entryID: entry.id) }.buttonStyle(.secondaryCompact)
    }
}

struct DeletionConfirmation: ViewModifier {
    let view: ReviewDetailView

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete this submission?",
            isPresented: Binding(
                get: { view.deletionVersion != nil }, set: { if !$0 { view.deletionVersion = nil } }),
            titleVisibility: .visible, presenting: view.deletionVersion
        ) { version in
            Button("Delete submission", role: .destructive) { view.deleteSubmission(version: version) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(verbatim: view.deletionMessage)
        }
    }
}
