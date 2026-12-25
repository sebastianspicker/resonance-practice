import AVKit
import SwiftUI

/// Plays one recording: timeline with marks, play button and time. The same for students and teachers.
struct RecordingPanel: View {
    let recordingID: String
    var isVideo = false
    let expectedDuration: TimeInterval
    @ObservedObject var player: RecordingPlayer
    var marks: [TimelineMark] = []
    /// Starts or pauses this recording.
    let toggle: () -> Void
    /// Moves within this recording without starting it.
    let seek: (TimeInterval) -> Void
    let playFrom: (TimeInterval) -> Void

    private var isCurrent: Bool { player.recordingID == recordingID }
    private var duration: TimeInterval { isCurrent && player.duration > 0 ? player.duration : expectedDuration }
    private var currentTime: TimeInterval { isCurrent ? player.currentTime : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isVideo, isCurrent, player.errorMessage == nil {
                VideoPlayer(player: player.player)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .background(Color.black)
            }
            RecordingTimeline(
                currentTime: currentTime,
                duration: duration,
                marks: marks,
                selectedMarkID: TimelineMark.current(in: marks, of: recordingID, player: player)?.id,
                onSeek: seek,
                onSelectMark: { playFrom(TimeInterval($0.timeSeconds)) }
            )
            HStack(spacing: AppTheme.Spacing.standard) {
                PlayButton(isPlaying: isCurrent && player.isPlaying, action: toggle)
                Text(verbatim: PlaybackTime.text(currentTime))
                    .font(.title2.weight(.bold).monospacedDigit())
                Text("of \(PlaybackTime.text(duration))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AppTheme.soft)
                if isCurrent, player.isLoading {
                    ProgressView().accessibilityLabel("Loading the recording")
                }
            }
            if isCurrent, let message = player.errorMessage {
                Notice(.problem, title: message) {
                    Button("Try again", action: player.retry).buttonStyle(.secondaryCompact)
                }
            }
        }
        .onChange(of: player.errorMessage) { _, message in
            if isCurrent, let message { AccessibilityNotification.Announcement(message).post() }
        }
    }
}

extension TimelineMark {
    /// Like in a score, a mark names the passage that begins with it, up to the next mark.
    @MainActor
    static func current(in marks: [TimelineMark], of recordingID: String, player: RecordingPlayer) -> TimelineMark? {
        guard player.recordingID == recordingID, player.isPlaying || player.currentTime > 0 else { return nil }
        return marks.last { TimeInterval($0.timeSeconds) <= player.currentTime + 0.1 }
    }
}
