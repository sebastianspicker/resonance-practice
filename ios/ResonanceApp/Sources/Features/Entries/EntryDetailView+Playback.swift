import Foundation

extension EntryDetailView {
  func isCurrent(_ artifact: LocalArtifact) -> Bool { player.recordingID == artifact.id }

  func togglePlayback(for artifact: LocalArtifact) {
    if isCurrent(artifact), player.errorMessage == nil {
      player.togglePlayback()
    } else {
      play(artifact, from: 0)
    }
  }

  /// Plays a recording from a position, for example from a mark in the teacher's feedback.
  func play(_ artifact: LocalArtifact, from time: TimeInterval) {
    guard !recorder.isRecording else { return }
    if isCurrent(artifact), player.errorMessage == nil {
      player.play(from: time)
      return
    }
    load(artifact, at: time, thenPlay: true)
  }

  private func load(_ artifact: LocalArtifact, at time: TimeInterval, thenPlay: Bool) {
    guard !recorder.isRecording else { return }
    let source = RecordingSource(apiClient: apiClient, authManager: authManager)
    let (id, path) = (artifact.id, artifact.localPath)
    player.load(id, expectedDuration: TimeInterval(artifact.durationSeconds), at: time, thenPlay: thenPlay) {
      try await source.url(artifactID: id, localPath: path)
    }
  }

  /// The recording that the marks of this feedback are about.
  func recording(for feedback: LocalFeedback) -> LocalArtifact? {
    // A recording that was withdrawn has no substitute: its marks fit no other one.
    feedback.targetId == entry.id ? orderedArtifacts.first : entry.artifacts.first { $0.id == feedback.targetId }
  }

  var orderedArtifacts: [LocalArtifact] { entry.artifacts.sorted { $0.createdAt < $1.createdAt } }

  func seek(_ artifact: LocalArtifact, to time: TimeInterval) {
    if isCurrent(artifact), player.errorMessage == nil {
      player.seek(to: time)
    } else {
      load(artifact, at: time, thenPlay: false)
    }
  }

  // MARK: - Marks

  /// The feedback whose marks stand on the timeline of a recording: the chosen one, or else the newest.
  func timelineFeedback(for artifact: LocalArtifact?) -> LocalFeedback? {
    guard let artifact, shownMarks != .own else { return nil }
    let candidates = entry.feedback
      .filter { !$0.markers.isEmpty && recording(for: $0)?.id == artifact.id }
      .sorted { $0.createdAt > $1.createdAt }
    return candidates.first { shownMarks == .feedback($0.id) } ?? candidates.first
  }

  func timelineMarks(for artifact: LocalArtifact) -> [TimelineMark] {
    timelineFeedback(for: artifact)?.timelineMarks ?? ownMarks(for: artifact)
  }

  /// Marks the student set while filming a lesson.
  func ownMarks(for artifact: LocalArtifact) -> [TimelineMark] {
    TimelineMark.lettered(
      entry.captureMarkers.filter { $0.artifactId == artifact.id }.map { marker in
        let note = marker.note.map { ": \($0)" } ?? ""
        return (id: marker.id, timeSeconds: marker.timeSeconds, note: marker.kind.label + note)
      })
  }
}
