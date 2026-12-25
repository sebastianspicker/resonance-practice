import SwiftData
import SwiftUI

// Owns split-view selection, presentation state, refresh work, and screenshot routing.

struct MainSplitView: View {
  let modelContext: ModelContext
  @EnvironmentObject var appState: AppState
  @EnvironmentObject var authManager: AuthManager
  @EnvironmentObject var syncManager: SyncManager
  @EnvironmentObject var networkMonitor: NetworkMonitor
  @EnvironmentObject var errorReporter: ErrorReporter
  @Environment(\.capturePresentation) var capturePresentation
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.horizontalSizeClass) var horizontalSizeClass
  @State private var wasInBackground = false
  @Query(sort: \LocalCourse.title) var courses: [LocalCourse]
  @State var selectionId: String?
  @State var showCalendar = false
  @State var showExport = false
  @State var showSettings = false
  @State var showQueue = false
  @State var isRefreshing = false
  /// The last attempt to load the courses did not work, so an empty list says nothing.
  @State var coursesFailed = false
  @State var refreshGeneration = 0
#if RESONANCE_SCREENSHOTS
  @Query(sort: \LocalPracticeEntry.practiceDate, order: .reverse) var allEntries:
    [LocalPracticeEntry]
  @State var didApplyScreenshotRoute = false
#endif

  var body: some View {
    GeometryReader { proxy in
      if usesTeacherWorkspace(at: proxy.size.width), let course = selectedCourse {
        teacherWorkspace(course: course)
      } else {
        compactOrStandardSplitView
      }
    }
    .sheet(isPresented: $showCalendar) { CalendarView() }
    .sheet(isPresented: $showExport) { ExportView(courseId: selectedCourse?.id) }
    .sheet(isPresented: $showSettings) {
      SettingsView(
        signOut: { await appState.signOutKeepingLocalData() },
        signOutAndDeleteLocalData: { await appState.signOutAndDeleteLocalData() },
        demoData: demoDataActions
      )
    }
    .sheet(isPresented: $showQueue) { SyncQueueView() }
    .onOpenURL(perform: handleOpenURL)
    .environment(\.refreshCourses) { await refreshCourses() }
    .task {
      selectOnlyCourse()
      // Without this, a cold start would show yesterday's status and no new feedback.
      if !capturePresentation, networkMonitor.isOnline { await refreshCourses(reportingErrors: courses.isEmpty) }
      selectOnlyCourse()
#if RESONANCE_SCREENSHOTS
      applyScreenshotRoutingIfNeeded()
#endif
    }
    // Returning to the app pulls entry status and new feedback without the manual Sync button.
    .onChange(of: scenePhase) { _, phase in
      // Only a real return from the background (background → inactive → active); a plain
      // inactive → active also fires for system prompts.
      if phase == .background { wasInBackground = true }
      guard phase == .active, wasInBackground else { return }
      wasInBackground = false
      guard !capturePresentation, !isRefreshing, networkMonitor.isOnline else { return }
      Task { await refreshCourses(reportingErrors: false) }
    }
#if RESONANCE_SCREENSHOTS
    .onChange(of: courses.count) { _, _ in applyScreenshotRoutingIfNeeded() }
#endif
  }

  /// Debug and capture builds expose mock-university loading in Settings; other builds compile it out.
  private var demoDataActions: SettingsDemoDataActions? {
#if DEBUG || RESONANCE_SCREENSHOTS
    let manager = DemoDataManager(modelContext: modelContext)
    return SettingsDemoDataActions(
      load: { try manager.loadMockUniversityData(roleInCourse: $0) },
      clear: { try manager.clearMockUniversityData() }
    )
#else
    return nil
#endif
  }

  private var compactOrStandardSplitView: some View {
    NavigationSplitView {
      sidebar
    } detail: {
      detailPane
    }
  }

  /// Skips a choice that is none: a single course opens at once, and an iPad never starts empty.
  private func selectOnlyCourse() {
    guard !capturePresentation, selectedCourse == nil, let first = courses.first,
      courses.count == 1 || horizontalSizeClass == .regular
    else { return }
    selectionId = first.id
  }

  private func usesTeacherWorkspace(at width: CGFloat) -> Bool {
    width >= AppTheme.reviewWorkspaceWidth && selectedCourse?.roleInCourse == "teacher"
  }
}
