import Foundation
import SwiftData

extension EntryDetailView {
  func submitEntry() {
    guard canEditPractice, authManager.session?.userId == entry.studentId else { return }
    if let problem = submissionProblem() {
      reportSubmissionError(problem)
      return
    }
    // A change that was given up goes first, or the teachers would read an older text.
    if entry.modelContext != nil, syncManager.hasFailedChange(of: entry) { syncManager.retryFailedItems() }
    if entry.kind == .teachingLesson { enqueueLesson() }
    guard saveEntryChanges() else { return }
    guard syncManager.enqueue(type: .submitEntry, payload: .entry(.init(entryId: entry.id))) else {
      reportSubmissionError(String(localized: "The submission could not be saved. Sign in again and retry."))
      return
    }
    practiceStage = .receipt
  }

  /// Takes a submission back that has not left the device or that failed.
  func returnToDraft() {
    guard syncManager.withdrawSubmission(entryID: entry.id) else {
      reportSubmissionError(String(localized: "The submission is already on its way and cannot be taken back."))
      return
    }
    practiceError = nil
    practiceStage = .check
  }

  private func submissionProblem() -> String? {
    if syncManager.conflictedEntryIDs.contains(entry.id) {
      return SyncErrorText.message(for: SyncErrorCode.versionConflict)
    }
    if entry.kind == .teachingLesson {
      guard entry.consentConfirmedAt != nil, entry.consentScope != nil else {
        return String(localized: "Confirm first that everyone in the recording agrees.")
      }
      guard entry.artifacts.contains(where: { $0.type == .video }) else {
        return String(localized: "Film or import a lesson video before submitting.")
      }
    }
    guard !entry.artifacts.isEmpty else { return String(localized: "Record something before submitting.") }
    if entry.artifacts.contains(where: { $0.uploadState == .failed }) {
      return String(localized: "One recording could not be sent. Remove it or try it again before submitting.")
    }
    return nil
  }

  /// The server accepts marks only for a video it already knows, so they follow the upload.
  private func enqueueLesson() {
    let payload = OutboxPayload.entry(.init(entryId: entry.id))
    ensureTeachingLessonCaptureProfile()
    syncManager.enqueue(type: .syncCaptureProfile, payload: payload)
    for artifact in entry.artifacts where artifact.isOnlyOnThisDevice {
      syncManager.enqueue(
        type: .syncArtifact, payload: .artifact(.init(artifactId: artifact.id, baseVersion: nil)))
    }
    if !entry.captureMarkers.isEmpty { syncManager.enqueue(type: .syncCaptureMarkers, payload: payload) }
  }

  /// Shown inside the entry, because the app-wide alert may be hidden behind a sheet.
  func reportSubmissionError(_ message: String) {
    practiceError = message
  }

  func report(_ error: Error) {
    practiceError = ErrorText.message(for: error)
  }

  /// Removes the entry here and on the server.
  func deleteEntry() {
    player.stop()
    if recorder.isRecording { recorder.stopRecording() }
    let unattachedRecording = recorder.lastURL.map { [$0.path] } ?? []
    Task {
      do {
        try await syncManager.deleteEntry(
          entry, modelContext: modelContext, additionalOwnedMediaPaths: unattachedRecording)
        finishPractice()
      } catch { report(error) }
    }
  }

  func refreshFeedback() async {
    guard networkMonitor.isOnline else {
      feedbackProblem = String(localized: "You are offline. This is the feedback saved on this device.")
      return
    }
    guard let userID = authManager.session?.userId else { return }
    let (generation, requestID) = beginFeedbackRequest(incrementingGeneration: true)
    defer { finishFeedbackRequest(requestID) }
    do {
      let page = try await feedbackPage(cursor: nil)
      try Task.checkCancellation()
      guard isCurrentFeedbackLoad(generation, userID: userID) else { return }
      try applyFeedbackPage(page)
    } catch {
      reportFeedbackError(error, generation: generation, userID: userID)
    }
  }

  func loadMoreFeedback() {
    Task { await loadNextFeedbackPage() }
  }

  private func loadNextFeedbackPage() async {
    guard let userID = authManager.session?.userId,
          let cursor = feedbackCursor,
          !cursor.isEmpty,
          !isLoadingFeedback
    else { return }
    let (generation, requestID) = beginFeedbackRequest(incrementingGeneration: false)
    defer { finishFeedbackRequest(requestID) }
    do {
      let page = try await feedbackPage(cursor: cursor)
      try Task.checkCancellation()
      guard isCurrentFeedbackLoad(generation, userID: userID), feedbackCursor == cursor else { return }
      try applyFeedbackPage(page)
    } catch {
      reportFeedbackError(error, generation: generation, userID: userID, cursor: cursor)
    }
  }

  private func isCurrentFeedbackLoad(_ generation: Int, userID: String) -> Bool {
    generation == feedbackLoadGeneration && authManager.session?.userId == userID
  }

  private func finishFeedbackRequest(_ requestID: UUID) {
    guard feedbackRequestID == requestID else { return }
    feedbackRequestID = nil
    isLoadingFeedback = false
  }

  private func beginFeedbackRequest(incrementingGeneration: Bool) -> (Int, UUID) {
    if incrementingGeneration { feedbackLoadGeneration &+= 1 }
    let requestID = UUID()
    feedbackRequestID = requestID
    isLoadingFeedback = true
    return (feedbackLoadGeneration, requestID)
  }

  private func feedbackPage(cursor: String?) async throws -> PaginatedResponse<FeedbackResponse> {
    let entryID = entry.id
    return try await authManager.withAccessToken { [apiClient] token in
      try await apiClient.fetchFeedback(accessToken: token, entryId: entryID, limit: 50, cursor: cursor)
    }
  }

  /// A first page is only a partial server traversal, so cached later pages remain available offline.
  private func applyFeedbackPage(_ page: PaginatedResponse<FeedbackResponse>) throws {
    feedbackProblem = nil
    mergeFeedback(page.items)
    feedbackCursor = page.nextCursor?.isEmpty == false ? page.nextCursor : nil
    hasMoreFeedback = feedbackCursor != nil
    try modelContext.save()
  }

  private func reportFeedbackError(
    _ error: Error,
    generation: Int,
    userID: String,
    cursor: String? = nil
  ) {
    guard !Task.isCancelled,
          isCurrentFeedbackLoad(generation, userID: userID),
          cursor == nil || feedbackCursor == cursor
    else { return }
    feedbackProblem = String(localized: "New feedback could not be loaded. Try again.")
  }

  private func mergeFeedback(_ responses: [FeedbackResponse]) {
    var existingIDs = Set(entry.feedback.map(\.id))
    for feedback in responses where existingIDs.insert(feedback.id).inserted {
      let local = LocalFeedback(
        id: feedback.id, targetType: feedback.targetType, targetId: feedback.targetId,
        teacherName: feedback.teacherName,
        status: FeedbackStatus(rawValue: feedback.status) ?? .accepted,
        commentsText: feedback.commentsText)
      local.createdAt = feedback.createdAt
      for marker in feedback.markers {
        let localMarker = LocalMarker(
          id: marker.id, timeSeconds: marker.timeSeconds, text: marker.text)
        modelContext.insert(localMarker)
        local.markers.append(localMarker)
      }
      entry.feedback.append(local)
      modelContext.insert(local)
    }
    // The server marks an entry reviewed when feedback is created; mirror it once feedback arrives.
    if entry.status == .submitted, !entry.feedback.isEmpty {
      entry.status = .reviewed
    }
  }
}
