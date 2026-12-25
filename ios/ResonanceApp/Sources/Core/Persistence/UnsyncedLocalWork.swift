import Foundation
import SwiftData

/// What exists only on this device and would be lost if its local data were deleted.
struct UnsyncedLocalWork: Equatable {
    var entries = 0
    var recordings = 0
    var queuedChanges = 0
    var feedbackDrafts = 0

    var isEmpty: Bool { self == Self() }

    @MainActor
    static func count(in modelContext: ModelContext) throws -> UnsyncedLocalWork {
        let entries = try modelContext.fetch(
            FetchDescriptor<LocalPracticeEntry>(predicate: #Predicate { $0.serverVersion == nil })
        )
        let artifacts = try modelContext.fetch(FetchDescriptor<LocalArtifact>())
        let recordings = artifacts.filter(\.isOnlyOnThisDevice)
        // Uploads and creations are already counted as recordings and entries.
        let counted: Set<String> = [SyncTaskType.syncArtifact.rawValue, SyncTaskType.createEntry.rawValue]
        let items = try modelContext.fetch(FetchDescriptor<SyncQueueItem>())
        return UnsyncedLocalWork(
            entries: entries.count,
            recordings: recordings.count,
            queuedChanges: items.filter { !counted.contains($0.type) }.count,
            feedbackDrafts: try modelContext.fetchCount(FetchDescriptor<LocalFeedbackDraft>())
        )
    }
}
