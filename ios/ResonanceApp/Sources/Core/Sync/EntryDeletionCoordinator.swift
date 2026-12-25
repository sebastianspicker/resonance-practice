import Foundation
import SwiftData

// Translates entry deletion into consistent local cleanup and, when needed, durable remote work.

/// Reports whether deletion left durable server work after local cleanup completed.
struct EntryDeletionResult {
    let enqueuedRemoteDelete: Bool
}

/// Failures that stop deletion before local records are partially removed.
enum EntryDeletionError: LocalizedError {
    case invalidDeletePayload
    case missingOwner

    var errorDescription: String? {
        switch self {
        case .invalidDeletePayload:
            return String(localized: "The entry could not be deleted. Try again.")
        case .missingOwner:
            return String(localized: "Sign in again to delete this entry.")
        }
    }
}

@MainActor
enum EntryDeletionCoordinator {
    /// Delete a local entry without leaving orphaned queue work behind.
    ///
    /// Pending work for the entry is cancelled. Entries with an authoritative
    /// server version are replaced by one durable remote delete intent; entries
    /// that have never synced are removed locally without sending an invalid
    /// version-zero command.
    ///
    /// Local audio files are removed immediately because the queue no longer has
    /// any valid task that can upload them after the parent entry is gone.
    static func delete(
        entry: LocalPracticeEntry,
        modelContext: ModelContext,
        ownerId: String?,
        additionalOwnedMediaPaths: [String] = [],
        removeArtifactFile: (String) throws -> Void = FileStore.removeFileIfExists
    ) throws -> EntryDeletionResult {
        let entryId = entry.id
        let artifactIds = Set(entry.artifacts.map(\.id))
        let queueItems = try modelContext.fetch(FetchDescriptor<SyncQueueItem>())
        // Preserve the version at deletion time because the local entry is
        // removed before its durable command is processed.
        // A creation that was sent may exist on the server although its answer never arrived. A new row
        // has version 1, and deleting an entry that is not there counts as done.
        let mayExistRemotely = queueItems.contains {
            $0.taskType == .createEntry && $0.sentCommandJSON != nil
                && referencesDeletedData($0, entryId: entryId, artifactIds: artifactIds)
        }
        let remoteVersion = entry.serverVersion ?? (mayExistRemotely ? 1 : nil)
        let remoteDelete = try remoteVersion.map { baseVersion in
            guard let ownerId, !ownerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EntryDeletionError.missingOwner
            }
            return try makeRemoteDeleteIntent(entryId: entryId, baseVersion: baseVersion, ownerId: ownerId)
        }

        // This is deliberately before every SwiftData mutation. A verified
        // filesystem failure leaves local records and queued work intact.
        var encounteredPaths = Set<String>()
        let mediaPaths = entry.artifacts.map(\.localPath) + additionalOwnedMediaPaths
        for path in mediaPaths where !path.isEmpty && encounteredPaths.insert(path).inserted {
            do {
                try removeArtifactFile(path)
            } catch FileStoreError.pathOutsideMediaDirectory {
                // A path from an earlier installation. Its file is gone, and nothing outside is touched.
                continue
            }
        }

        for item in queueItems {
            guard referencesDeletedData(item, entryId: entryId, artifactIds: artifactIds) else {
                continue
            }
            modelContext.delete(item)
        }

        if let remoteDelete {
            modelContext.insert(remoteDelete)
        }
        modelContext.delete(entry)
        try modelContext.save()

        return EntryDeletionResult(enqueuedRemoteDelete: remoteDelete != nil)
    }

    private static func referencesDeletedData(
        _ item: SyncQueueItem,
        entryId: String,
        artifactIds: Set<String>
    ) -> Bool {
        guard let taskType = item.taskType,
              let decoded = try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: taskType) else {
            return false
        }
        let payload = decoded.envelope.payload
        if payload.entryID == entryId {
            return true
        }
        if let artifactId = payload.artifactID, artifactIds.contains(artifactId) {
            return true
        }
        if item.type == SyncTaskType.postFeedback.rawValue,
           let targetId = payload.targetID,
           targetId == entryId || artifactIds.contains(targetId) {
            return true
        }

        return false
    }

    private static func makeRemoteDeleteIntent(
        entryId: String,
        baseVersion: Int,
        ownerId: String
    ) throws -> SyncQueueItem {
        let payloadJSON = try OutboxEnvelope(
            taskType: .deleteEntry,
            payload: .deletion(.init(entryId: entryId, baseVersion: baseVersion))
        ).encodedJSON()
        return SyncQueueItem(
            id: UUID().uuidString,
            type: SyncTaskType.deleteEntry.rawValue,
            payloadJSON: payloadJSON,
            ownerId: ownerId
        )
    }
}
