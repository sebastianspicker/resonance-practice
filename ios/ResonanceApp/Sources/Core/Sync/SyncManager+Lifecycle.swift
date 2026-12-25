import Foundation
import SwiftData
import UIKit

// Drives owner-scoped queue lifecycle, background execution, and ready-work retrieval.

@MainActor
extension SyncManager {
    /// Queues durable work and starts a sync pass. Returns false when nothing was queued.
    ///
    /// Work belongs to the owner of the local data. It is queued even if the session has just ended, for
    /// example while recording, and waits until the same person signs in again.
    @discardableResult
    func enqueue(type: SyncTaskType, payload: OutboxPayload) -> Bool {
        guard let ownerId = localDataOwner() else {
            Self.logger.error("Refusing to enqueue sync work without a verified local owner")
            updateQueueMetrics()
            return false
        }
        let queued = store.enqueue(type: type, payload: payload, ownerId: ownerId)
        updateQueueMetrics()
        if queued { scheduleProcessing() }
        return queued
    }

    /// The owner of the local data, unless someone else is signed in.
    private func localDataOwner() -> String? {
        guard let owner = try? verifiedOwner(), !owner.isEmpty else { return nil }
        guard let session = authManager.session else { return owner }
        return session.userId == owner ? owner : nil
    }

    /// Restores missing queue items and starts sending. Call it once the profile is ready to use.
    func resumeAfterActivation() {
        guard startsAutomatically, let ownerId = authorizedOwner() else { return }
        store.repairMissingWork(ownerId: ownerId)
        updateQueueMetrics()
        scheduleProcessing()
    }

