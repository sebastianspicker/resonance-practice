import SwiftData
import SwiftUI

// Builds the course sidebar and exposes refresh, retry, and utility navigation actions.

extension MainSplitView {
  func teacherWorkspace(course: LocalCourse) -> some View {
    NavigationStack {
      teacherWorkspaceQueue(courseId: course.id)
        .id(course.id)
        .navigationTitle(course.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { connectionStatus }
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Menu("Switch course", systemImage: "list.bullet") {
              ForEach(courses) { candidate in
                Button { selectionId = candidate.id } label: { Text(verbatim: candidate.title) }
              }
            }
          }
          ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Calendar", systemImage: "calendar") { showCalendar = true }
            Button("Transfer status", systemImage: "arrow.up.arrow.down") { showQueue = true }
            Button("Settings", systemImage: "gearshape") { showSettings = true }
          }
        }
    }
    .background(AppTheme.paper)
  }

  private func teacherWorkspaceQueue(courseId: String) -> TeacherQueueView {
#if RESONANCE_SCREENSHOTS
    if let scenario = ScreenshotScenario.current {
      return TeacherQueueView(
        courseId: courseId,
        presetQueue: screenshotReviewEntries,
        initiallyQueuedFeedback: scenario.queuedFeedbackEntryIDs,
        presentation: .workspace,
        initialSelectedEntryID: scenario.selectedEntryID,
        initialFeedback: scenario.feedbackPrefill,
        selectsInitialSubmission: scenario.screen != .courses
      )
    }
#endif
    return TeacherQueueView(courseId: courseId, presentation: .workspace)
  }

  var sidebar: some View {
    List(selection: $selectionId) {
      Section {
        ForEach(courses) { course in
          // Beside the content the chosen row is filled with the ink colour, so its text has to change.
          let isFilled = horizontalSizeClass == .regular && course.id == selectionId
          VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
            Text(verbatim: course.title).font(.headline)
            Text(course.roleInCourse == "teacher" ? "You teach this course" : "You practise in this course")
              .font(.subheadline)
              .foregroundStyle(isFilled ? AppTheme.paper : AppTheme.soft)
          }
          .foregroundStyle(isFilled ? AppTheme.paper : AppTheme.ink)
          .padding(.vertical, AppTheme.Spacing.tight)
          .tag(course.id)
          .accessibilityElement(children: .combine)
        }
      }
      Section {
        Button("Calendar", systemImage: "calendar") { showCalendar = true }
        if courses.contains(where: { $0.roleInCourse == "student" }) {
          Button("Export", systemImage: "square.and.arrow.up") { showExport = true }
        }
        Button("Transfer status", systemImage: "arrow.up.arrow.down") { showQueue = true }
        Button("Settings", systemImage: "gearshape") { showSettings = true }
      }
    }
    .overlay {
      if courses.isEmpty { noCourses }
    }
    .refreshable { await refreshAndSend() }
    .navigationTitle("Courses")
    .safeAreaInset(edge: .bottom, spacing: 0) { connectionStatus }
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("Refresh", systemImage: "arrow.clockwise") { Task { await refreshAndSend() } }
          .disabled(isRefreshing)
      }
    }
  }

  @ViewBuilder var noCourses: some View {
    if isRefreshing {
      ProgressView("Loading courses")
    } else if coursesFailed {
      ContentUnavailableView(
        "Courses could not be loaded", systemImage: "wifi.slash",
        description: Text("Check the connection, then pull down the course list to try again."))
    } else {
      ContentUnavailableView(
        "No courses yet", systemImage: "music.note.list",
        description: Text("Your teacher adds you to a course. Pull down the course list to check again."))
    }
  }

  @ViewBuilder var connectionStatus: some View {
    if !capturePresentation {
      TransferStatusBar(
        isOnline: networkMonitor.isOnline,
        pendingCount: syncManager.pendingQueueCount,
        failedCount: syncManager.failedQueueCount,
        openQueue: { showQueue = true }
      )
    }
  }

  private func refreshAndSend() async {
    await refreshCourses()
    syncManager.scheduleProcessing()
  }

  /// `reportingErrors: false` is for automatic refreshes, which must not raise alerts.
  func refreshCourses(reportingErrors: Bool = true) async {
    refreshGeneration &+= 1
    let generation = refreshGeneration
    guard let userID = authManager.session?.userId else { return }
    isRefreshing = true
    defer { if refreshGeneration == generation { isRefreshing = false } }
    var firstError: Error?
    do {
      let remoteCourses = try await authManager.withAccessToken { [apiClient = appState.apiClient] token in
        try await apiClient.fetchCourses(accessToken: token)
      }
      try Task.checkCancellation()
      guard isCurrentProfile(userID: userID, generation: generation) else { return }
      let remoteCourseIds = try mergeRemoteCourses(remoteCourses)
      coursesFailed = false
      if let selectionId, !remoteCourseIds.contains(selectionId) {
        self.selectionId = remoteCourses.first?.id
      }
      let reconciler = EntryReconciliationService(
        modelContext: modelContext,
        apiClient: appState.apiClient,
        ownerId: userID,
        isCurrentProfile: { isCurrentProfile(userID: userID, generation: generation) }
      )
      for course in remoteCourses where course.roleInCourse == "student" {
        do {
          try await authManager.withAccessToken { token in
            try await reconciler.refresh(courseId: course.id, accessToken: token)
          }
        } catch is CancellationError {
          return
        } catch {
          // One course that fails does not keep the others from being updated.
          firstError = firstError ?? error
        }
        try Task.checkCancellation()
        guard isCurrentProfile(userID: userID, generation: generation) else { return }
      }
    } catch is CancellationError {
      return
    } catch {
      firstError = error
      coursesFailed = true
    }
    guard let firstError, (firstError as? URLError)?.code != .cancelled, reportingErrors else { return }
    errorReporter.report(firstError)
  }

  /// Applies a fetched catalog synchronously within the already-checked active profile.
  private func mergeRemoteCourses(_ remoteCourses: [CourseResponse]) throws -> Set<String> {
    let existing = (try? modelContext.fetch(FetchDescriptor<LocalCourse>())) ?? []
    let existingMap = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
    let remoteCourseIds = Set(remoteCourses.map(\.id))
    for course in remoteCourses {
      if let local = existingMap[course.id] {
        local.title = course.title
        local.roleInCourse = course.roleInCourse
      } else {
        modelContext.insert(
          LocalCourse(id: course.id, title: course.title, roleInCourse: course.roleInCourse))
      }
    }
    for localCourse in existing where !remoteCourseIds.contains(localCourse.id) && !isDemoCourse(localCourse) {
      modelContext.delete(localCourse)
    }
    try modelContext.save()
    return remoteCourseIds
  }

  /// Loaded demo data is unknown to the server and stays until it is cleared. Release builds have none.
  private func isDemoCourse(_ course: LocalCourse) -> Bool {
#if DEBUG
    course.id.hasPrefix("demo_")
#else
    false
#endif
  }

  private func isCurrentProfile(userID: String, generation: Int) -> Bool {
    refreshGeneration == generation && authManager.session?.userId == userID
  }
}
