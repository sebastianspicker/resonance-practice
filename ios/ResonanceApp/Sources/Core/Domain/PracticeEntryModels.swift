import Foundation
import SwiftData

enum EntryStatus: String, Codable {
    case draft
    case submitted
    case reviewed
}

enum ArtifactType: String, Codable {
    case audio
    case video
}

enum EntryKind: String, Codable {
    case practice
    case teachingLesson = "teaching_lesson"
}

enum ConsentScope: String, Codable {
    case privateCourseReview = "private_course_review"
}

enum CaptureProfile: String, Codable, CaseIterable, Identifiable {
    case roomOverview = "room_overview"
    case teacherLearner = "teacher_learner"
    case instrumentCloseup = "instrument_closeup"
    case ensembleGroup = "ensemble_group"
    case groupWork = "group_work"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .roomOverview: return String(localized: "Whole room")
        case .teacherLearner: return String(localized: "Teacher and learners")
        case .instrumentCloseup: return String(localized: "Instrument close-up")
        case .ensembleGroup: return String(localized: "Ensemble")
        case .groupWork: return String(localized: "Group work")
        }
    }
}

enum CaptureMarkerKind: String, Codable, CaseIterable, Identifiable {
    case phaseSetup = "phase_setup"
    case phaseModeling = "phase_modeling"
    case phaseGuidedPractice = "phase_guided_practice"
    case phaseStudentWork = "phase_student_work"
    case phaseFeedback = "phase_feedback"
    case phaseReflection = "phase_reflection"
    case momentQuestion = "moment_question"
    case momentMusicalModel = "moment_musical_model"
    case momentStudentResponse = "moment_student_response"
    case momentTransition = "moment_transition"
    case privacyNote = "privacy_note"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .phaseSetup: return String(localized: "Setting up")
        case .phaseModeling: return String(localized: "Demonstration")
        case .phaseGuidedPractice: return String(localized: "Guided practice")
        case .phaseStudentWork: return String(localized: "Students at work")
        case .phaseFeedback: return String(localized: "Feedback")
        case .phaseReflection: return String(localized: "Reflection")
        case .momentQuestion: return String(localized: "Question")
        case .momentMusicalModel: return String(localized: "Musical example")
        case .momentStudentResponse: return String(localized: "Student response")
        case .momentTransition: return String(localized: "Transition")
        case .privacyNote: return String(localized: "Privacy note")
        }
    }
}

enum UploadState: String, Codable {
    case pending
    case uploading
    case uploaded
    case failed
}

enum ArtifactSyncPhase: String, Codable {
    case queued
    case uploading
    case confirming
    case uploaded
    case failed
}

enum FeedbackStatus: String, Codable {
    case accepted = "ok"
    case needsRevision = "needs_revision"
    case nextGoal = "next_goal"
}

struct PracticeEntryDetails {
    let practiceDate: Date
    let goalText: String
    let durationSeconds: Int?
    let tags: [String]
    let notes: String?
}

struct CaptureContext {
    let kind: EntryKind
    let consentConfirmedAt: Date?
    let consentScope: ConsentScope?
    let captureProfile: CaptureProfile?

    static let practice = CaptureContext(
        kind: .practice,
        consentConfirmedAt: nil,
        consentScope: nil,
        captureProfile: nil
    )
}

@Model
final class LocalCourse {
    @Attribute(.unique) var id: String
    var title: String
    var roleInCourse: String

    init(id: String, title: String, roleInCourse: String) {
        self.id = id
        self.title = title
        self.roleInCourse = roleInCourse
    }
}

@Model
final class LocalPracticeEntry {
    @Attribute(.unique) var id: String
    var courseId: String
    var studentId: String
    var kindRaw: String
    var practiceDate: Date
    var goalText: String
    var durationSeconds: Int?
    var tagsCSV: String
    var notes: String?
    var statusRaw: String
    var consentConfirmedAt: Date?
    var consentScopeRaw: String?
    var captureProfileRaw: String?
    var updatedAt: Date
    var remoteUpdatedAt: Date?
    /// Optimistic-concurrency version returned by the command API.
    var serverVersion: Int?
    var deletedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \LocalArtifact.entry) var artifacts: [LocalArtifact]
    @Relationship(deleteRule: .cascade, inverse: \LocalFeedback.parentEntry) var feedback: [LocalFeedback]
    @Relationship(deleteRule: .cascade, inverse: \LocalCaptureMarker.entry) var captureMarkers: [LocalCaptureMarker]

    init(
        id: String,
        courseId: String,
        studentId: String,
        details: PracticeEntryDetails,
        status: EntryStatus,
        captureContext: CaptureContext = .practice
    ) {
        self.id = id
        self.courseId = courseId
        self.studentId = studentId
        self.kindRaw = captureContext.kind.rawValue
        self.practiceDate = details.practiceDate
        self.goalText = details.goalText
        self.durationSeconds = details.durationSeconds
        self.tagsCSV = encodeTags(details.tags)
        self.notes = details.notes
        self.statusRaw = status.rawValue
        self.consentConfirmedAt = captureContext.consentConfirmedAt
        self.consentScopeRaw = captureContext.consentScope?.rawValue
        self.captureProfileRaw = captureContext.captureProfile?.rawValue
        self.updatedAt = Date()
        self.remoteUpdatedAt = nil
        self.serverVersion = nil
        self.deletedAt = nil
        self.artifacts = []
        self.feedback = []
        self.captureMarkers = []
    }

    /// Records the version that a command of this device produced. `serverVersion` names the server copy
    /// on which the local content is based, so it never moves back and never skips a foreign change.
    func adoptServerVersion(_ version: Int?) {
        guard let version, version > serverVersion ?? 0 else { return }
        serverVersion = version
    }

    /// Uploads raise the version by one. A larger step means another device changed the entry in
    /// between: then the old version stays, and the next change is reported as a conflict.
    func adoptVersionAfterUpload(_ version: Int) {
        guard let serverVersion else {
            self.serverVersion = version
            return
        }
        if version == serverVersion + 1 { self.serverVersion = version }
    }

    var status: EntryStatus {
        get { EntryStatus(rawValue: statusRaw) ?? .draft }
        set { statusRaw = newValue.rawValue }
    }

    var kind: EntryKind {
        get { EntryKind(rawValue: kindRaw) ?? .practice }
        set { kindRaw = newValue.rawValue }
    }

    var consentScope: ConsentScope? {
        get {
            guard let consentScopeRaw else { return nil }
            return ConsentScope(rawValue: consentScopeRaw)
        }
        set { consentScopeRaw = newValue?.rawValue }
    }

    var captureProfile: CaptureProfile? {
        get {
            guard let captureProfileRaw else { return nil }
            return CaptureProfile(rawValue: captureProfileRaw)
        }
        set { captureProfileRaw = newValue?.rawValue }
    }

    var tags: [String] {
        get { decodeTags(tagsCSV) }
        set { tagsCSV = encodeTags(newValue) }
    }
}

private func encodeTags(_ tags: [String]) -> String {
    if let data = try? JSONEncoder().encode(tags),
       let json = String(data: data, encoding: .utf8) {
        return json
    }
    return tags.joined(separator: ",")
}

private func decodeTags(_ value: String) -> [String] {
    if let data = value.data(using: .utf8),
       let decoded = try? JSONDecoder().decode([String].self, from: data) {
        return decoded
    }
    // Backward-compatible CSV fallback: trim whitespace around each tag so that
    // Installed-alpha persisted-data migration boundary: predecessor tag values like "warmup, technique" decode as ["warmup", "technique"].
    // instead of ["warmup", " technique"].
    return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}