    /// Starts one pass soon. Triggers that arrive together share it, and a trigger that is due earlier
    /// replaces a later one.
    func scheduleProcessing(after delay: Duration? = nil) {
        guard startsAutomatically else { return }
        scheduledPass?.cancel()
        let delay = delay ?? triggerDelay
        scheduledPass = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.processQueue()
        }
    }

    func observeConnectivity() {
        connectivitySubscription = networkMonitor.$isOnline
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in self?.scheduleProcessing() }
    }

    /// Wakes up when the next postponed item is due.
    private func scheduleNextDuePass() {
        guard networkMonitor.isOnline, let ownerId = authorizedOwner(),
              let due = store.nextDueDate(ownerId: ownerId) else { return }
        let start = max(due, pausedUntil ?? due)
        scheduleProcessing(after: max(.seconds(start.timeIntervalSinceNow), triggerDelay))
    }

    func retryFailedItems() {
        guard let ownerId = authorizedOwner() else {
            updateQueueMetrics()
            return
        }
        store.resetAllFailed(ownerId: ownerId)
        updateQueueMetrics()
        scheduleProcessing()
    }

    /// Takes a submission back while it waits or after it failed. False once the server may have it.
    func withdrawSubmission(entryID: String) -> Bool {
        guard let ownerId = localDataOwner(), let items = try? store.items(ownerId: ownerId) else { return false }
        let submissions = items.filter {
            $0.taskType == .submitEntry && store.decodedPayload(for: $0)?.entryID == entryID
        }
        guard submissions.allSatisfy({ $0.queueStatus != .processing && $0.sentCommandJSON == nil }) else {
            return false
        }
        submissions.forEach(store.delete)
        if let entry = try? store.fetchEntry(id: entryID), entry.kind == .teachingLesson {
            store.withdrawLessonWork(of: entry, items: items)
        }
        store.save()
        updateQueueMetrics()
        return true
    }

    /// Gives up on one failed change. An edited entry goes back to the server's copy, because its text
    /// would otherwise differ from what the teachers read. That needs a connection.
    func discardFailedItem(_ item: SyncQueueItem) async throws {
        guard item.canBeDiscarded, item.ownerId == localDataOwner() else { return }
        if item.taskType == .updateEntry, let entryID = item.entryID, let entry = try? store.fetchEntry(id: entryID) {
            try await reloadServerCopy(of: entry)
        } else if item.taskType == .submitEntry, let entryID = item.entryID,
                  let entry = try? store.fetchEntry(id: entryID) {
            try await discardSubmission(item, of: entry)
        } else {
            store.discard(item)
            updateQueueMetrics()
        }
    }

    /// The answer to a submission may have been lost, so the server says whether it has it.
    private func discardSubmission(_ item: SyncQueueItem, of entry: LocalPracticeEntry) async throws {
        if item.sentCommandJSON != nil {
            let entryID = entry.id
            let response = try await authManager.withAccessToken { [apiClient] token in
                try await apiClient.fetchEntry(accessToken: token, entryId: entryID)
            }
            guard item.modelContext != nil, item.queueStatus == .failed else { return }
            guard response.status == EntryStatus.draft.rawValue else { return try await reloadServerCopy(of: entry) }
            item.sentCommandJSON = nil
        }
        _ = withdrawSubmission(entryID: entry.id)
    }

    func hasFailedChange(of entry: LocalPracticeEntry) -> Bool { store.hasFailedChange(entryID: entry.id) }

    /// Sends a recording again, also when its earlier transfer is no longer queued.
    func retryRecording(_ artifact: LocalArtifact) {
        let isQueued = (try? store.items(ownerId: localDataOwner() ?? ""))?.contains { $0.artifactID == artifact.id }
        if isQueued != true {
            artifact.uploadState = .pending
            artifact.syncPhase = .queued
            enqueue(type: .syncArtifact, payload: .artifact(.init(artifactId: artifact.id, baseVersion: nil)))
        }
        retryFailedItems()
    }

    /// Deletes an entry of the signed-in student here and on the server. A running upload is stopped
    /// first, because its late answer would write to deleted records.
    func deleteEntry(
        _ entry: LocalPracticeEntry, modelContext: ModelContext, additionalOwnedMediaPaths: [String] = []
    ) async throws {
        if isProcessingQueue { await cancelAndWaitForProcessing() }
        _ = try EntryDeletionCoordinator.delete(
            entry: entry, modelContext: modelContext, ownerId: localDataOwner(),
            additionalOwnedMediaPaths: additionalOwnedMediaPaths
        )
        updateQueueMetrics()
        scheduleProcessing()
    }

    /// Deletes submitted or reviewed work of a student. Only teachers of the course may, and the server
    /// checks it again. There is no local copy, so the queue item is all that remains here.
    @discardableResult
    func deleteSubmission(entryID: String, version: Int) -> Bool {
        // A failed earlier request names an older version.
        keepSubmission(entryID: entryID)
        return enqueue(type: .deleteEntry, payload: .deletion(.init(entryId: entryID, baseVersion: version)))
    }

    /// Drops a deletion that failed. The submission stays on the server.
    func keepSubmission(entryID: String) {
        guard let items = try? store.items(ownerId: localDataOwner() ?? "") else { return }
        for item in items where item.taskType == .deleteEntry && item.queueStatus == .failed && item.entryID == entryID {
            store.discard(item)
        }
        updateQueueMetrics()
    }

    /// Removes a recording from a draft, or withdraws a video from a submission. The server is told as
    /// well: teachers must not see the video any more, and an unfinished upload would block a submission.
    func discardRecording(_ artifact: LocalArtifact, from entry: LocalPracticeEntry, modelContext: ModelContext) async throws {
        if !store.discardWork(forArtifactID: artifact.id) {
            await cancelAndWaitForProcessing()
            _ = store.discardWork(forArtifactID: artifact.id)
        }
        let artifactID = artifact.id
        let path = artifact.localPath
        entry.captureMarkers.filter { $0.artifactId == artifactID }.forEach(modelContext.delete)
        entry.captureMarkers.removeAll { $0.artifactId == artifactID }
        entry.artifacts.removeAll { $0.id == artifactID }
        modelContext.delete(artifact)
        try modelContext.save()
        if !path.isEmpty { FileStore.deleteFileIfExists(atPath: path) }
        if entry.serverVersion != nil {
            let type: SyncTaskType = entry.status == .draft ? .discardArtifact : .withdrawVideo
            enqueue(type: type, payload: .discard(.init(entryId: entry.id, artifactId: artifactID)))
        }
        updateQueueMetrics()
        scheduleProcessing()
    }

    /// Invalidates any in-flight response before a profile/account transition.
    /// The next response check will leave the old account's local data untouched.
    /// Advances the generation so responses started for an old profile cannot mutate current data.
    func invalidateProcessing() {
        scheduledPass?.cancel()
        activeProcessingTask?.cancel()
        processingGeneration &+= 1
        store.resetStuckProcessing()
    }

    /// Cancels and joins in-flight work before destructive local-data changes.
    /// `TaskExecutor` cooperatively checks this cancellation around every
    /// artifact-session await, preventing a late response from recreating data.
    func cancelAndWaitForProcessing() async {
        invalidateProcessing()
        let task = activeProcessingTask
        task?.cancel()
        await task?.value
        store.resetStuckProcessing()
    }

    /// Serializes queue passes while recording a requested follow-up pass instead of overlapping work.
    func processQueue() async {
        if isProcessingQueue {
            needsAnotherQueuePass = true
            return
        }

        isProcessingQueue = true
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self.runQueuePasses()
        }
        activeProcessingTask = task
        await task.value
        activeProcessingTask = nil
        if !task.isCancelled { scheduleNextDuePass() }
    }

    private func runQueuePasses() async {
        defer {
            isProcessingQueue = false
            needsAnotherQueuePass = false
        }
        repeat {
            guard !Task.isCancelled else { return }
            needsAnotherQueuePass = false
            await processQueuePass()
        } while needsAnotherQueuePass
    }

    private func processQueuePass() async {
        // Skip processing when the device has no network connectivity.
        // Items remain in the queue and will be processed on the next attempt.
        guard networkMonitor.isOnline else {
            Self.logger.info("Skipping sync queue processing: device is offline")
            return
        }

        guard let ownerId = authorizedOwner() else {
            updateQueueMetrics()
            return
        }
        let currentProcessingGeneration = processingGeneration
        let backgroundTaskGeneration = UUID()
        self.backgroundTaskGeneration = backgroundTaskGeneration
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ResonanceSync") { [weak self] in
            // Use DispatchQueue.main.async rather than Task { @MainActor } so
            // expiration does not queue behind the active sync operation.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.backgroundTaskGeneration == backgroundTaskGeneration else {
                    return
                }
                self.store.resetStuckProcessing()
                self.endBackgroundTask(generation: backgroundTaskGeneration)
            }
        }

        defer {
            endBackgroundTask(generation: backgroundTaskGeneration)
        }

        guard await passAccessToken(
            ownerId: ownerId, processingGeneration: currentProcessingGeneration) != nil else { return }
        guard let items = fetchReadyItems(ownerId: ownerId) else { return }
        await process(items: items, ownerId: ownerId, processingGeneration: currentProcessingGeneration)
        guard isProcessingCurrent(currentProcessingGeneration, ownerId: ownerId) else { return }
        finishQueuePass(items)
    }

    private func endBackgroundTask(generation: UUID) {
        guard backgroundTaskGeneration == generation else { return }
        let taskID = backgroundTaskID
        backgroundTaskID = .invalid
        backgroundTaskGeneration = nil
        if taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
        }
    }

    private func fetchReadyItems(ownerId: String) -> [SyncQueueItem]? {
        do {
            return try store.fetchReady(now: Date(), ownerId: ownerId)
        } catch {
            Self.logger.error("Failed to fetch pending sync items: \(error.localizedDescription)")
            return nil
        }
    }
}
