import SwiftUI

// Feedback that was already written for a submission: from the server, and what is still on its way.

@MainActor
final class GivenFeedback: ObservableObject {
    typealias Fetch = @MainActor (_ cursor: String?) async throws -> PaginatedResponse<FeedbackResponse>

    /// Newest first.
    @Published private(set) var items: [FeedbackResponse] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String?
    @Published private(set) var nextCursor: String?
    private var generation = 0

    func reload(using fetch: Fetch) async {
        await load(cursor: nil, using: fetch)
    }

    func loadMore(using fetch: Fetch) async {
        guard let nextCursor, !isLoading else { return }
        await load(cursor: nextCursor, using: fetch)
    }

    private func load(cursor: String?, using fetch: Fetch) async {
        generation += 1
        let current = generation
        isLoading = true
        problem = nil
        defer { if current == generation { isLoading = false } }
        do {
            let page = try await fetch(cursor)
            guard current == generation else { return }
            let kept = cursor == nil ? [] : items
            let known = Set(kept.map(\.id))
            items = (kept + page.items.filter { !known.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
            nextCursor = page.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
        } catch {
            guard current == generation, !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { return }
            switch (error as? URLError)?.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                problem = String(localized: "You are offline. Earlier feedback is shown when you are connected again.")
            default:
                problem = String(localized: "Earlier feedback could not be loaded.")
            }
        }
    }
}

extension FeedbackResponse {
    var timelineMarks: [TimelineMark] {
        TimelineMark.lettered(markers.map { (id: $0.id, timeSeconds: $0.timeSeconds, note: $0.text) })
    }
}

/// One feedback with its teacher, date and marks. The caller supplies the playable marks.
struct GivenFeedbackView<Marks: View>: View {
    let teacherName: String
    let date: Date
    let status: FeedbackStatus
    let comment: String
    @ViewBuilder let marks: () -> Marks

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                Text(verbatim: teacherName).font(.headline).accessibilityAddTraits(.isHeader)
                Text(date, format: .dateTime.day().month(.wide).year())
                    .font(.footnote).foregroundStyle(AppTheme.soft)
                FeedbackStatusLabel(status: status)
            }
            Text(verbatim: comment)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            marks()
        }
    }
}
