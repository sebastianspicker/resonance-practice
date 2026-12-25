import Foundation
import SwiftData

extension TaskExecutor {
    /// Returns the command-endpoint representation for work that does not
    /// require a separate media upload session. Artifact uploads deliberately
    /// stay outside this batch because their presigned PUT has different retry
    /// and completion semantics.
    private func command(for item: SyncQueueItem) throws -> SyncCommand? {
        let (taskType, payload) = try taskTypeAndPayload(for: item)

        switch taskType {
        case .syncArtifact: return nil
        case .createEntry: return try createEntryCommand(item: item, payload: payload)
        case .updateEntry, .syncCaptureProfile: return try updateEntryCommand(item: item, payload: payload)
        case .syncCaptureMarkers: return try captureMarkersCommand(item: item, payload: payload)
        case .submitEntry: return try submitEntryCommand(item: item, payload: payload)
        case .deleteEntry: return try deleteEntryCommand(item: item, payload: payload)
        case .postFeedback: return try feedbackCommand(item: item, payload: payload)
        case .discardArtifact: return try removalCommand(.discardArtifact, item: item, payload: payload)
        case .withdrawVideo: return try removalCommand(.withdrawVideo, item: item, payload: payload)
        }
    }

    /// Builds the command once and repeats it unchanged on every retry. The caller saves.
    func durableCommand(for item: SyncQueueItem) throws -> SyncCommand? {
        if let stored = item.sentCommandJSON?.data(using: .utf8),
           let command = try? JSONDecoder().decode(SyncCommand.self, from: stored) {
            return command
        }
        guard let command = try command(for: item) else { return nil }
        item.sentCommandJSON = String(data: try JSONEncoder().encode(command), encoding: .utf8)
        return command
    }

    func taskTypeAndPayload(for item: SyncQueueItem) throws -> (SyncTaskType, OutboxPayload) {
        let work = try item.decodedWork()
        if work.wasMigrated { store.save() }
        return (work.type, work.payload)
    }

