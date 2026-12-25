import SwiftUI

// The list of submissions with its tabs and everything it says while there is nothing to list.

struct ReviewQueueList: View {
    @ObservedObject var model: ReviewQueueModel
    @Binding var status: ReviewQueueStatus
    let outbox: ReviewOutbox
    let highlightsSelection: Bool
    let refresh: () async -> Void
    let loadMore: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            SectionRule()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppTheme.paper)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            Picker("Submissions", selection: $status) {
                Text("To review").tag(ReviewQueueStatus.submitted)
                Text("Reviewed").tag(ReviewQueueStatus.reviewed)
            }
            .pickerStyle(.segmented)
            HStack {
                Text(verbatim: countText)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.soft)
                Spacer(minLength: AppTheme.Spacing.small)
                if model.isRefreshing { ProgressView().accessibilityLabel("Loading submissions") }
                Button { Task { await refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(minWidth: AppTheme.minimumTarget, minHeight: AppTheme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isRefreshing)
                .accessibilityLabel("Refresh submissions")
            }
        }
        .padding(.horizontal, AppTheme.Spacing.standard)
        .padding(.top, AppTheme.Spacing.small)
    }

    /// Says no more than what is loaded.
    private var countText: String {
        guard model.phase == .loaded || !model.entries.isEmpty else { return "" }
        let count = status == .submitted
            ? model.entries.filter(outbox.needsAnswer).count
            : model.entries.count
        if model.hasMore { return String(localized: "\(count) submissions loaded, there are more") }
        return String(localized: "\(count) submissions")
    }

    @ViewBuilder private var content: some View {
        if model.entries.isEmpty {
            ScrollView { emptyState.padding(AppTheme.Spacing.standard) }
                .refreshable { await refresh() }
        } else {
            List {
                if let problem {
                    Notice(.problem, title: problem.title, message: problem.message) { retryButton }
                        .listRowBackground(Color.clear)
                }
                ForEach(model.entries) { entry in
                    row(entry)
                }
                if model.hasMore { moreButton }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await refresh() }
        }
    }

    /// Set while the latest load did not work.
    private var problem: (title: String, message: String)? {
        switch model.phase {
        case .offline:
            (String(localized: "You are offline"), String(localized: "Connect to the internet and try again."))
        case let .failed(message):
            (String(localized: "Submissions could not be loaded"), message)
        case .loading, .loaded:
            nil
        }
    }

    @ViewBuilder private var emptyState: some View {
        if let problem {
            Notice(.problem, title: problem.title, message: problem.message) { retryButton }
        } else if model.phase == .loading {
            ProgressView("Loading submissions").frame(maxWidth: .infinity)
        } else if status == .reviewed {
            ContentUnavailableView(
                "No reviewed submissions", systemImage: "checkmark.circle",
                description: Text("Submissions you have answered appear here."))
        } else {
            ContentUnavailableView(
                "Nothing to review", systemImage: "checkmark.circle",
                description: Text("New submissions appear here."))
        }
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.secondaryCompact)
            .disabled(model.isRefreshing)
    }

    private var moreButton: some View {
        HStack {
            if model.isLoadingMore {
                ProgressView("Loading more submissions").frame(maxWidth: .infinity)
            } else {
                Button("Load more submissions") { Task { await loadMore() } }
                    .buttonStyle(.secondaryAction)
                    .disabled(model.isRefreshing)
            }
        }
        .listRowBackground(Color.clear)
    }

    private func row(_ entry: ReviewQueueEntry) -> some View {
        let isSelected = highlightsSelection && model.selection?.id == entry.id
        return Button {
            model.lastAnswered = nil
            model.selection = entry
        } label: {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                Text(verbatim: entry.studentName).font(.headline)
                Text(verbatim: entry.goalText).font(.subheadline)
                Text(verbatim: entry.dateAndLength)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(AppTheme.soft)
                states(entry)
            }
            .foregroundStyle(AppTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, AppTheme.Spacing.tight)
            .frame(maxWidth: .infinity, minHeight: AppTheme.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? AppTheme.ground : Color.clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func states(_ entry: ReviewQueueEntry) -> some View {
        switch outbox.deletions[entry.id] {
        case .waiting:
            stateLabel("Being deleted", symbol: "trash", color: AppTheme.waiting)
        case .failed:
            stateLabel("Not deleted", symbol: "exclamationmark.triangle.fill", color: AppTheme.alert)
        case nil:
            switch outbox.delivery(for: entry) {
            case .waiting: StatusLabel(status: .queued)
            case .failed: StatusLabel(status: .failed)
            case .sent where status == .submitted:
                stateLabel("Feedback sent", symbol: "checkmark.circle", color: AppTheme.reviewed)
            case .sent, nil: EmptyView()
            }
            if outbox.drafts.contains(entry.id) { StatusLabel(status: .draft) }
        }
    }

    private func stateLabel(_ title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
    }
}

extension ReviewQueueEntry {
    var recordingLength: Int { artifacts.reduce(0) { $0 + $1.durationSeconds } }

    var dateAndLength: String {
        let date = practiceDate.formatted(date: .abbreviated, time: .omitted)
        guard recordingLength > 0 else { return date }
        return String(localized: "\(date), \(PlaybackTime.text(recordingLength))")
    }
}
