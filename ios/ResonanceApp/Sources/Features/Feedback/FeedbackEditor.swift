import Foundation
import SwiftData

// The feedback being written for one submission. Every change reaches the draft store.

/// Initial editor content supplied by capture builds.
struct FeedbackPrefill: Equatable {
    let status: FeedbackStatus
    let commentsText: String
    let markers: [MarkerDraft]
}

@MainActor
final class FeedbackEditor: ObservableObject {
    struct Mark: Identifiable, Equatable {
        let id = UUID()
        var time: String
        var text: String
        var recordingID: String?

        var seconds: Int? { MarkerDraft.parseTime(time) }
    }

    @Published var status: FeedbackStatus? { didSet { changed() } }
    @Published var comment = "" { didSet { changed() } }
    @Published var marks: [Mark] = [] { didSet { changed() } }
    /// Why the last save or send did not work.
    @Published private(set) var problem: String?

    /// A window that changes its layout opens the next editor before the last one has saved.
    private static weak var latest: FeedbackEditor?

    private var store: FeedbackDraftStore?
    private var entryID = ""
    private var isOpen = false
    private var isDirty = false
    private var saveTask: Task<Void, Never>?

    /// Without a store nothing is kept, as in capture builds.
    func open(entry: ReviewQueueEntry, store: FeedbackDraftStore?, prefill: FeedbackPrefill?) {
        guard !isOpen else { return }
        isOpen = true
        Self.latest?.flush()
        Self.latest = self
        entryID = entry.id
        if let prefill {
            status = prefill.status
            comment = prefill.commentsText
            marks = prefill.markers.map {
                Mark(time: $0.time, text: $0.text, recordingID: entry.artifacts.first?.id)
            }
        } else if let draft = store?.draft(entryId: entry.id) {
            status = draft.status
            comment = draft.commentsText
            marks = draft.marks.map { Mark(time: $0.time, text: $0.text, recordingID: $0.recordingID) }
        }
        self.store = store
        isDirty = false
    }

    var draft: FeedbackDraft {
        FeedbackDraft(
            status: status, commentsText: comment,
            marks: marks.map { .init(time: $0.time, text: $0.text, recordingID: $0.recordingID) }
        )
    }

    var hasDraft: Bool { !draft.isEmpty }

    /// Counted like the server counts it.
    var commentLength: Int { comment.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count }

    /// The server refuses feedback without a comment for good.
    var canSend: Bool { status != nil && (1...ServerLimits.maxCommentLength).contains(commentLength) }

    // MARK: - Marks

    /// Time order, which is also the order of the letters. A time that cannot be read goes last.
    var orderedMarks: [Mark] {
        marks.enumerated()
            .sorted { ($0.element.seconds ?? .max, $0.offset) < ($1.element.seconds ?? .max, $1.offset) }
            .map(\.element)
    }

    func letter(for mark: Mark) -> String {
        RehearsalLetter.letter(at: orderedMarks.firstIndex { $0.id == mark.id } ?? 0)
    }

    /// The marks that stand on the timeline of one recording.
    func timelineMarks(recordingID: String) -> [TimelineMark] {
        orderedMarks.enumerated().compactMap { index, mark in
            guard mark.recordingID == nil || mark.recordingID == recordingID, let seconds = mark.seconds else {
                return nil
            }
            return TimelineMark(
                id: mark.id.uuidString, letter: RehearsalLetter.letter(at: index), timeSeconds: seconds,
                note: mark.text
            )
        }
    }

    /// One feedback item is about one recording, so its marks come from one recording.
    var markedRecordingID: String? { marks.compactMap(\.recordingID).first }

    @discardableResult
    func addMark(at time: TimeInterval, recordingID: String) -> Mark {
        let seconds = max(0, Int(time))
        // Minutes may exceed 59 here, because a mark time is read as minutes and seconds.
        let mark = Mark(time: String(format: "%d:%02d", seconds / 60, seconds % 60), text: "", recordingID: recordingID)
        marks.append(mark)
        return mark
    }

    func removeMark(_ id: UUID) {
        marks.removeAll { $0.id == id }
    }

    // MARK: - Saving and sending

    func flush() {
        saveTask?.cancel()
        guard isDirty, let store else { return }
        do {
            try store.save(draft, entryId: entryID)
            isDirty = false
        } catch {
            problem = String(localized: "The draft could not be saved on this device.")
        }
    }

    func discard() {
        status = nil
        comment = ""
        marks = []
        problem = nil
        flush()
    }

    /// Queues the feedback and drops the draft. False leaves everything as it was, with the reason.
    func send(
        entry: ReviewQueueEntry, teacherName: String, modelContext: ModelContext, syncManager: SyncManager
    ) -> Bool {
        guard let status, canSend else { return false }
        let operation = FeedbackDraftQueueOperation(
            entry: entry, teacherName: teacherName, status: status, commentsText: comment,
            markers: orderedMarks.map { MarkerDraft(time: $0.time, text: $0.text) },
            recordingID: markedRecordingID
        )
        do {
            try operation.persist(in: modelContext, syncManager: syncManager)
        } catch {
            problem = ErrorText.message(for: error)
            return false
        }
        discard()
        return true
    }

    private func changed() {
        guard store != nil else { return }
        isDirty = true
        problem = nil
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.flush()
        }
    }
}
