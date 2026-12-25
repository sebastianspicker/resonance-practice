import Foundation
import SwiftData

// Keeps a teacher's unsent feedback until it is sent or discarded, whatever happens to the window.

@Model
final class LocalFeedbackDraft {
    /// Owner and entry, so that every teacher has one draft per submission.
    @Attribute(.unique) var key: String
    var ownerId: String
    var entryId: String
    var statusRaw: String?
    var commentsText: String
    var marksJSON: String
    var updatedAt: Date

    init(ownerId: String, entryId: String) {
        self.key = Self.key(ownerId: ownerId, entryId: entryId)
        self.ownerId = ownerId
        self.entryId = entryId
        self.statusRaw = nil
        self.commentsText = ""
        self.marksJSON = "[]"
        self.updatedAt = Date()
    }

    static func key(ownerId: String, entryId: String) -> String { "\(ownerId)\n\(entryId)" }
}

/// The editable content of a feedback draft.
struct FeedbackDraft: Equatable {
    struct Mark: Codable, Equatable {
        var time: String
        var text: String
        /// The recording the mark was placed in.
        var recordingID: String?
    }

    var status: FeedbackStatus?
    var commentsText = ""
    var marks: [Mark] = []

    var isEmpty: Bool {
        status == nil && commentsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && marks.allSatisfy {
                $0.recordingID == nil && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
    }
}

@MainActor
struct FeedbackDraftStore {
    let modelContext: ModelContext
    let ownerId: String

    func draft(entryId: String) -> FeedbackDraft? {
        guard let stored = stored(entryId: entryId) else { return nil }
        let marks = try? JSONDecoder().decode([FeedbackDraft.Mark].self, from: Data(stored.marksJSON.utf8))
        return FeedbackDraft(
            status: stored.statusRaw.flatMap(FeedbackStatus.init(rawValue:)),
            commentsText: stored.commentsText,
            marks: marks ?? []
        )
    }

    /// An empty draft is removed, so that a row marked "Draft" always has something in it.
    func save(_ draft: FeedbackDraft, entryId: String) throws {
        guard !draft.isEmpty else {
            try discard(entryId: entryId)
            return
        }
        let stored = stored(entryId: entryId) ?? {
            let new = LocalFeedbackDraft(ownerId: ownerId, entryId: entryId)
            modelContext.insert(new)
            return new
        }()
        stored.statusRaw = draft.status?.rawValue
        stored.commentsText = draft.commentsText
        stored.marksJSON = String(bytes: try JSONEncoder().encode(draft.marks), encoding: .utf8) ?? "[]"
        stored.updatedAt = Date()
        try modelContext.save()
    }

    func discard(entryId: String) throws {
        guard let stored = stored(entryId: entryId) else { return }
        modelContext.delete(stored)
        try modelContext.save()
    }

    private func stored(entryId: String) -> LocalFeedbackDraft? {
        let key = LocalFeedbackDraft.key(ownerId: ownerId, entryId: entryId)
        return try? modelContext.fetch(
            FetchDescriptor<LocalFeedbackDraft>(predicate: #Predicate { $0.key == key })
        ).first
    }
}
