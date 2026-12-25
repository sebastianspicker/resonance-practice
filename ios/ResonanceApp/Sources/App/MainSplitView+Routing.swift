import SwiftUI

// Routes normal deep links and deterministic screenshot scenarios through the app split view.

extension MainSplitView {
  @ViewBuilder var detailPane: some View {
#if RESONANCE_SCREENSHOTS
    if let scenario = ScreenshotScenario.current, scenario.requiresAuthenticatedSession {
      screenshotDetailPane(for: scenario)
    } else {
      defaultDetailPane
    }
#else
    defaultDetailPane
#endif
  }

  @ViewBuilder var defaultDetailPane: some View {
    if let course = selectedCourse {
      // A new course starts with its own list instead of an entry opened in the previous one.
      NavigationStack { CourseDetailView(course: course) }.id(course.id)
    } else if courses.isEmpty {
      noCourses
    } else {
      ContentUnavailableView(
        "No course selected", systemImage: "music.note.list",
        description: Text("Choose a course from the list."))
    }
  }

  /// Selects a deep-linked course, refreshing once when it is not yet in local storage.
  func handleOpenURL(_ url: URL) {
    guard
      let courseID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(
        where: { $0.name == "courseId" })?.value
    else { return }
    Task {
      if courses.contains(where: { $0.id == courseID }) {
        selectionId = courseID
        return
      }
      await refreshCourses()
      if courses.contains(where: { $0.id == courseID }) { selectionId = courseID }
    }
  }

  var selectedCourse: LocalCourse? {
    guard let selectionId else { return nil }
    return courses.first { $0.id == selectionId }
  }
}

#if RESONANCE_SCREENSHOTS
extension MainSplitView {
  @ViewBuilder func screenshotDetailPane(for scenario: ScreenshotScenario) -> some View {
    switch scenario.screen {
    case .newEntry: screenshotNewEntryPane(for: scenario)
    case .entryDetail: screenshotEntryDetailPane
    case .practiceRecord, .practiceReflect, .practiceReview, .practiceQueued, .practiceSubmitted:
      screenshotGuidedPracticePane(for: scenario)
    case .teacherReviewQueue: screenshotReviewQueuePane
    case .submissionDetail: screenshotSubmissionDetailPane
    case .feedbackEditor: screenshotFeedbackEditorPane(for: scenario)
    case .feedbackQueued: screenshotQueuedFeedbackPane(for: scenario)
    case .reviewedFeedback: screenshotReviewedFeedbackPane(for: scenario)
    default: defaultDetailPane
    }
  }

