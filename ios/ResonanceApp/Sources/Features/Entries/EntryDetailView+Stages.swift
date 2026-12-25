import SwiftUI

// What each step of an entry shows, and its actions in the bar below.

extension EntryDetailView {
  var courseTitle: String { entryCourses.first?.title ?? String(localized: "Your course") }

  /// Queued work decides before the chosen step does: a waiting submission is no draft to work on.
  var shownStage: PracticeEntryStage {
    submissionProgress != nil && practiceStage != .details ? .receipt : practiceStage
  }

  // MARK: - Record

  @ViewBuilder var recordContent: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
      Text("Your goal").font(.subheadline).foregroundStyle(AppTheme.soft)
      Text(verbatim: entry.goalText)
        .font(.title2.weight(.bold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
    }
    if entry.kind == .practice {
      RecordingMeter(recorder: recorder)
    } else {
      LessonCaptureSetup(
        entry: entry, profile: captureProfileSelection, confirmConsent: confirmPrivateCourseReviewConsent)
    }
  }

  @ViewBuilder var recordActions: some View {
    if recorder.isRecording {
      Button("Stop and save", systemImage: "stop.fill") { stopGuidedRecording(replacing: true) }
        .buttonStyle(.primaryAction)
        .accessibilityIdentifier("practice.stop-recording")
      if retakenArtifactID != nil {
        FootNote("“Stop and save” replaces the earlier recording. If this one is interrupted, both are kept.")
      }
    } else {
      if entry.kind == .practice {
        Button(action: requestGuidedRecording) {
          Label {
            Text(isRequestingMicrophone ? "Preparing the microphone" : "Start recording")
          } icon: {
            Image(systemName: "circle.fill").foregroundStyle(AppTheme.recordDot)
          }
        }
        .buttonStyle(.primaryAction)
        .disabled(!canEditPractice || isRequestingMicrophone)
        .accessibilityIdentifier("practice.record")
      } else {
        Button("Film lesson", systemImage: "video.fill") { showCameraCapture = true }
          .buttonStyle(.primaryAction)
          .disabled(!canEditPractice || isImportingVideo || !hasTeachingLessonConsent())
        Menu {
          Button("From Photos", systemImage: "photo") { importSource = .photos }
          Button("From Files", systemImage: "folder") { importSource = .files }
        } label: {
          if isImportingVideo {
            Label { Text("Preparing the video") } icon: { ProgressView() }
          } else {
            Text("Import video")
          }
        }
        .menuStyle(.button)
        .buttonStyle(.secondaryAction)
        .disabled(!canEditPractice || isImportingVideo || !hasTeachingLessonConsent())
      }
      if !entry.artifacts.isEmpty {
        Button("Continue with the saved recording", action: continueWithSavedRecording)
          .buttonStyle(.secondaryAction)
      }
    }
    FootNote("Saved on this device, even without a connection. Only you can see it until you submit.")
  }

  // MARK: - Reflect

  @ViewBuilder var reflectContent: some View {
    recordings
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      Text("What did you notice?")
        .font(.title2.weight(.bold))
        .accessibilityAddTraits(.isHeader)
      TextField("Optional", text: $reflectionText, axis: .vertical)
        .lineLimit(4...12)
        .focused($reflectionFocused)
        .outlinedField()
        .disabled(!canEditPractice)
        .accessibilityLabel("Your reflection, optional")
        .accessibilityIdentifier("practice.reflection")
      if let reflectionError {
        Label { Text(verbatim: reflectionError) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
          .font(.footnote.weight(.semibold))
          .foregroundStyle(AppTheme.alert)
      }
    }
    entryFacts
  }

  @ViewBuilder var reflectActions: some View {
    Button("Continue to submission", action: reviewPractice)
      .buttonStyle(.primaryAction)
      .disabled(entry.artifacts.isEmpty || !canEditPractice)
      .accessibilityIdentifier("practice.review")
    Button("Keep as draft", action: keepPracticeDraft).buttonStyle(.secondaryAction)
  }

  // MARK: - Check

