import Foundation
import SwiftData

// Applies remote course snapshots while preserving pending local entry work.

@MainActor
/// Applies remote-wins course snapshots while preserving entries with pending local commands.
final class EntryReconciliationService {
    private let modelContext: ModelContext
    private let apiClient: APIClient
    private let ownerId: String
    private let isCurrentProfile: () -> Bool
    private let removeArtifactFile: (String) -> Void
    /// Files of videos withdrawn elsewhere. They go once the change is saved.
    private var withdrawnPaths: [String] = []

    init(
        modelContext: ModelContext,
        apiClient: APIClient,
        ownerId: String,
        isCurrentProfile: @escaping () -> Bool = { true },
        removeArtifactFile: @escaping (String) -> Void = FileStore.deleteFileIfExists
    ) {
        self.modelContext = modelContext
        self.apiClient = apiClient
        self.ownerId = ownerId
        self.isCurrentProfile = isCurrentProfile
        self.removeArtifactFile = removeArtifactFile
    }

    /// Reconciles one bounded cursor page at a time. A failed or cancelled traversal
    /// retains already-authoritative page updates but never performs stale cleanup.
    func refresh(courseId: String, accessToken: String) async throws {
        // Only entries that were synced before the first request can be missing from the answer because
        // they were deleted. One that is created during a long traversal is simply not in it yet.
        let syncedBefore = try syncedEntryIDs(courseId: courseId)
        // A removal may be accepted while an older page is still on its way.
        var removed = try queuedWork()
        var remoteIds = Set<String>()
        var cursor: String?
        var seenCursors = Set<String>()

        while true {
            try Task.checkCancellation()
            try requireCurrentProfile()
            let page = try await apiClient.fetchEntries(
                accessToken: accessToken,
                courseId: courseId,
                cursor: cursor
            )
            try Task.checkCancellation()
            try requireCurrentProfile()

            var work = try queuedWork()
            removed.deleting.formUnion(work.deleting)
            removed.discardedArtifacts.formUnion(work.discardedArtifacts)
            work.deleting = removed.deleting
            work.discardedArtifacts = removed.discardedArtifacts
            let localByID = try localEntries(
                ids: page.items.map(\.id),
                courseId: courseId
            )
            for response in page.items {
                try Task.checkCancellation()
                remoteIds.insert(response.id)
                // A queued delete must not resurrect an entry that was removed locally.
                // One that was here when the traversal began was deleted since, and the page may be older.
                if localByID[response.id] == nil,
                   work.deleting.contains(response.id) || syncedBefore.contains(response.id) { continue }
                _ = upsert(
                    response,
                    existing: localByID[response.id],
                    work: work
                )
            }
            try requireCurrentProfile()
            if modelContext.hasChanges { try modelContext.save() }
            withdrawnPaths.filter { !$0.isEmpty }.forEach(removeArtifactFile)
            withdrawnPaths = []

            guard let nextCursor = page.nextCursor, !nextCursor.isEmpty else { break }
            guard seenCursors.insert(nextCursor).inserted else {
                throw SyncError.payloadParseError("Entry reconciliation received a repeated cursor")
            }
            cursor = nextCursor
        }

        try Task.checkCancellation()
        try requireCurrentProfile()
        try await removeStaleEntries(
            candidates: syncedBefore.subtracting(remoteIds)
        )
    }

    private func upsert(
        _ response: EntryResponse,
        existing local: LocalPracticeEntry?,
        work: QueuedWork
    ) -> LocalPracticeEntry {
        guard let local else {
            let details = PracticeEntryDetails(
                practiceDate: response.practiceDate,
                goalText: response.goalText,
                durationSeconds: response.durationSeconds,
                tags: response.tags,
                notes: response.notes
            )
            let context = CaptureContext(
                kind: EntryKind(rawValue: response.kind ?? "practice") ?? .practice,
                consentConfirmedAt: response.consentConfirmedAt,
                consentScope: response.consentScope.flatMap(ConsentScope.init(rawValue:)),
                captureProfile: response.captureProfile.flatMap(CaptureProfile.init(rawValue:))
            )
            let inserted = LocalPracticeEntry(
                id: response.id,
                courseId: response.courseId,
                studentId: response.studentId,
                details: details,
                status: EntryStatus(rawValue: response.status) ?? .draft,
                captureContext: context
            )
            let remoteDate = response.updatedAt ?? response.createdAt ?? Date()
            inserted.remoteUpdatedAt = remoteDate
            inserted.updatedAt = remoteDate
            inserted.serverVersion = response.version
            modelContext.insert(inserted)
            mergeArtifacts(response.artifacts, status: inserted.status, into: inserted, work: work)
            return inserted
        }
        merge(response, into: local, work: work)
        return local
    }

