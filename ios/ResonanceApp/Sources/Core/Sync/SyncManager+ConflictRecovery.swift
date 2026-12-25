import Foundation
import SwiftData

// Reconciles conflict resolution actions initiated from entry detail flows.

@MainActor
extension SyncManager {
    func reloadServerCopy(of entry: LocalPracticeEntry) async throws {
        let entryID = entry.id
        let response = try await authManager.withAccessToken { [apiClient] token in
            try await apiClient.fetchEntry(accessToken: token, entryId: entryID)
        }
        entry.kind = EntryKind(rawValue: response.kind ?? "") ?? entry.kind
        entry.practiceDate = response.practiceDate
        entry.goalText = response.goalText
        entry.durationSeconds = response.durationSeconds
        entry.tags = response.tags
        entry.notes = response.notes
        entry.status = EntryStatus(rawValue: response.status) ?? entry.status
        entry.consentConfirmedAt = response.consentConfirmedAt
        entry.consentScope = response.consentScope.flatMap(ConsentScope.init(rawValue:))
        entry.captureProfile = response.captureProfile.flatMap(CaptureProfile.init(rawValue:))
        entry.remoteUpdatedAt = response.updatedAt ?? response.createdAt ?? Date()
        entry.updatedAt = entry.remoteUpdatedAt ?? Date()
        entry.serverVersion = response.version
        // Recordings that wait for upload are new material and stay queued.
        store.discardWork(forEntryID: entry.id)
        store.save()
        updateQueueMetrics()
    }

    @discardableResult
    func duplicateAsNewDraft(_ entry: LocalPracticeEntry, modelContext: ModelContext) throws -> LocalPracticeEntry {
        let copy = LocalPracticeEntry(
            id: UUID().uuidString,
            courseId: entry.courseId,
            studentId: entry.studentId,
            details: PracticeEntryDetails(
                practiceDate: entry.practiceDate,
                goalText: entry.goalText,
                durationSeconds: entry.durationSeconds,
                tags: entry.tags,
                notes: entry.notes
            ),
            status: .draft,
            captureContext: CaptureContext(
                kind: entry.kind,
                consentConfirmedAt: nil,
                consentScope: nil,
                captureProfile: entry.captureProfile
            )
        )
        modelContext.insert(copy)
        try modelContext.save()
        // The changes live on in the copy, so the original goes back to the server's content.
        store.discardWork(forEntryID: entry.id)
        enqueue(type: .createEntry, payload: .entry(.init(entryId: copy.id)))
        return copy
    }
}