  @ViewBuilder var checkContent: some View {
    Text("Ready to submit?").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
    goalAndDate
    recordings
    reflectionSection
    entryFacts
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      SectionHeading("After you submit")
      Text("The teachers of \(courseTitle) can see and hear this entry. You can no longer change or delete it.")
        .fixedSize(horizontal: false, vertical: true)
      if entry.kind == .teachingLesson {
        Text("You can still withdraw a video later.").fixedSize(horizontal: false, vertical: true)
      }
    }
    .ruledSection()
  }

  @ViewBuilder var checkActions: some View {
    Button("Submit", action: submitEntry)
      .buttonStyle(.primaryAction)
      .disabled(!canEditPractice)
      .accessibilityIdentifier("practice.submit")
    Button("Keep as draft", action: keepPracticeDraft).buttonStyle(.secondaryAction)
    if !networkMonitor.isOnline {
      FootNote("You are offline. The entry is sent as soon as there is a connection.")
    }
  }

  // MARK: - Receipt

  @ViewBuilder var receiptContent: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      Image(systemName: deliveryState.symbol)
        .font(.largeTitle.weight(.semibold))
        .foregroundStyle(deliveryState.color)
        .accessibilityHidden(true)
      Text(verbatim: deliveryState.title)
        .font(.largeTitle.weight(.bold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("practice.delivery-state")
      Text(verbatim: deliveryExplanation).fixedSize(horizontal: false, vertical: true)
    }
    goalAndDate
    recordings
    reflectionSection
  }

  @ViewBuilder var receiptActions: some View {
    switch deliveryState {
    case .failed:
      Button("Try again", action: syncManager.retryFailedItems).buttonStyle(.primaryAction)
      Button("Back to draft", action: returnToDraft).buttonStyle(.secondaryAction)
    case .queued, .sending:
      Button("Done", action: finishPractice).buttonStyle(.primaryAction)
      Button("Back to draft", action: returnToDraft).buttonStyle(.secondaryAction)
    case .unqueued:
      Button("Continue to submission") { practiceStage = .check }.buttonStyle(.primaryAction)
    case .submitted, .reviewed:
      Button("Done", action: finishPractice).buttonStyle(.primaryAction)
    }
  }

  private var deliveryExplanation: String {
    switch deliveryState {
    case .submitted:
      String(localized: "The teachers of \(courseTitle) can see it now. Their feedback appears in this entry.")
    case .reviewed: String(localized: "Your feedback is ready.")
    case .queued: String(localized: "Your teachers cannot see it yet. It is sent as soon as there is a connection.")
    case .sending: String(localized: "Your teachers cannot see it yet. Keep Resonance open until everything is sent.")
    case .unqueued: String(localized: "Your teachers cannot see it.")
    case .failed: SyncErrorText.message(for: failedItem?.lastError)
    }
  }

  // MARK: - Details and feedback

  @ViewBuilder var detailsContent: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
      StatusLabel(status: entry.status.studentLifecycle(isRemoteBacked: true))
      goalAndDate
    }
    recordings
    EntryFeedbackSection(
      entry: entry, player: player, isLoading: isLoadingFeedback, problem: feedbackProblem,
      hasMore: hasMoreFeedback, showsMarksOnTimeline: { timelineFeedback(for: recording(for: $0))?.id == $0.id },
      recording: recording(for:),
      play: { mark, feedback in
        shownMarks = .feedback(feedback.id)
        if let artifact = recording(for: feedback) { play(artifact, from: TimeInterval(mark.timeSeconds)) }
      },
      reload: { Task { await refreshFeedback() } }, loadMore: loadMoreFeedback)
    reflectionSection
    entryFacts
  }

  // MARK: - Parts used by several steps

  private var goalAndDate: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
      Text(verbatim: entry.goalText)
        .font(.title2.weight(.bold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      Text(entry.practiceDate, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
        .font(.subheadline)
        .foregroundStyle(AppTheme.soft)
    }
  }

  @ViewBuilder private var reflectionSection: some View {
    if let notes = entry.notes, !notes.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
        SectionHeading("Your reflection")
        Text(verbatim: notes).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      }
      .ruledSection()
    }
  }

  @ViewBuilder private var entryFacts: some View {
    if entry.durationSeconds != nil || !entry.tags.isEmpty {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
        if let duration = entry.durationSeconds {
          LabeledContent("Practice time") {
            Text(Duration.seconds(duration), format: .units(allowed: [.hours, .minutes], width: .wide))
          }
        }
        if !entry.tags.isEmpty {
          LabeledContent("Tags") { Text(verbatim: entry.tags.joined(separator: ", ")) }
        }
      }
      .ruledSection()
    }
  }

  @ViewBuilder private var recordings: some View {
    if entry.artifacts.isEmpty {
      Text(entry.status == .draft ? "There is no recording yet." : "This entry has no recording any more.")
        .foregroundStyle(AppTheme.soft)
    }
    ForEach(orderedArtifacts) { artifact in
      EntryRecording(
        artifact: artifact, number: orderedArtifacts.count > 1 ? number(of: artifact) : nil, player: player,
        marks: timelineMarks(for: artifact), ownMarks: ownMarks(for: artifact),
        failure: failureMessage(for: artifact),
        transfer: entry.status == .draft ? transferStatus(of: artifact) : nil,
        actions: canEditPractice
          ? .init(
            retry: { syncManager.retryRecording(artifact) }, retake: { retake(artifact) },
            remove: { recordingToRemove = artifact }) : nil,
        withdraw: canWithdraw(artifact) ? { recordingToRemove = artifact } : nil,
        toggle: { togglePlayback(for: artifact) },
        seek: { seek(artifact, to: $0) },
        playFrom: { play(artifact, from: $0) },
        playOwnMark: { mark in
          shownMarks = .own
          play(artifact, from: TimeInterval(mark.timeSeconds))
        })
    }
  }

  private func number(of artifact: LocalArtifact) -> Int {
    (orderedArtifacts.firstIndex { $0.id == artifact.id } ?? 0) + 1
  }
}

extension PracticeEntryStage {
  /// Place in the three-step bar. A submitted entry has left the flow.
  var step: PracticeStep? {
    switch self {
    case .record, .reflect: .record
    case .check: .submit
    case .receipt, .details: nil
    }
  }
}

extension PracticeDeliveryState {
  var symbol: String {
    switch self {
    case .unqueued: "pencil"
    case .queued: "clock"
    case .sending: "arrow.up.circle"
    case .failed: "exclamationmark.triangle.fill"
    case .submitted, .reviewed: "checkmark.circle.fill"
    }
  }

  var color: Color {
    switch self {
    case .unqueued: AppTheme.soft
    case .queued, .sending: AppTheme.waiting
    case .failed: AppTheme.alert
    case .submitted: AppTheme.ink
    case .reviewed: AppTheme.reviewed
    }
  }
}