    private func createEntryCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        let entry = try entry(forPayload: payload)
        return makeCommand(item: item, entityID: entry.id, kind: .createEntry, payload: entryPayload(entry))
    }

    private func updateEntryCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        let entry = try entry(forPayload: payload)
        return makeCommand(
            item: item,
            entityID: entry.id,
            kind: .updateEntry,
            baseVersion: try baseVersion(for: entry),
            payload: entryPayload(entry)
        )
    }

    private func captureMarkersCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        let entry = try store.fetchEntry(id: requiredEntryID(payload))
        let markers = try store.fetchCaptureMarkers(entryId: entry.id).map(markerPayload)
        return SyncCommand(
            operationId: item.id,
            entityId: entry.id,
            kind: .replaceCaptureMarkers,
            baseVersion: try baseVersion(for: entry),
            payload: .object(["markers": .array(markers)])
        )
    }

    private func submitEntryCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        let entry = try entry(forPayload: payload)
        // The server cannot know about a recording that never reached it and would accept the rest.
        guard entry.artifacts.allSatisfy({ $0.uploadState == .uploaded }) else {
            throw SyncError.commandRejected(SyncErrorCode.recordingNotUploaded)
        }
        // Submitting locks the entry, and the teachers would read an older text.
        guard !store.hasFailedChange(entryID: entry.id) else {
            throw SyncError.commandRejected(SyncErrorCode.changeNotSent)
        }
        return makeCommand(item: item, entityID: entry.id, kind: .submitEntry, baseVersion: try baseVersion(for: entry))
    }

    private func makeCommand(
        item: SyncQueueItem,
        entityID: String,
        kind: SyncCommandKind,
        baseVersion: Int? = nil,
        payload: JSONValue = .object([:])
    ) -> SyncCommand {
        SyncCommand(
            operationId: item.id,
            entityId: entityID,
            kind: kind,
            baseVersion: baseVersion,
            payload: payload
        )
    }

    private func deleteEntryCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        guard case let .deletion(deletePayload) = payload else {
            throw SyncError.payloadParseError("Delete payload is incompatible with its task")
        }
        return SyncCommand(
            operationId: item.id,
            entityId: deletePayload.entryId,
            kind: .deleteEntry,
            baseVersion: deletePayload.baseVersion
        )
    }

    private func removalCommand(
        _ kind: SyncCommandKind, item: SyncQueueItem, payload: OutboxPayload
    ) throws -> SyncCommand {
        guard case let .discard(discard) = payload else {
            throw SyncError.payloadParseError("Discard payload is incompatible with its task")
        }
        return makeCommand(
            item: item, entityID: discard.entryId, kind: kind,
            payload: .object(["artifactId": .string(discard.artifactId)])
        )
    }

    func entry(forPayload payload: OutboxPayload) throws -> LocalPracticeEntry {
        try store.fetchEntry(id: requiredEntryID(payload))
    }

    private func feedbackCommand(item: SyncQueueItem, payload: OutboxPayload) throws -> SyncCommand {
        guard case let .feedback(queuePayload) = payload else {
            throw SyncError.payloadParseError("Feedback payload is incompatible with its task")
        }
        let feedbackID = queuePayload.feedbackId
        let feedback = try store.fetchFirst(
            FetchDescriptor<LocalFeedback>(predicate: #Predicate { $0.id == feedbackID })
        )
        // Teachers hold no local copy of the entry, and new feedback cannot conflict with anything.
        return makeCommand(
            item: item, entityID: feedback.id, kind: .createFeedback, payload: feedbackPayload(feedback)
        )
    }

    func commandEntityID(for item: SyncQueueItem) throws -> String? {
        let (_, payload) = try taskTypeAndPayload(for: item)
        return try store.entityID(for: payload)
    }

    /// Applies an outcome only when it belongs to the local operation that requested it. The caller
    /// saves, together with the removal of the queue item.
    func apply(_ result: SyncCommandResult, for item: SyncQueueItem) throws -> CommandOutcome {
        guard result.operationId == item.id else {
            throw SyncError.payloadParseError("Command response did not match local operation \(item.id)")
        }
        switch result.status {
        case .applied, .duplicate:
            if let resource = result.resource {
                apply(resource, currentVersion: result.currentVersion)
            } else if let entry = try? store.fetchEntry(id: result.entityId) {
                entry.adoptServerVersion(result.currentVersion)
                if entry.remoteUpdatedAt == nil { entry.remoteUpdatedAt = Date() }
                if result.kind == .submitEntry { entry.status = .submitted }
            }
            return .finished
        case .conflict:
            // The server keeps no receipt for a refusal, so the next attempt may carry new content.
            item.sentCommandJSON = nil
            // The student already confirmed the deletion; a draft that moved on meanwhile still goes.
            if result.kind == .deleteEntry, let version = result.currentVersion,
               result.resource?.status == EntryStatus.draft.rawValue {
                return .sendAgain(.deletion(.init(entryId: result.entityId, baseVersion: version)))
            }
            let localEntityID = (try? commandEntityID(for: item)) ?? result.entityId
            throw SyncError.serverConflict(
                entityId: result.resource?.id ?? localEntityID,
                currentVersion: result.currentVersion
            )
        case .rejected:
            item.sentCommandJSON = nil
            return try outcomeOfRejection(result, for: item)
        case .retryable:
            throw SyncError.commandRetryable(result.code ?? SyncErrorCode.unknown)
        }
    }

    /// Some refusals say that the wanted state already exists.
    private func outcomeOfRejection(_ result: SyncCommandResult, for item: SyncQueueItem) throws -> CommandOutcome {
        switch (result.kind, result.code) {
        case (.deleteEntry, "ENTRY_NOT_FOUND"), (.discardArtifact, "ENTRY_NOT_FOUND"),
             (.withdrawVideo, "ENTRY_NOT_FOUND"):
            return .finished
        case (.submitEntry, "ENTRY_LOCKED"):
            if let entry = try? store.fetchEntry(id: result.entityId), entry.status == .draft {
                entry.status = .submitted
            }
            return .finished
        case (_, "OPERATION_REUSED"):
            // Left behind by app versions that changed a command between two attempts.
            return .sendAgain(try taskTypeAndPayload(for: item).1)
        default:
            throw SyncError.commandRejected(result.code ?? SyncErrorCode.unknown)
        }
    }

    func requiredEntryID(_ payload: OutboxPayload) throws -> String {
        guard let entryID = payload.entryID, !entryID.isEmpty else {
            throw SyncError.payloadParseError("Sync payload is missing entryId")
        }
        return entryID
    }

    /// Rejects mutations for entries that have never received an authoritative server version.
    func baseVersion(for entry: LocalPracticeEntry) throws -> Int {
        guard let version = entry.serverVersion else {
            throw SyncError.missingServerVersion(entry.id)
        }
        return version
    }

    private func entryPayload(_ entry: LocalPracticeEntry) -> JSONValue {
        var values: [String: JSONValue] = [
            "courseId": .string(entry.courseId),
            "kind": .string(entry.kind.rawValue),
            "practiceDate": .string(JSONEncoder.apiEncoderDateString(entry.practiceDate)),
            "goalText": .string(entry.goalText),
            "tags": .array(entry.tags.map(JSONValue.string)),
            "consentConfirmedAt": entry.consentConfirmedAt.map { .string(JSONEncoder.apiEncoderDateString($0)) } ?? .null,
            "consentScope": entry.consentScope.map { .string($0.rawValue) } ?? .null,
            "captureProfile": entry.captureProfile.map { .string($0.rawValue) } ?? .null
        ]
        values["durationSeconds"] = entry.durationSeconds.map(JSONValue.integer) ?? .null
        values["notes"] = entry.notes.map(JSONValue.string) ?? .null
        return .object(values)
    }

    private func markerPayload(_ marker: LocalCaptureMarker) -> JSONValue {
        .object([
            "id": .string(marker.id),
            "artifactId": .string(marker.artifactId),
            "timeSeconds": .integer(marker.timeSeconds),
            "kind": .string(marker.kind.rawValue),
            "note": marker.note.map(JSONValue.string) ?? .null
        ])
    }

    private func feedbackPayload(_ feedback: LocalFeedback) -> JSONValue {
        var values: [String: JSONValue] = [
            "targetType": .string(feedback.targetType),
            "targetId": .string(feedback.targetId),
            "status": .string(feedback.status.rawValue),
            "commentsText": .string(feedback.commentsText),
            "markers": .array(feedback.chronologicallyOrderedMarkers.map {
                .object(["id": .string($0.id), "timeSeconds": .integer($0.timeSeconds), "text": .string($0.text)])
            })
        ]
        if let entryId = feedback.entryId { values["entryId"] = .string(entryId) }
        return .object(values)
    }

    private func apply(_ response: EntryResponse, currentVersion: Int?) {
        guard let entry = try? store.fetchEntry(id: response.id) else { return }
        entry.status = EntryStatus(rawValue: response.status) ?? entry.status
        entry.adoptServerVersion(currentVersion ?? response.version)
        entry.remoteUpdatedAt = response.updatedAt ?? response.createdAt ?? Date()
    }
}
