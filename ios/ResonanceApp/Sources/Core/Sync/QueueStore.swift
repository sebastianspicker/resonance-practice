import Foundation
import os
import SwiftData

// Encapsulates SwiftData queue reads, ownership filtering, retries, and cleanup mutations.

/// Owns all SwiftData read/write operations for the sync queue, local entries,
/// and local artifacts.
///
/// `SyncManager` delegates every model-context interaction here so that queue
/// access has one persistence boundary and can be tested in isolation.
@MainActor
final class QueueStore {
    static let maxReadyWindow = 50
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "resonance",
        category: "QueueStore"
    )
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        // A processing status is only valid while its owning process is alive.
        // Recover persisted work before any sync pass can select queue items.
        resetStuckProcessing()
    }

    // MARK: - Enqueueing

    /// Serializes a versioned payload and queues it behind the work that is already waiting.
    ///
    /// Asking again for work that was never sent replaces it at the end of the queue, so it runs after
    /// everything queued since. Work that was sent keeps its item: the server may know its operation ID.
    @discardableResult
    func enqueue(type: SyncTaskType, payload: OutboxPayload, ownerId: String) -> Bool {
        guard !ownerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Self.logger.error("Refusing to enqueue sync work without a verified owner")
            return false
        }
        guard payload.isCompatible(with: type) else {
            Self.logger.error("Refusing incompatible sync payload for \(type.rawValue)")
            return false
        }
        let json: String
        do {
            json = try OutboxEnvelope(taskType: type, payload: payload).encodedJSON()
        } catch {
            Self.logger.error("Failed to serialize sync payload for \(type.rawValue): \(error.localizedDescription)")
            return false
        }
        if let identity = taskIdentity(for: payload),
           let existing = existingTask(type: type, identity: identity, ownerId: ownerId) {
            if Self.keepsItsPlace.contains(type) {
                if existing.queueStatus != .processing { resetForRetry(existing) }
                save()
                return true
            }
            if existing.queueStatus != .processing, existing.sentCommandJSON == nil {
                modelContext.delete(existing)
            } else if existing.queueStatus == .failed, existing.lastError != SyncErrorCode.versionConflict {
                // It goes first. Sent after the newer change, its old version would look like a conflict.
                resetForRetry(existing)
            }
        }
        let item = SyncQueueItem(
            id: UUID().uuidString,
            type: type.rawValue,
            payloadJSON: json,
            ownerId: ownerId
        )
        modelContext.insert(item)
        save()
        return true
    }

    /// The creation must stay ahead of later changes, and an upload keeps the operation ID and base
    /// version under which the server opened its session.
    private static let keepsItsPlace: Set<SyncTaskType> = [.createEntry, .syncArtifact, .postFeedback]

    /// Puts the same intent back under a new operation ID, at its old place in the queue.
    func replace(_ item: SyncQueueItem, with payload: OutboxPayload) throws {
        guard let taskType = item.taskType else { return }
        let successor = SyncQueueItem(
            id: UUID().uuidString,
            type: item.type,
            payloadJSON: try OutboxEnvelope(taskType: taskType, payload: payload).encodedJSON(),
            ownerId: item.ownerId
        )
        successor.createdAt = item.createdAt
        modelContext.delete(item)
        modelContext.insert(successor)
    }

    /// Queues what a crash or a lost session left without a queue item: drafts the server has never
    /// seen and practice recordings that were not uploaded. Lesson videos wait for submission by design.
    func repairMissingWork(ownerId: String) {
        let draft = EntryStatus.draft.rawValue
        let descriptor = FetchDescriptor<LocalPracticeEntry>(
            predicate: #Predicate { $0.studentId == ownerId && $0.statusRaw == draft }
        )
        guard let drafts = try? modelContext.fetch(descriptor), let items = try? items(ownerId: ownerId) else {
            Self.logger.error("Could not check the queue for missing work")
            return
        }
        let queued = Set(items.compactMap { item in
            decodedPayload(for: item).flatMap(taskIdentity).map { "\(item.type) \($0)" }
        })
        for entry in drafts {
            if entry.serverVersion == nil, !queued.contains("\(SyncTaskType.createEntry.rawValue) \(entry.id)") {
                enqueue(type: .createEntry, payload: .entry(.init(entryId: entry.id)), ownerId: ownerId)
            }
            guard entry.kind == .practice else { continue }
            for artifact in entry.artifacts where artifact.isOnlyOnThisDevice && artifact.uploadState != .failed
                && !queued.contains("\(SyncTaskType.syncArtifact.rawValue) \(artifact.id)") {
                enqueue(
                    type: .syncArtifact,
                    payload: .artifact(.init(artifactId: artifact.id, baseVersion: nil)),
                    ownerId: ownerId
                )
            }
        }
    }

    // MARK: - Fetching

    /// When the next waiting item is due, so that the sync manager can wake up for it. Later work of an
    /// entry waits for its first item, so only that one counts.
    func nextDueDate(ownerId: String) -> Date? {
        let pendingValue = SyncStatus.pending.rawValue
        let descriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate { $0.ownerId == ownerId && $0.status == pendingValue },
            sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]
        )
        guard let pending = try? modelContext.fetch(descriptor) else { return nil }
        var entities: Set<String> = []
        let first = pending.filter { item in
            guard let entity = decodedPayload(for: item).flatMap({ try? entityID(for: $0) }) else { return true }
            return entities.insert(entity).inserted
        }
        return first.map { $0.nextAttemptAt ?? .distantPast }.min()
    }

    /// Whether a change to the text, the marks, the recordings or the entry itself was given up for now.
    func hasFailedChange(entryID: String) -> Bool {
        let failedValue = SyncStatus.failed.rawValue
        let descriptor = FetchDescriptor<SyncQueueItem>(predicate: #Predicate { $0.status == failedValue })
        let changes: Set<SyncTaskType> = [
            .createEntry, .updateEntry, .syncCaptureProfile, .syncCaptureMarkers, .discardArtifact,
        ]
        return (try? modelContext.fetch(descriptor))?.contains { item in
            item.taskType.map(changes.contains) == true && decodedPayload(for: item)?.entryID == entryID
        } ?? false
    }

    /// A lesson video leaves the device only with its submission. An upload the server may already know
    /// goes on. One without a base version was not requested yet, even if its file is being read.
    func withdrawLessonWork(of entry: LocalPracticeEntry, items: [SyncQueueItem]) {
        let artifactIDs = Set(entry.artifacts.map(\.id))
        for item in items {
            switch decodedPayload(for: item) {
            case let .artifact(upload)? where artifactIDs.contains(upload.artifactId) && upload.baseVersion == nil:
                resetArtifactStateForRetryIfNeeded(item: item)
                modelContext.delete(item)
            case let .entry(change)? where change.entryId == entry.id && item.taskType == .syncCaptureMarkers
                && item.queueStatus != .processing && item.sentCommandJSON == nil:
                modelContext.delete(item)
            default:
                break
            }
        }
    }

    func items(ownerId: String) throws -> [SyncQueueItem] {
        try modelContext.fetch(FetchDescriptor<SyncQueueItem>(predicate: #Predicate { $0.ownerId == ownerId }))
    }

    /// Entries whose change was refused because the server has a newer copy.
    func conflictedEntryIDs(ownerId: String?) -> Set<String> {
        guard let ownerId, let items = try? items(ownerId: ownerId) else { return [] }
        return Set(items.compactMap { item in
            guard item.queueStatus == .failed, item.lastError == SyncErrorCode.versionConflict else { return nil }
            return decodedPayload(for: item)?.entryID
        })
    }

    /// Return all pending items whose `nextAttemptAt` is in the past (or unset),
    /// sorted oldest-first (FIFO).
    func fetchReady(now: Date, ownerId: String, limit: Int = maxReadyWindow) throws -> [SyncQueueItem] {
        guard !ownerId.isEmpty, limit > 0 else { return [] }
        let pendingValue = SyncStatus.pending.rawValue
        let requestedLimit = min(limit, Self.maxReadyWindow)
        var ready: [SyncQueueItem] = []
        var cursor: (createdAt: Date, id: String)?
        // Entities with an earlier not-yet-due item; later work for them must wait to preserve order.
        var blocked: Set<String> = []

        // The in-memory SwiftData store does not translate optional-date
        // comparisons. Scan owner/status rows in keyset windows, applying retry
        // readiness locally, so future rows cannot hide later ready work and no
        // unbounded result set reaches the main actor.
        while ready.count < requestedLimit {
            let batch = try pendingBatch(
                ownerId: ownerId,
                pendingValue: pendingValue,
                after: cursor
            )
            guard !batch.isEmpty else { break }
            for item in batch {
                let entity = decodedPayload(for: item).flatMap { try? entityID(for: $0) }
                if let due = item.nextAttemptAt, due > now {
                    if let entity { blocked.insert(entity) }
                    continue
                }
                if let entity, blocked.contains(entity) { continue }
                ready.append(item)
                if ready.count == requestedLimit { break }
            }
            guard let last = batch.last else { break }
            cursor = (last.createdAt, last.id)
        }
        return ready
    }

    /// The single rule mapping a queued payload to the entry whose ordering it belongs to.
    func entityID(for payload: OutboxPayload) throws -> String? {
        switch payload {
        case let .artifact(artifact):
            guard !artifact.artifactId.isEmpty else {
                throw SyncError.payloadParseError("Sync payload is missing artifactId")
            }
            return try fetchArtifact(id: artifact.artifactId).entryId
        case let .feedback(feedback):
            guard !feedback.feedbackId.isEmpty else {
                throw SyncError.payloadParseError("Sync payload is missing feedbackId")
            }
            if feedback.targetType == "entry" { return feedback.targetId }
            // A teacher has no local copy of the student's recording.
            return (try? fetchArtifact(id: feedback.targetId))?.entryId ?? feedback.targetId
        case .entry, .deletion, .discard:
            return payload.entryID
        }
    }

    /// Return counts for the published queue metrics.
    func counts(ownerId: String?) -> (pending: Int, failed: Int) {
        guard let ownerId, !ownerId.isEmpty else { return (0, 0) }
        let pendingValue = SyncStatus.pending.rawValue
        let processingValue = SyncStatus.processing.rawValue
        let failedValue = SyncStatus.failed.rawValue
        let pendingDescriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate {
                $0.ownerId == ownerId &&
                    ($0.status == pendingValue || $0.status == processingValue)
            }
        )
        let failedDescriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate { $0.ownerId == ownerId && $0.status == failedValue }
        )
        do {
            let pendingCount = try modelContext.fetchCount(pendingDescriptor)
            let failedCount = try modelContext.fetchCount(failedDescriptor)
            return (pendingCount, failedCount)
        } catch {
            Self.logger.error("Failed to count queue items: \(error.localizedDescription)")
            return (0, 0)
        }
    }

    // MARK: - Status mutations

    /// Reset all `failed` items back to `pending` so they will be retried.
    func resetAllFailed(ownerId: String) {
        guard !ownerId.isEmpty else { return }
        let failedValue = SyncStatus.failed.rawValue
        let descriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate { $0.ownerId == ownerId && $0.status == failedValue }
        )
        let failedItems: [SyncQueueItem]
        do {
            failedItems = try modelContext.fetch(descriptor)
        } catch {
            Self.logger.error("Failed to fetch failed sync items for retry: \(error.localizedDescription)")
            return
        }
        for item in failedItems {
            resetForRetry(item)
        }
        save()
    }

    private func resetForRetry(_ item: SyncQueueItem) {
        item.queueStatus = .pending
        item.retryCount = 0
        item.nextAttemptAt = nil
        item.lastError = nil
        resetArtifactStateForRetryIfNeeded(item: item)
    }

    /// Reset any items currently stuck in `processing` back to `pending`.
    ///
    /// Called at store initialization and from the background-task expiration handler.
    func resetStuckProcessing() {
        let processingValue = SyncStatus.processing.rawValue
        let descriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate { $0.status == processingValue }
        )
        do {
            let stuck = try modelContext.fetch(descriptor)
            for item in stuck {
                item.status = SyncStatus.pending.rawValue
                item.nextAttemptAt = nil
            }
            if !stuck.isEmpty { save() }
        } catch {
            Self.logger.error("Failed to fetch stuck sync items on background expiry: \(error.localizedDescription)")
        }
    }

    func delete(_ item: SyncQueueItem) {
        modelContext.delete(item)
    }

    /// Permanently removes queued work for an entry after deletion or authoritative reconciliation.
    /// Announced recording removals stay, because the server still has to hear about them.
    func discardWork(forEntryID entryID: String) {
        let descriptor = FetchDescriptor<SyncQueueItem>()
        guard let items = try? modelContext.fetch(descriptor) else { return }
        for item in items where decodedPayload(for: item)?.entryID == entryID {
            if item.taskType == .discardArtifact || item.taskType == .withdrawVideo { continue }
            modelContext.delete(item)
        }
        save()
    }

    /// Permanently removes queued uploads for one local artifact that is being discarded.
    /// Returns false, and removes nothing, while an upload for it is in flight.
    func discardWork(forArtifactID artifactID: String) -> Bool {
        let descriptor = FetchDescriptor<SyncQueueItem>()
        guard let items = try? modelContext.fetch(descriptor) else { return false }
        let matching = items.filter { isArtifactTask($0) && decodedPayload(for: $0)?.artifactID == artifactID }
        guard !matching.contains(where: { $0.queueStatus == .processing }) else { return false }
        for item in matching {
            modelContext.delete(item)
        }
        save()
        return true
    }

    /// Drops one item for good. Feedback without an item counts as sent, so unsent feedback goes with it.
    func discard(_ item: SyncQueueItem) {
        if let feedbackID = decodedPayload(for: item)?.feedbackID {
            let descriptor = FetchDescriptor<LocalFeedback>(predicate: #Predicate { $0.id == feedbackID })
            (try? modelContext.fetch(descriptor))?.forEach { modelContext.delete($0) }
        }
        modelContext.delete(item)
        save()
    }

    func save() {
        do {
            try modelContext.save()
        } catch {
            Self.logger.error("Failed to save model context: \(error.localizedDescription)")
        }
    }

    // MARK: - Model lookups

    func fetchFirst<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> T {
        guard let first = try modelContext.fetch(descriptor).first else {
            throw NSError(domain: "SyncLocal", code: 404, userInfo: [NSLocalizedDescriptionKey: "Item not found in local DB"])
        }
        return first
    }

    func fetchEntry(id: String) throws -> LocalPracticeEntry {
        try fetchFirst(FetchDescriptor<LocalPracticeEntry>(predicate: #Predicate { $0.id == id }))
    }

    func fetchArtifact(id: String) throws -> LocalArtifact {
        try fetchFirst(FetchDescriptor<LocalArtifact>(predicate: #Predicate { $0.id == id }))
    }

    func fetchCaptureMarkers(entryId: String) throws -> [LocalCaptureMarker] {
        var descriptor = FetchDescriptor<LocalCaptureMarker>(
            predicate: #Predicate { $0.entryId == entryId }
        )
        descriptor.sortBy = [SortDescriptor(\.timeSeconds, order: .forward)]
        return try modelContext.fetch(descriptor)
    }

    // MARK: - Artifact state helpers

    /// Mark the artifact referenced by `item`'s payload as permanently failed.
    func updateArtifactFailureIfNeeded(item: SyncQueueItem) {
        guard isArtifactTask(item) else { return }
        guard let artifactId = decodedPayload(for: item)?.artifactID,
              let artifact = try? fetchArtifact(id: artifactId) else { return }
        artifact.uploadState = .failed
        artifact.syncPhase = .failed
        save()
    }

    /// Reset the artifact referenced by `item`'s payload to a retryable state.
    func resetArtifactStateForRetryIfNeeded(item: SyncQueueItem) {
        guard isArtifactTask(item) else { return }
        guard let artifactId = decodedPayload(for: item)?.artifactID,
              let artifact = try? fetchArtifact(id: artifactId) else { return }
        artifact.uploadState = .pending
        artifact.syncPhase = .queued
        save()
    }

    // MARK: - Private helpers

    private func isArtifactTask(_ item: SyncQueueItem) -> Bool {
        item.type == SyncTaskType.syncArtifact.rawValue
    }

    private func pendingBatch(
        ownerId: String,
        pendingValue: String,
        after cursor: (createdAt: Date, id: String)?
    ) throws -> [SyncQueueItem] {
        var descriptor: FetchDescriptor<SyncQueueItem>
        if let cursor {
            let afterDate = cursor.createdAt
            let afterID = cursor.id
            descriptor = FetchDescriptor(
                predicate: #Predicate {
                    $0.status == pendingValue && $0.ownerId == ownerId &&
                        ($0.createdAt > afterDate ||
                            ($0.createdAt == afterDate && $0.id > afterID))
                }
            )
        } else {
            descriptor = FetchDescriptor(
                predicate: #Predicate { $0.status == pendingValue && $0.ownerId == ownerId }
            )
        }
        descriptor.sortBy = [
            SortDescriptor(\.createdAt, order: .forward),
            SortDescriptor(\.id, order: .forward)
        ]
        descriptor.fetchLimit = Self.maxReadyWindow
        return try modelContext.fetch(descriptor)
    }

    private func taskIdentity(for payload: OutboxPayload) -> String? {
        payload.feedbackID ?? payload.artifactID ?? payload.entryID
    }

    /// Prefers an item that was never sent: only that one can still change its content.
    private func existingTask(type: SyncTaskType, identity: String, ownerId: String) -> SyncQueueItem? {
        let typeValue = type.rawValue
        let descriptor = FetchDescriptor<SyncQueueItem>(
            predicate: #Predicate { $0.type == typeValue && $0.ownerId == ownerId }
        )
        guard let items = try? modelContext.fetch(descriptor) else { return nil }
        return items.sorted { $0.sentCommandJSON == nil && $1.sentCommandJSON != nil }.first { item in
            guard let payload = decodedPayload(for: item)
            else { return false }
            return taskIdentity(for: payload) == identity
        }
    }

    /// Decodes older object-shaped rows once and upgrades their persisted form.
    func decodedPayload(for item: SyncQueueItem) -> OutboxPayload? {
        guard let taskType = item.taskType,
              let decoded = try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: taskType)
        else { return nil }
        if decoded.migrated, let encoded = try? decoded.envelope.encodedJSON() {
            item.payloadJSON = encoded
        }
        return decoded.envelope.payload
    }
}
