// AVFoundation re-exports the AVFAudio symbols used here; the analyzer does not attribute them.
// swiftlint:disable:next unused_import
import AVFoundation

extension EntryDetailView {
  /// Queued work of this entry's submission, or nil while it is a draft to work on.
  var submissionProgress: DeliveryProgress? {
    OutboxSummary.submissions(in: queueItems, ownerId: entry.studentId)[entry.id]
  }

  var canEditPractice: Bool {
    entry.status == .draft && submissionProgress == nil && authManager.session?.userId == entry.studentId
  }

  var deliveryState: PracticeDeliveryState {
    PracticeDeliveryState.resolve(
      status: entry.status, submission: submissionProgress,
      hasFailedRecording: entry.artifacts.contains { $0.uploadState == .failed }, isOnline: networkMonitor.isOnline)
  }

  /// The failed work that holds this entry back: a recording first, because the submission waits for it.
  var failedItem: SyncQueueItem? {
    let artifactIDs = Set(entry.artifacts.map(\.id))
    let failed = queueItems.filter { $0.queueStatus == .failed }
    return failed.first { $0.artifactID.map(artifactIDs.contains) ?? false } ?? failed.first { $0.entryID == entry.id }
  }

  /// A lesson video waits on this device until the entry is submitted, so it is not "waiting to send".
  func transferStatus(of artifact: LocalArtifact) -> LifecycleStatus {
    let isQueued = queueItems.contains { $0.artifactID == artifact.id }
    return artifact.isOnlyOnThisDevice && artifact.uploadState == .pending && !isQueued
      ? .onDevice : artifact.syncPhase.lifecycleStatus
  }

  func failureMessage(for artifact: LocalArtifact) -> String? {
    guard artifact.uploadState == .failed else { return nil }
    return SyncErrorText.message(for: queueItems.first { $0.artifactID == artifact.id }?.lastError)
  }

  /// Text that was typed is kept, also when the session has ended meanwhile. The entry then waits on this
  /// device for the same student.
  private var mayKeepText: Bool {
    entry.status == .draft && submissionProgress == nil
      && (authManager.session == nil || authManager.session?.userId == entry.studentId)
  }

  /// To the recording step for a new passage; nothing is replaced.
  func goToRecording() {
    retakenArtifactID = nil
    practiceStage = .record
  }

  func continueWithSavedRecording() {
    retakenArtifactID = nil
    practiceError = nil
    practiceStage = .reflect
  }

  func requestGuidedRecording() {
    guard canEditPractice, !recorder.isRecording, !isRequestingMicrophone else { return }
    practiceError = nil
    needsMicrophoneAccess = false
    isRequestingMicrophone = true
    Task { @MainActor in
      let allowed = await AVAudioApplication.requestRecordPermission()
      isRequestingMicrophone = false
      guard canEditPractice, isPracticeVisible else { return }
      guard allowed else {
        retakenArtifactID = nil
        needsMicrophoneAccess = true
        reportSubmissionError(String(localized: "Allow the microphone in Settings to record. Your draft is saved."))
        return
      }
      player.stop()
      startRecording()
    }
  }

  /// `replacing` only when the student ended a retake on purpose. A take that was cut short, or that was
  /// ended on the way out, never deletes the earlier one.
  @discardableResult
  func stopGuidedRecording(replacing: Bool = false) -> Bool {
    let earlier = replacing ? retakenArtifactID : nil
    guard finishRecording() else { return false }
    practiceStage = .reflect
    if practiceError == nil, let earlier = entry.artifacts.first(where: { $0.id == earlier }) {
      removeRecording(earlier)
    }
    return true
  }

  func cancelRetake() {
    // An interruption may have ended the take while the question was open; then it is already attached.
    guard recorder.isRecording else { return }
    retakenArtifactID = nil
    recorder.stopRecording()
    if let url = recorder.lastURL { FileStore.deleteFileIfExists(atPath: url.path) }
    practiceStage = .reflect
  }

  /// The system ended the take. What was recorded until then is kept, and the student learns why it is short.
  func recordingStopped(_ reason: AudioRecorder.UnexpectedStop) {
    let length = PlaybackTime.text(recorder.duration)
    guard stopGuidedRecording() else { return }
    practiceError = switch reason {
    case .interrupted:
      String(localized: "The recording ended at \(length) because of a call or another app. Everything up to there is saved.")
    case .storageOrEncoder:
      String(localized: "The recording ended at \(length) because the device could not store more. Everything up to there is saved.")
    case .sizeLimit:
      String(localized: "The recording ended at \(length) because it reached the size limit. Everything up to there is saved.")
    }
  }

  func leftAppWhileRecording() {
    guard recorder.isRecording else { return }
    let length = PlaybackTime.text(recorder.duration)
    guard stopGuidedRecording() else { return }
    practiceError = String(localized: "The recording ended at \(length) because you left the app. Everything up to there is saved.")
  }

  func practiceBack() {
    if recorder.isRecording {
      showRecordingExitConfirmation = true
    } else if shownStage == .check {
      practiceStage = .reflect
    } else {
      keepPracticeDraft()
    }
  }

  func reviewPractice() {
    guard savePracticeReflection() else { return }
    practiceError = nil
    player.stop()
    practiceStage = .check
    reflectionFocused = false
  }

  func keepPracticeDraft() {
    guard savePracticeReflection() else { return }
    // An earlier attempt to save may have failed, for example on a full device.
    if modelContext.hasChanges, !saveEntryChanges() { return }
    finishPractice()
  }

  /// The screen is going away, for example because the session ended. A text that is too long to send
  /// is kept on the device, and the next visit asks to shorten it.
  func keepReflectionWhenLeaving() {
    if !savePracticeReflection(), reflectionText.utf16.count > ServerLimits.maxCommentLength {
      entry.notes = reflectionText
      try? modelContext.save()
    }
  }

  func finishPractice() {
    if let onFinish { onFinish() } else { dismiss() }
  }

  @discardableResult
  func savePracticeReflection() -> Bool {
    guard mayKeepText else { return true }
    guard reflectionText.utf16.count <= ServerLimits.maxCommentLength else {
      reflectionError = String(localized: "Keep the reflection to \(ServerLimits.maxCommentLength) characters or fewer.")
      reflectionFocused = true
      return false
    }
    guard reflectionText != (entry.notes ?? "") else { return true }
    let previousNotes = entry.notes
    let previousDate = entry.updatedAt
    entry.notes = reflectionText.isEmpty ? nil : reflectionText
    entry.updatedAt = Date()
    do {
      try modelContext.save()
      syncManager.enqueue(type: .updateEntry, payload: .entry(.init(entryId: entry.id)))
      reflectionError = nil
      return true
    } catch {
      entry.notes = previousNotes
      entry.updatedAt = previousDate
      reflectionError = String(localized: "Your reflection could not be saved. Try again.")
      practiceError = ErrorText.message(for: error)
      return false
    }
  }
}
