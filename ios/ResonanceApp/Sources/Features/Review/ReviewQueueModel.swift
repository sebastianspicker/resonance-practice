import Foundation

// The list of submissions of one course and tab, shared by both teacher layouts.

extension ReviewQueueEntry: Identifiable {}
extension ArtifactResponse: Identifiable {}

@MainActor
final class ReviewQueueModel: ObservableObject {
    struct Scope: Hashable {
        let courseID: String
        let status: ReviewQueueStatus
    }

    /// Outcome of the latest load. A failed load keeps the list that was there before.
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
        case offline
    }

    typealias Fetch = @MainActor (Scope, _ cursor: String?) async throws -> PaginatedResponse<ReviewQueueEntry>

    @Published private(set) var entries: [ReviewQueueEntry]
    @Published private(set) var phase: Phase
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasMore = false
    @Published var selection: ReviewQueueEntry?
    /// The entry that feedback was just written for, so that the next one can confirm it.
    @Published var lastAnswered: ReviewQueueEntry?

    /// A fixed list for capture builds, which never load.
    private let isFixed: Bool
    private(set) var scope: Scope?
    private var nextCursor: String? { didSet { hasMore = nextCursor != nil } }
    /// Answers that belong to an earlier course, tab or load are dropped.
    private var generation = 0

    init(fixedEntries: [ReviewQueueEntry]? = nil) {
        isFixed = fixedEntries != nil
        entries = fixedEntries ?? []
        phase = fixedEntries == nil ? .loading : .loaded
    }

    /// Another course or tab starts with an empty list and no selection.
    func show(_ newScope: Scope) {
        guard newScope != scope else { return }
        let isFirst = scope == nil
        scope = newScope
        guard !isFirst, !isFixed else { return }
        generation += 1
        entries = []
        nextCursor = nil
        selection = nil
        lastAnswered = nil
        phase = .loading
        isRefreshing = false
    }

    /// Reloads as many pages as are shown, and replaces the list only when all of them have arrived.
    func refresh(using fetch: Fetch) async {
        guard !isFixed, let scope else { return }
        generation += 1
        let current = generation
        isRefreshing = true
        defer { if current == generation { isRefreshing = false } }
        do {
            var items: [ReviewQueueEntry] = []
            var cursor: String?
            repeat {
                let page = try await fetch(scope, cursor)
                try Task.checkCancellation()
                guard current == generation else { return }
                items = Self.appending(page.items, to: items)
                cursor = page.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
            } while cursor != nil && items.count < entries.count
            ReviewEntryNames.remember(items)
            entries = items
            nextCursor = cursor
            phase = .loaded
            if let selected = selection, let fresh = items.first(where: { $0.id == selected.id }) {
                selection = fresh
            }
        } catch {
            guard current == generation else { return }
            fail(error)
        }
    }

    func loadMore(using fetch: Fetch) async {
        guard let scope, let cursor = nextCursor, !isLoadingMore, !isRefreshing else { return }
        let current = generation
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await fetch(scope, cursor)
            guard current == generation, cursor == nextCursor else { return }
            ReviewEntryNames.remember(page.items)
            entries = Self.appending(page.items, to: entries)
            nextCursor = page.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
            phase = .loaded
        } catch {
            guard current == generation else { return }
            fail(error)
        }
    }

    func remove(_ ids: Set<String>) {
        entries.removeAll { ids.contains($0.id) }
        if let selected = selection, ids.contains(selected.id) { selection = nil }
    }

    /// The entry before (-1) or after (+1) the selected one.
    func step(_ offset: Int) {
        guard let selected = selection, let index = entries.firstIndex(where: { $0.id == selected.id }),
              entries.indices.contains(index + offset) else { return }
        lastAnswered = nil
        selection = entries[index + offset]
    }

    /// The next entry in list order, wrapping around, that still waits for an answer.
    func next(after entry: ReviewQueueEntry, where needsAnswer: (ReviewQueueEntry) -> Bool) -> ReviewQueueEntry? {
        let index = entries.firstIndex { $0.id == entry.id } ?? -1
        let rotated = entries.dropFirst(index + 1) + entries.prefix(max(index, 0))
        return rotated.first { $0.id != entry.id && needsAnswer($0) }
    }

    private func fail(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: phase = .offline
        default: phase = .failed(ErrorText.message(for: error))
        }
    }

    private static func appending(
        _ page: [ReviewQueueEntry], to items: [ReviewQueueEntry]
    ) -> [ReviewQueueEntry] {
        let known = Set(items.map(\.id))
        return items + page.filter { !known.contains($0.id) }
    }
}

/// Teachers hold no local copy of the entries they answer. This remembers, while the app runs, whose
/// work an ID stands for, so that the transfer status can name it.
@MainActor
enum ReviewEntryNames {
    private static var names: [String: String] = [:]

    static func remember(_ entries: [ReviewQueueEntry]) {
        for entry in entries {
            let name = "\(entry.studentName): \(entry.goalText)"
            for id in [entry.id] + entry.artifacts.map(\.id) { names[id] = name }
        }
    }

    static func name(for id: String) -> String? { names[id] }
}

/// What this device still has in hand for the listed submissions.
struct ReviewOutbox {
    /// `queued` marks feedback that capture builds show as waiting, without a queue item.
    @MainActor
    static func current(
        items: [SyncQueueItem], written: [LocalFeedback], ownerId: String, queued: Set<String>,
        drafts: Set<String> = []
    ) -> ReviewOutbox {
        var feedback = OutboxSummary.feedback(in: items, written: written, ownerId: ownerId)
        for id in queued { feedback[id] = .waiting }
        return ReviewOutbox(
            feedback: feedback, deletions: OutboxSummary.deletions(in: items, ownerId: ownerId), drafts: drafts
        )
    }

    var feedback: [String: FeedbackDelivery] = [:]
    var deletions: [String: DeliveryProgress] = [:]
    var drafts: Set<String> = []

    /// Feedback is stored for the entry or for one of its recordings. The worst state wins.
    func delivery(for entry: ReviewQueueEntry) -> FeedbackDelivery? {
        let states = ([entry.id] + entry.artifacts.map(\.id)).compactMap { feedback[$0] }
        if states.contains(.failed) { return .failed }
        if states.contains(.waiting) { return .waiting }
        return states.first
    }

    func needsAnswer(_ entry: ReviewQueueEntry) -> Bool {
        delivery(for: entry) == nil && deletions[entry.id] == nil
    }
}
