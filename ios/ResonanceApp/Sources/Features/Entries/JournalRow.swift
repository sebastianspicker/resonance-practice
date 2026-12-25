import SwiftUI

/// One entry in the journal: goal, time, state, and what there is to hear or read.
struct JournalRow: View {
    let entry: LocalPracticeEntry
    let status: LifecycleStatus

    private var recordedSeconds: Int { entry.artifacts.reduce(0) { $0 + $1.durationSeconds } }
    private var markCount: Int {
        entry.status == .reviewed ? entry.feedback.reduce(0) { $0 + $1.markers.count } : 0
    }

    var body: some View {
        NavigationLink(value: entry.id) {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.medium) {
                        goal
                        Spacer(minLength: 0)
                        time
                    }
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                        goal
                        time
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AppTheme.Spacing.medium) {
                        StatusLabel(status: status)
                        Spacer(minLength: 0)
                        details
                    }
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                        StatusLabel(status: status)
                        details
                    }
                }
            }
            .padding(.vertical, AppTheme.Spacing.small)
            .frame(minHeight: AppTheme.minimumTarget, alignment: .leading)
        }
        .accessibilityHint("Opens this entry")
    }

    private var goal: some View {
        Text(verbatim: entry.goalText)
            .font(.headline)
            .foregroundStyle(AppTheme.ink)
            .lineLimit(3)
    }

    // The section heading shows the day; VoiceOver hears it with every row.
    private var time: some View {
        Text(entry.practiceDate, format: .dateTime.hour().minute())
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(AppTheme.soft)
            .accessibilityLabel(Text(entry.practiceDate, format: .dateTime.day().month(.wide).hour().minute()))
    }

    private var details: some View {
        HStack(spacing: AppTheme.Spacing.medium) {
            if markCount > 0 { Text("\(markCount) marks") }
            if recordedSeconds > 0 {
                Text(verbatim: PlaybackTime.text(recordedSeconds))
                    .accessibilityLabel("Recording length \(PlaybackTime.text(recordedSeconds))")
            }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(AppTheme.soft)
    }
}