  @ViewBuilder private func screenshotNewEntryPane(for scenario: ScreenshotScenario) -> some View {
    if let course = screenshotCourse {
      NewEntryView(
        courseId: course.id, prefill: scenario.newEntryPrefill, wrapsInNavigationStack: true)
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private var screenshotEntryDetailPane: some View {
    if let entry = screenshotPrimaryEntry {
      EntryDetailView(entry: entry)
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private func screenshotGuidedPracticePane(for scenario: ScreenshotScenario) -> some View {
    if let entry = screenshotPrimaryEntry {
      NavigationStack {
        EntryDetailView(entry: entry, initialSection: scenario.guidedPracticeInitialSection)
      }
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private var screenshotReviewQueuePane: some View {
    if let course = screenshotCourse {
      NavigationStack { TeacherQueueView(courseId: course.id, presetQueue: screenshotReviewEntries) }
    } else {
      defaultDetailPane
    }
  }

  private func screenshotReviewDetail(_ entry: ReviewQueueEntry, prefill: FeedbackPrefill?) -> some View {
    NavigationStack {
      ReviewDetailView(
        entry: entry, layout: .stacked, model: ReviewQueueModel(fixedEntries: [entry]), prefill: prefill,
        isLive: false)
    }
  }

  @ViewBuilder private var screenshotSubmissionDetailPane: some View {
    if let entry = screenshotFeedbackEntry {
      screenshotReviewDetail(entry, prefill: nil)
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private func screenshotFeedbackEditorPane(for scenario: ScreenshotScenario) -> some View {
    if let entry = screenshotFeedbackEntry {
      screenshotReviewDetail(entry, prefill: scenario.feedbackPrefill)
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private func screenshotQueuedFeedbackPane(for scenario: ScreenshotScenario) -> some View {
    if let course = screenshotCourse {
      NavigationStack {
        TeacherQueueView(
          courseId: course.id, presetQueue: screenshotReviewEntries,
          initiallyQueuedFeedback: scenario.queuedFeedbackEntryIDs)
      }
    } else {
      defaultDetailPane
    }
  }

  @ViewBuilder private func screenshotReviewedFeedbackPane(for scenario: ScreenshotScenario) -> some View {
    if let entry = screenshotPrimaryEntry {
      EntryDetailView(entry: entry, initialSection: scenario.startsAtFeedback ? "feedback" : nil)
    } else {
      defaultDetailPane
    }
  }

  /// Applies a validated screenshot route once so capture state cannot override later user navigation.
  func applyScreenshotRoutingIfNeeded() {
    guard let scenario = ScreenshotScenario.current, scenario.requiresAuthenticatedSession,
      !didApplyScreenshotRoute
    else { return }
    let needsCourse = scenario.screen != .login
      && !(scenario.screen == .courses && scenario.persona == .student)
    if needsCourse, screenshotCourse == nil { return }
    switch scenario.screen {
    case .courses:
      selectionId = scenario.persona == .teacher ? screenshotCourse?.id : nil
    case .export:
      selectionId = screenshotCourse?.id
      showExport = true
    case .settings:
      selectionId = screenshotCourse?.id
      showSettings = true
    case .queue:
      selectionId = screenshotCourse?.id
      showQueue = true
    default: selectionId = screenshotCourse?.id
    }
    didApplyScreenshotRoute = true
  }

  var screenshotCourse: LocalCourse? {
    guard let scenario = ScreenshotScenario.current else { return nil }
    if let fixedCourse = courses.first(where: { $0.id == DemoConfiguration.screenshotPrimaryCourseId }) {
      return fixedCourse
    }
    return courses.first(where: { $0.roleInCourse == scenario.roleInCourse }) ?? courses.first
  }

  var screenshotPrimaryEntry: LocalPracticeEntry? {
    guard let course = screenshotCourse, let scenario = ScreenshotScenario.current else {
      return nil
    }
    let entries = allEntries.filter { $0.courseId == course.id && $0.deletedAt == nil }
    if let id = scenario.selectedEntryID, let entry = entries.first(where: { $0.id == id }) {
      return entry
    }
    if scenario.persona == .student, let userID = authManager.session?.userId,
      let entry = entries.first(where: { $0.studentId == userID }) {
      return entry
    }
    return scenario.persona == .teacher
      ? entries.first(where: { $0.status == .submitted }) ?? entries.first : entries.first
  }

  var screenshotFeedbackEntry: ReviewQueueEntry? {
    screenshotPrimaryEntry.map(makeReviewQueueEntry)
  }

  var screenshotReviewEntries: [ReviewQueueEntry] {
    guard let course = screenshotCourse else { return [] }
    return allEntries.filter {
      $0.courseId == course.id && $0.status == .submitted && $0.deletedAt == nil
    }.sorted { $0.practiceDate > $1.practiceDate }.map(makeReviewQueueEntry)
  }

  func makeReviewQueueEntry(_ entry: LocalPracticeEntry) -> ReviewQueueEntry {
    ReviewQueueEntry(
      id: entry.id, courseId: entry.courseId, studentId: entry.studentId,
      studentName: displayName(for: entry.studentId), kind: entry.kind.rawValue,
      practiceDate: entry.practiceDate, goalText: entry.goalText, notes: entry.notes,
      consentConfirmedAt: entry.consentConfirmedAt, consentScope: entry.consentScope?.rawValue,
      captureProfile: entry.captureProfile?.rawValue,
      captureMarkerCount: entry.captureMarkers.count,
      artifacts: entry.artifacts.map {
        ArtifactResponse(
          id: $0.id, entryId: $0.entryId, type: $0.type.rawValue,
          durationSeconds: $0.durationSeconds, expectedSizeBytes: nil,
          uploadState: $0.uploadState.rawValue)
      },
      durationSeconds: entry.durationSeconds, tags: entry.tags, status: entry.status.rawValue,
      updatedAt: entry.updatedAt, version: entry.serverVersion)
  }

  func displayName(for studentId: String) -> String {
    switch studentId {
    case "demo_student_lea": return "Lea Sommer"
    case "demo_student_noah": return "Noah Keller"
    default: return studentId
    }
  }
}
#endif
