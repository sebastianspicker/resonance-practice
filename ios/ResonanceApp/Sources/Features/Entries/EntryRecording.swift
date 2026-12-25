import SwiftUI

// Parts of the entry screen that deal with sound and video.

/// Time and real input level of a running recording. Nothing moves unless the microphone hears something.
struct RecordingMeter: View {
  @ObservedObject var recorder: AudioRecorder
  @ScaledMetric(relativeTo: .largeTitle) private var timeSize = 88

  private var time: String { PlaybackTime.text(recorder.isRecording ? recorder.duration : 0) }

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      Label {
        Text(recorder.isRecording ? "Recording now" : "Ready to record")
      } icon: {
        Image(systemName: recorder.isRecording ? "circle.fill" : "circle")
      }
      .font(.body.weight(.semibold))
      .foregroundStyle(recorder.isRecording ? AppTheme.alert : AppTheme.soft)
      Text(verbatim: time)
        .font(.system(size: timeSize, weight: .bold).monospacedDigit())
        .minimumScaleFactor(0.4)
        .lineLimit(1)
        .accessibilityLabel("Recording time")
        .accessibilityValue(Text(verbatim: time))
        .accessibilityAddTraits(.updatesFrequently)
      MicrophoneLevelMeter(level: recorder.averageLevel, isRecording: recorder.isRecording)
      Text("Microphone level").font(.footnote).foregroundStyle(AppTheme.soft).accessibilityHidden(true)
    }
    .padding(.top, AppTheme.Spacing.large)
  }
}

/// What a student settles before a lesson is filmed: everyone's consent and the camera position.
struct LessonCaptureSetup: View {
  let entry: LocalPracticeEntry
  @Binding var profile: CaptureProfile
  let confirmConsent: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
      SectionHeading("Consent")
      if let date = entry.consentConfirmedAt, entry.consentScope != nil {
        Label("Confirmed on \(date.formatted(date: .long, time: .omitted))", systemImage: "checkmark.circle.fill")
          .font(.body.weight(.semibold))
      } else {
        Text("Everyone who can be seen or heard agrees to a video that only the teachers of this course review. For minors, a parent or guardian has agreed.")
          .fixedSize(horizontal: false, vertical: true)
        Button("Everyone agrees", action: confirmConsent).buttonStyle(.secondaryAction)
      }
    }
    .ruledSection()
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      Picker("Camera view", selection: $profile) {
        ForEach(CaptureProfile.allCases) { Text(verbatim: $0.label).tag($0) }
      }
      .pickerStyle(.navigationLink)
    }
    .ruledSection()
  }
}

/// One recording of the student with its transfer state, marks and the ways out when something fails.
struct EntryRecording: View {
  struct Actions {
    let retry: () -> Void
    let retake: () -> Void
    let remove: () -> Void
  }

  let artifact: LocalArtifact
  let number: Int?
  let player: RecordingPlayer
  let marks: [TimelineMark]
  let ownMarks: [TimelineMark]
  let failure: String?
  /// Nil once the whole entry has arrived.
  let transfer: LifecycleStatus?
  /// Nil when the entry can no longer be changed.
  let actions: Actions?
  /// Set for a video that was submitted.
  let withdraw: (() -> Void)?
  let toggle: () -> Void
  let seek: (TimeInterval) -> Void
  let playFrom: (TimeInterval) -> Void
  let playOwnMark: (TimelineMark) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
      HStack(alignment: .firstTextBaseline) {
        title.font(.headline).accessibilityAddTraits(.isHeader)
        Spacer(minLength: AppTheme.Spacing.small)
        if let transfer { StatusLabel(status: transfer) }
        if let actions { menu(actions) }
      }
      RecordingPanel(
        recordingID: artifact.id, isVideo: artifact.type == .video,
        expectedDuration: TimeInterval(artifact.durationSeconds), player: player, marks: marks,
        toggle: toggle, seek: seek, playFrom: playFrom)
      if let failure {
        Notice(.problem, title: String(localized: "Recording not sent"), message: failure) {
          if let actions {
            ViewThatFits(in: .horizontal) {
              HStack { failureActions(actions) }
              VStack(alignment: .leading) { failureActions(actions) }
            }
          }
        }
      }
      if let withdraw {
        Button("Withdraw video", role: .destructive, action: withdraw).buttonStyle(.destructiveAction)
      }
      if !ownMarks.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          Text("Your marks").font(.subheadline).foregroundStyle(AppTheme.soft)
          MarkList(marks: ownMarks, recordingID: artifact.id, player: player, isShown: marks == ownMarks, play: playOwnMark)
        }
      }
    }
    .ruledSection()
  }

  private var title: Text {
    switch (artifact.type, number) {
    case (.audio, nil): Text("Recording")
    case let (.audio, number?): Text("Recording \(number)")
    case (.video, nil): Text("Video")
    case let (.video, number?): Text("Video \(number)")
    }
  }

  private func menu(_ actions: Actions) -> some View {
    Menu {
      if artifact.type == .audio {
        Button("Record again", systemImage: "arrow.counterclockwise", action: actions.retake)
      }
      Button("Remove recording", systemImage: "trash", role: .destructive, action: actions.remove)
    } label: {
      Image(systemName: "ellipsis").frame(minWidth: AppTheme.minimumTarget, minHeight: AppTheme.minimumTarget)
    }
    .accessibilityLabel("Recording actions")
  }

  @ViewBuilder private func failureActions(_ actions: Actions) -> some View {
    Button("Try again", action: actions.retry).buttonStyle(.primaryCompact)
    Button("Remove recording", action: actions.remove).buttonStyle(.secondaryCompact)
  }
}

/// Marks as a list. The one whose passage is playing is highlighted.
struct MarkList: View {
  let marks: [TimelineMark]
  let recordingID: String?
  @ObservedObject var player: RecordingPlayer
  /// Whether the timeline shows these marks. Letters repeat in every list, so only one is highlighted.
  let isShown: Bool
  let play: (TimelineMark) -> Void

  var body: some View {
    let current = isShown ? recordingID.flatMap { TimelineMark.current(in: marks, of: $0, player: player) } : nil
    ForEach(marks) { mark in
      MarkedNote(mark: mark, isSelected: mark.id == current?.id, play: recordingID == nil ? nil : { play(mark) })
      if mark.id != marks.last?.id { SectionRule() }
    }
  }
}
