import SwiftUI

/// Feedback of the teachers, newest first. Every mark plays its passage.
struct EntryFeedbackSection: View {
  let entry: LocalPracticeEntry
  let player: RecordingPlayer
  let isLoading: Bool
  let problem: String?
  let hasMore: Bool
  let showsMarksOnTimeline: (LocalFeedback) -> Bool
  let recording: (LocalFeedback) -> LocalArtifact?
  let play: (TimelineMark, LocalFeedback) -> Void
  let reload: () -> Void
  let loadMore: () -> Void

  private var feedback: [LocalFeedback] { entry.feedback.sorted { $0.createdAt > $1.createdAt } }

  var body: some View {
    if let problem {
      Notice(.information, title: problem) {
        Button("Try again", action: reload).buttonStyle(.secondaryCompact).disabled(isLoading)
      }
    }
    if feedback.isEmpty {
      if isLoading {
        ProgressView("Loading feedback").frame(maxWidth: .infinity)
      } else if problem == nil {
        Text("There is no feedback yet.").foregroundStyle(AppTheme.soft)
      }
    }
    ForEach(feedback) { item in
      VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
          Text(verbatim: item.teacherName).font(.headline).accessibilityAddTraits(.isHeader)
          Text(item.createdAt, format: .dateTime.day().month(.wide).year())
            .font(.footnote).foregroundStyle(AppTheme.soft)
          FeedbackStatusLabel(status: item.status)
        }
        Text(verbatim: item.commentsText)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
        marks(of: item)
      }
      .ruledSection()
    }
    if hasMore {
      Button("Load more feedback", action: loadMore).buttonStyle(.secondaryAction).disabled(isLoading)
    }
  }

  @ViewBuilder private func marks(of item: LocalFeedback) -> some View {
    let marks = item.timelineMarks
    if !marks.isEmpty {
      let artifact = recording(item)
      VStack(alignment: .leading, spacing: 0) {
        MarkList(
          marks: marks, recordingID: artifact?.id, player: player,
          isShown: showsMarksOnTimeline(item), play: { play($0, item) })
      }
    }
  }
}

extension LocalFeedback {
  var timelineMarks: [TimelineMark] {
    TimelineMark.lettered(markers.map { (id: $0.id, timeSeconds: $0.timeSeconds, note: $0.text) })
  }
}
