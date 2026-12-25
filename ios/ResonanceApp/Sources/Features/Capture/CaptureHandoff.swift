import Foundation
import SwiftData

// Capture marker drafts and the immutable lesson-video handoff result.

struct CaptureMarkerDraft: Identifiable {
    let id: String
    let timeSeconds: Int
    let kind: CaptureMarkerKind
    let note: String?
}

/// Immutable handoff emitted only after recording has produced a usable local file.
struct TeachingLessonCaptureResult {
    let videoURL: URL
    let captureProfile: CaptureProfile
    let markers: [CaptureMarkerDraft]
    let durationSeconds: Int
}

extension LocalPracticeEntry {
    /// Adds a finished lesson video with its marks. `agreedAt` is when everyone agreed to this video.
    func attach(_ lesson: TeachingLessonCaptureResult, agreedAt: Date, in modelContext: ModelContext) {
        consentConfirmedAt = agreedAt
        consentScope = .privateCourseReview
        let artifact = LocalArtifact(
            id: UUID().uuidString, entryId: id, type: .video,
            durationSeconds: lesson.durationSeconds, localPath: lesson.videoURL.path)
        artifact.consentConfirmedAt = agreedAt
        captureProfile = lesson.captureProfile
        updatedAt = Date()
        artifacts.append(artifact)
        modelContext.insert(artifact)
        for draft in lesson.markers {
            let marker = LocalCaptureMarker(
                id: draft.id, entryId: id, artifactId: artifact.id,
                timeSeconds: draft.timeSeconds, kind: draft.kind, note: draft.note)
            captureMarkers.append(marker)
            modelContext.insert(marker)
        }
    }
}