    private func requireCurrentProfile() throws {
        guard isCurrentProfile() else { throw CancellationError() }
    }

    private func localEntries(
        ids: [String],
        courseId: String
    ) throws -> [String: LocalPracticeEntry] {
        guard !ids.isEmpty else { return [:] }
        let descriptor = FetchDescriptor<LocalPracticeEntry>(
            predicate: #Predicate { $0.courseId == courseId && ids.contains($0.id) }
        )
        return Dictionary(uniqueKeysWithValues: try modelContext.fetch(descriptor).map { ($0.id, $0) })
    }

    private func syncedEntryIDs(courseId: String) throws -> Set<String> {
        let descriptor = FetchDescriptor<LocalPracticeEntry>(
            predicate: #Predicate { $0.courseId == courseId && $0.serverVersion != nil }
        )
        return Set(try modelContext.fetch(descriptor).map(\.id))
    }

    /// Removes entries that were deleted on the server. Anything that still holds work or a recording
    /// that exists only here stays.
    private func removeStaleEntries(candidates: Set<String>) async throws {
        for ids in Array(candidates).sorted().chunked(into: 50) {
            try Task.checkCancellation()
            try requireCurrentProfile()
            let queuedEntryIDs = try queuedWork().any
            let batch = try modelContext.fetch(
                FetchDescriptor<LocalPracticeEntry>(predicate: #Predicate { ids.contains($0.id) })
            )
            var orphanedPaths: [String] = []
            for local in batch where !queuedEntryIDs.contains(local.id)
                && !local.artifacts.contains(where: \.isOnlyOnThisDevice) {
                orphanedPaths += local.artifacts.map(\.localPath).filter { !$0.isEmpty }
                modelContext.delete(local)
            }
            try requireCurrentProfile()
            if modelContext.hasChanges { try modelContext.save() }
            orphanedPaths.forEach(removeArtifactFile)
            await Task.yield()
        }
    }

    private func merge(_ response: EntryResponse, into local: LocalPracticeEntry, work: QueuedWork) {
        // The page was read before a change that has been accepted since.
        if let version = response.version, let known = local.serverVersion, version < known { return }
        mergeArtifacts(
            response.artifacts, status: EntryStatus(rawValue: response.status) ?? .draft, into: local, work: work)
        guard !work.content.contains(local.id) else {
            local.status = EntryStatus(rawValue: response.status) ?? local.status
            // The version belongs to the content. Taking it over without the content would let the queued
            // change overwrite what another device wrote.
            if local.serverVersion == nil, !work.creating.contains(local.id) {
                local.serverVersion = response.version
            }
            return
        }
        guard response.version == nil || response.version != local.serverVersion else { return }
        let remoteDate = response.updatedAt ?? response.createdAt ?? Date()
        local.studentId = response.studentId
        local.kind = EntryKind(rawValue: response.kind ?? "practice") ?? .practice
        local.practiceDate = response.practiceDate
        local.goalText = response.goalText
        local.durationSeconds = response.durationSeconds
        local.tags = response.tags
        local.notes = response.notes
        local.status = EntryStatus(rawValue: response.status) ?? .draft
        local.consentConfirmedAt = response.consentConfirmedAt
        local.consentScope = response.consentScope.flatMap(ConsentScope.init(rawValue:))
        local.captureProfile = response.captureProfile.flatMap(CaptureProfile.init(rawValue:))
        local.remoteUpdatedAt = remoteDate
        local.updatedAt = remoteDate
        local.serverVersion = response.version
    }

    private func mergeArtifacts(
        _ responses: [ArtifactResponse]?, status: EntryStatus, into entry: LocalPracticeEntry, work: QueuedWork
    ) {
        guard let responses else { return }
        let localById = Dictionary(uniqueKeysWithValues: entry.artifacts.map { ($0.id, $0) })
        for response in responses where !work.discardedArtifacts.contains(response.id) {
            let state = UploadState(rawValue: response.uploadState) ?? .pending
            if let local = localById[response.id] {
                merge(response, state: state, into: local, isQueued: work.artifacts.contains(response.id))
            } else if state == .uploaded {
                // An unfinished upload of another device is of no use here.
                let artifact = LocalArtifact(
                    id: response.id,
                    entryId: entry.id,
                    type: ArtifactType(rawValue: response.type) ?? .audio,
                    durationSeconds: response.durationSeconds,
                    localPath: ""
                )
                artifact.uploadState = .uploaded
                artifact.syncPhase = .uploaded
                entry.artifacts.append(artifact)
                modelContext.insert(artifact)
            }
        }
        let remoteIDs = Set(responses.filter { $0.uploadState == UploadState.uploaded.rawValue }.map(\.id))
        if status != .draft {
            // Withdrawn on another device, so it must not stay on this one either.
            for video in entry.artifacts
            where video.type == .video && video.uploadState == .uploaded && !remoteIDs.contains(video.id) {
                withdrawnPaths.append(video.localPath)
                entry.captureMarkers.filter { $0.artifactId == video.id }.forEach(modelContext.delete)
                entry.captureMarkers.removeAll { $0.artifactId == video.id }
                entry.artifacts.removeAll { $0.id == video.id }
                modelContext.delete(video)
            }
        }
        for artifact in entry.artifacts where artifact.localPath.isEmpty && !remoteIDs.contains(artifact.id) {
            entry.artifacts.removeAll { $0.id == artifact.id }
            modelContext.delete(artifact)
        }
    }

    private func merge(
        _ response: ArtifactResponse, state: UploadState, into local: LocalArtifact, isQueued: Bool
    ) {
        if state == .uploaded {
            guard local.uploadState != .uploaded else { return }
            local.uploadState = .uploaded
            local.syncPhase = .uploaded
        } else if !isQueued, local.isOnlyOnThisDevice, local.uploadState != .failed {
            // The server gave up on an upload that nobody continues; the next repair queues it again.
            local.uploadState = .pending
            local.syncPhase = .queued
        }
    }

    /// Work that waits for the server, by what it protects.
    private struct QueuedWork {
        /// Entries with any queued work at all.
        var any = Set<String>()
        /// Entries whose text or status was changed here.
        var content = Set<String>()
        var creating = Set<String>()
        var deleting = Set<String>()
        /// Recordings waiting for upload, and recordings the student removed.
        var artifacts = Set<String>()
        var discardedArtifacts = Set<String>()
    }

    /// Reads owner-scoped work in bounded keyset batches. A read or payload
    /// failure stops reconciliation rather than risking a pending local edit.
    private func queuedWork() throws -> QueuedWork {
        guard !ownerId.isEmpty else {
            throw SyncError.payloadParseError("Entry reconciliation has no local owner")
        }
        var work = QueuedWork()
        var lastID: String?

        while true {
            try Task.checkCancellation()
            try requireCurrentProfile()
            let batch = try queuedWorkBatch(afterID: lastID)
            guard !batch.isEmpty else { return work }
            for item in batch { try register(item, in: &work) }
            lastID = batch.last?.id
        }
    }

    private func register(_ item: SyncQueueItem, in work: inout QueuedWork) throws {
        let (taskType, payload, _) = try item.decodedWork()
        switch payload {
        case let .entry(payload):
            work.any.insert(payload.entryId)
            work.content.insert(payload.entryId)
            if taskType == .createEntry { work.creating.insert(payload.entryId) }
        case let .deletion(payload):
            work.any.insert(payload.entryId)
            work.content.insert(payload.entryId)
            if item.queueStatus != .failed { work.deleting.insert(payload.entryId) }
        case let .artifact(payload):
            work.artifacts.insert(payload.artifactId)
            let artifactID = payload.artifactId
            let descriptor = FetchDescriptor<LocalArtifact>(predicate: #Predicate { $0.id == artifactID })
            if let artifact = try modelContext.fetch(descriptor).first { work.any.insert(artifact.entryId) }
        case let .discard(payload):
            work.any.insert(payload.entryId)
            work.discardedArtifacts.insert(payload.artifactId)
        case let .feedback(payload):
            work.any.insert(payload.targetId)
        }
    }

    private func queuedWorkBatch(afterID: String?) throws -> [SyncQueueItem] {
        let ownerId = self.ownerId
        var descriptor: FetchDescriptor<SyncQueueItem>
        if let afterID {
            descriptor = FetchDescriptor(
                predicate: #Predicate { $0.ownerId == ownerId && $0.id > afterID }
            )
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.ownerId == ownerId })
        }
        descriptor.sortBy = [SortDescriptor(\.id, order: .forward)]
        descriptor.fetchLimit = 50
        return try modelContext.fetch(descriptor)
    }
}
