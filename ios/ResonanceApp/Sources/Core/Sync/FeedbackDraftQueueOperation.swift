import Foundation
import SwiftData

// Validates and persists one teacher feedback draft before it enters durable sync.

enum FeedbackDraftValidationError: LocalizedError {
    case invalidMarkerTime
    case emptyMarkerNote
    case tooManyMarkers
    case markerTimeTooLarge
    case markerNoteTooLong
    case commentTooLong
    case commentMissing
    case markerAfterEnd(length: String)
    case notQueued

    var errorDescription: String? {
        switch self {
        case .invalidMarkerTime:
            return String(localized: "Enter times as minutes and seconds, for example 1:24.")
        case .emptyMarkerNote:
            return String(localized: "Add a note to every mark.")
        case .tooManyMarkers:
            return String(localized: "Use at most \(ServerLimits.maxMarkers) marks.")
        case .markerTimeTooLarge:
            return String(localized: "Marks can be placed up to \(PlaybackTime.text(ServerLimits.maxMarkerTimeSeconds)).")
        case .markerNoteTooLong:
            return String(localized: "Keep each note to \(ServerLimits.maxMarkerTextLength) characters or fewer.")
        case .commentTooLong:
            return String(localized: "Keep the comment to \(ServerLimits.maxCommentLength) characters or fewer.")
        case .commentMissing:
            return String(localized: "Write a comment to send.")
        case let .markerAfterEnd(length):
            return String(localized: "The recording is \(length) long. Move the later marks.")
        case .notQueued:
            return String(localized: "The feedback could not be saved for sending. Sign in again and retry.")
        }
    }
}

@MainActor
struct FeedbackDraftQueueOperation {
    let entry: ReviewQueueEntry
    let teacherName: String
    let status: FeedbackStatus
    let commentsText: String
    let markers: [MarkerDraft]
    /// The recording the marks were set in. Named only if the submission has more than one.
    var recordingID: String?

    func validate() throws {
        _ = try validatedMarkers()
    }

    func persist(in modelContext: ModelContext, syncManager: SyncManager) throws {
        let parsedMarkers = try validatedMarkers()
        let feedbackID = UUID().uuidString
        let targetsRecording = entry.artifacts.count > 1 && !parsedMarkers.isEmpty && recordingID != nil
        let targetType = targetsRecording ? "artifact" : "entry"
        let targetId = targetsRecording ? recordingID ?? entry.id : entry.id
        let feedback = LocalFeedback(
            id: feedbackID,
            targetType: targetType,
            targetId: targetId,
            teacherName: teacherName,
            status: status,
            commentsText: commentsText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        feedback.entryId = entry.id
        for marker in parsedMarkers {
            let localMarker = LocalMarker(id: UUID().uuidString, timeSeconds: marker.seconds, text: marker.text)
            modelContext.insert(localMarker)
            feedback.markers.append(localMarker)
        }
        modelContext.insert(feedback)
        try modelContext.save()
        guard syncManager.enqueue(
            type: .postFeedback,
            payload: .feedback(.init(feedbackId: feedbackID, targetType: targetType, targetId: targetId))
        ) else {
            modelContext.delete(feedback)
            try modelContext.save()
            throw FeedbackDraftValidationError.notQueued
        }
    }

    private func validatedMarkers() throws -> [(seconds: Int, text: String)] {
        let comment = commentsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !comment.isEmpty else { throw FeedbackDraftValidationError.commentMissing }
        guard comment.utf16.count <= ServerLimits.maxCommentLength else {
            throw FeedbackDraftValidationError.commentTooLong
        }
        let recording = entry.artifacts.first { $0.id == recordingID } ?? entry.artifacts.first
        let parsed: [(seconds: Int, text: String)] = try markers.compactMap { marker in
            guard !marker.time.isEmpty || !marker.text.isEmpty else { return nil }
            guard let seconds = MarkerDraft.parseTime(marker.time) else {
                throw FeedbackDraftValidationError.invalidMarkerTime
            }
            guard !marker.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FeedbackDraftValidationError.emptyMarkerNote
            }
            guard seconds <= ServerLimits.maxMarkerTimeSeconds else {
                throw FeedbackDraftValidationError.markerTimeTooLarge
            }
            // The stored length is rounded.
            if let recording, seconds > recording.durationSeconds + 1 {
                throw FeedbackDraftValidationError.markerAfterEnd(length: PlaybackTime.text(recording.durationSeconds))
            }
            let note = marker.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard note.utf16.count <= ServerLimits.maxMarkerTextLength else {
                throw FeedbackDraftValidationError.markerNoteTooLong
            }
            return (seconds, note)
        }
        guard parsed.count <= ServerLimits.maxMarkers else { throw FeedbackDraftValidationError.tooManyMarkers }
        return parsed
    }
}
