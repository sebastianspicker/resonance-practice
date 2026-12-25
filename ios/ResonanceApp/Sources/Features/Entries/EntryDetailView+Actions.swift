import PhotosUI
import SwiftData
import SwiftUI

extension EntryDetailView {
  var captureProfileSelection: Binding<CaptureProfile> {
    Binding(get: { entry.captureProfile ?? .teacherLearner }, set: { updateCaptureProfile($0) })
  }

  func startRecording() {
    guard entry.status == .draft else { return }
    let url = FileStore.createAudioFileURL(entryId: entry.id)
    do { try recorder.startRecording(to: url) } catch {
      retakenArtifactID = nil
      report(error)
    }
  }

  func reloadServerCopy() {
    Task { @MainActor in
      do {
        try await syncManager.reloadServerCopy(of: entry)
        reflectionText = entry.notes ?? ""
        practiceError = nil
        practiceStage = PracticeEntryStage.initial(for: entry, section: nil)
      } catch { report(error) }
    }
  }

  func duplicateAsNewDraft() {
    do {
      _ = try syncManager.duplicateAsNewDraft(entry, modelContext: modelContext)
      finishPractice()
    } catch { report(error) }
  }

  /// Closes the take and attaches it to the entry. The file decides whether there is one, never a timer.
  @discardableResult
  func finishRecording() -> Bool {
    // An earlier stop (interruption, leaving the screen) already attached this file.
    guard recorder.isRecording else { return false }
    retakenArtifactID = nil
    guard let recording = recorder.stopRecording() else {
      if let url = recorder.lastURL { FileStore.deleteFileIfExists(atPath: url.path) }
      reportSubmissionError(String(localized: "Nothing was recorded. Try again."))
      return false
    }
    let artifact = LocalArtifact(
      id: UUID().uuidString, entryId: entry.id, type: .audio,
      durationSeconds: recording.durationSeconds, localPath: recording.url.path)
    entry.artifacts.append(artifact)
    modelContext.insert(artifact)
    if !saveEntryChanges() {
      // The take stays in the entry and is stored with the next change that can be saved.
      practiceError = String(localized: "The recording is on this device, but the entry could not be saved. Free some space, then choose “Keep as draft”.")
    }
    syncManager.enqueue(type: .syncArtifact, payload: .artifact(.init(artifactId: artifact.id, baseVersion: nil)))
    return true
  }

  func updateCaptureProfile(_ profile: CaptureProfile) {
    guard entry.captureProfile != profile else { return }
    entry.captureProfile = profile
    entry.updatedAt = Date()
    guard saveEntryChanges() else { return }
    syncManager.enqueue(type: .syncCaptureProfile, payload: .entry(.init(entryId: entry.id)))
  }

  @discardableResult
  func ensureTeachingLessonCaptureProfile() -> Bool {
    guard entry.kind == .teachingLesson, entry.captureProfile == nil else { return false }
    entry.captureProfile = .teacherLearner
    entry.updatedAt = Date()
    return true
  }

  /// Records private-course-review confirmation on a teaching-lesson draft and queues metadata sync.
  func confirmPrivateCourseReviewConsent() {
    guard entry.kind == .teachingLesson, entry.status == .draft else { return }
    guard entry.consentConfirmedAt == nil || entry.consentScope == nil else { return }
    entry.consentConfirmedAt = Date()
    entry.consentScope = .privateCourseReview
    persistEntryMetadataUpdate()
  }

  func updateDetails(_ draft: NewEntryDraft) {
    guard canEditPractice else { return }
    entry.goalText = draft.goalText.trimmingCharacters(in: .whitespacesAndNewlines)
    entry.practiceDate = draft.practiceDate
    entry.durationSeconds = Int(draft.durationMinutes).map { $0 * 60 }
    entry.tags = draft.parsedTags
    persistEntryMetadataUpdate()
  }

  /// Persists locally changed entry metadata before placing its normal entry update on the sync queue.
  private func persistEntryMetadataUpdate() {
    entry.updatedAt = Date()
    guard saveEntryChanges() else { return }
    syncManager.enqueue(type: .updateEntry, payload: .entry(.init(entryId: entry.id)))
  }

  /// Records a new take in place of an earlier one. That one goes only when the student ends the new take.
  func retake(_ artifact: LocalArtifact) {
    guard entry.status == .draft, artifact.type == .audio else { return }
    retakenArtifactID = artifact.id
    practiceStage = .record
    requestGuidedRecording()
  }

  /// Removes a recording and its marks, on this device and on the server. After submission only a video.
  func removeRecording(_ artifact: LocalArtifact) {
    guard entry.status == .draft || canWithdraw(artifact) else { return }
    if isCurrent(artifact) { player.stop() }
    Task {
      do {
        try await syncManager.discardRecording(artifact, from: entry, modelContext: modelContext)
      } catch { report(error) }
    }
  }

  func canWithdraw(_ artifact: LocalArtifact) -> Bool {
    entry.status != .draft && artifact.type == .video && authManager.session?.userId == entry.studentId
  }

  func importLessonVideo(from item: PhotosPickerItem) async {
    isImportingVideo = true
    defer { isImportingVideo = false }
    do {
      guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
        throw LessonVideoImport.ImportError.unreadable
      }
      defer { picked.deleteTemporaryCopy() }
      await importLessonVideo(from: picked.url)
    } catch { report(error) }
  }

  func importLessonVideo(from source: URL) async {
    guard let agreedAt = importAgreedAt else {
      reportSubmissionError(String(localized: "Confirm first that everyone in the recording agrees."))
      return
    }
    isImportingVideo = true
    // Making a long video smaller takes minutes, and a locked screen would end it.
    ScreenAwake.hold(.videoImport)
    defer {
      isImportingVideo = false
      ScreenAwake.release(.videoImport)
    }
    practiceError = nil
    do {
      let video = try await LessonVideoImport.bring(source, forEntry: entry.id)
      // The entry may have been deleted or submitted while a long video was being prepared.
      guard entry.modelContext != nil, !entry.isDeleted, canEditPractice else {
        FileStore.deleteFileIfExists(atPath: video.url.path)
        return
      }
      attachLesson(
        .init(videoURL: video.url, captureProfile: entry.captureProfile ?? .teacherLearner, markers: [],
              durationSeconds: video.durationSeconds),
        agreedAt: agreedAt)
      importAgreedAt = nil
    } catch { report(error) }
  }

  func finishLessonCapture(_ result: TeachingLessonCaptureResult) {
    // The camera asks again for every take, so this is the latest confirmation.
    attachLesson(result, agreedAt: Date())
  }

  private func attachLesson(_ result: TeachingLessonCaptureResult, agreedAt: Date) {
    entry.attach(result, agreedAt: agreedAt, in: modelContext)
    guard saveEntryChanges() else { return }
    // The video itself is sent with the submission, because it can be large.
    syncManager.enqueue(type: .updateEntry, payload: .entry(.init(entryId: entry.id)))
    practiceError = nil
    practiceStage = .reflect
  }

  func hasTeachingLessonConsent() -> Bool {
    if entry.kind != .teachingLesson { return true }
    return entry.consentConfirmedAt != nil && entry.consentScope != nil
  }

  func saveEntryChanges() -> Bool {
    do {
      try modelContext.save()
      return true
    } catch {
      report(error)
      return false
    }
  }
}
