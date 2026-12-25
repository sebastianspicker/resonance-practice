import Foundation

// Validates raw new-entry form fields and constructs the corresponding local draft.

enum NewEntryDraftField {
    case goal
    case duration
    case tags
}

enum NewEntryDraftValidationError: Error {
    case missingGoal
    case goalTooLong
    case invalidDuration
    case invalidTags

    var field: NewEntryDraftField {
        switch self {
        case .missingGoal, .goalTooLong: return .goal
        case .invalidDuration: return .duration
        case .invalidTags: return .tags
        }
    }

    var message: String {
        switch self {
        case .missingGoal: String(localized: "Write down a goal first.")
        case .goalTooLong: String(localized: "Shorten the goal to 10,000 characters.")
        case .invalidDuration: String(localized: "Enter minutes between 0 and 480.")
        case .invalidTags: String(localized: "Use at most 30 tags of at most 100 characters each.")
        }
    }
}

struct NewEntryDraft {
    let courseId: String
    let goalText: String
    let practiceDate: Date
    let durationMinutes: String
    let tags: String
    let entryKind: EntryKind
    let consentConfirmed: Bool
    let captureProfile: CaptureProfile

    var parsedTags: [String] {
        tags.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    func validate() throws {
        guard !goalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NewEntryDraftValidationError.missingGoal
        }
        guard goalText.utf16.count <= ServerLimits.maxCommentLength else {
            throw NewEntryDraftValidationError.goalTooLong
        }
        guard durationMinutes.isEmpty ||
            (Int(durationMinutes).map { (0...480).contains($0) } ?? false)
        else {
            throw NewEntryDraftValidationError.invalidDuration
        }
        // The server counts UTF-16 code units, and 30 tags of 100 each.
        guard parsedTags.count <= 30, parsedTags.allSatisfy({ $0.utf16.count <= 100 }) else {
            throw NewEntryDraftValidationError.invalidTags
        }
    }

    func makeEntry(studentId: String) -> LocalPracticeEntry {
        LocalPracticeEntry(
            id: UUID().uuidString,
            courseId: courseId,
            studentId: studentId,
            details: PracticeEntryDetails(
                practiceDate: practiceDate,
                goalText: goalText.trimmingCharacters(in: .whitespacesAndNewlines),
                durationSeconds: Int(durationMinutes).map { $0 * 60 },
                tags: parsedTags,
                notes: nil
            ),
            status: .draft,
            captureContext: CaptureContext(
                kind: entryKind,
                consentConfirmedAt: entryKind == .teachingLesson && consentConfirmed ? Date() : nil,
                consentScope: entryKind == .teachingLesson && consentConfirmed ? .privateCourseReview : nil,
                captureProfile: entryKind == .teachingLesson ? captureProfile : nil
            )
        )
    }
}
