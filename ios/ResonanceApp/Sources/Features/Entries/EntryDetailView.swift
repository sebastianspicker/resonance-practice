import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// One entry of the student: record or film, reflect, submit, and later read the feedback.

struct EntryDetailView: View {
  @Bindable var entry: LocalPracticeEntry
  @Environment(\.dismiss) var dismiss
  @Environment(\.modelContext) var modelContext
  @Environment(\.scenePhase) var scenePhase
  @Environment(\.apiClient) var apiClient
  @Environment(\.capturePresentation) var capturePresentation
  @Environment(\.openURL) var openURL
  @EnvironmentObject var syncManager: SyncManager
  @EnvironmentObject var authManager: AuthManager
  @EnvironmentObject var networkMonitor: NetworkMonitor
  @StateObject var recorder = AudioRecorder()
  @StateObject var player = RecordingPlayer()
  @State var isLoadingFeedback = false
  @State var feedbackRequestID: UUID?
  @State var hasMoreFeedback = false
  @State var feedbackCursor: String?
  @State var feedbackLoadGeneration = 0
  @State var feedbackProblem: String?
  /// Whose marks the timeline shows; nil means the newest feedback, or the student's own marks.
  @State var shownMarks: MarkSource?
  @State var showDeleteConfirmation = false
  // swiftlint:disable unused_declaration
  // Read through their `$` binding projections, which the analyzer does not count.
  /// Asked for first, because every video needs its own consent.
  enum VideoSource { case photos, files }
  @State var importSource: VideoSource?
  @State var importAgreedAt: Date?
  @State var showVideoImporter = false
  @State var showCameraCapture = false
  @State var showPhotosPicker = false
  @State var pickedVideo: PhotosPickerItem?
  // swiftlint:enable unused_declaration
  @State var isImportingVideo = false
  @State var showDetailsEditor = false
  /// The take that the running recording replaces, but only if the student ends it with "Stop and save".
  @State var retakenArtifactID: String?
  @State var recordingToRemove: LocalArtifact?
  @State var practiceStage: PracticeEntryStage
  @State var reflectionText: String
  @State var reflectionError: String?
  @State var practiceError: String?
  @State var needsMicrophoneAccess = false
  @State var isPracticeVisible = false
  @State var isRequestingMicrophone = false
  @State var showRecordingExitConfirmation = false
  @State var showsSyncQueue = false
  @FocusState var reflectionFocused: Bool
  @Query var queueItems: [SyncQueueItem]
  @Query var entryCourses: [LocalCourse]
  let onFinish: (() -> Void)?

  init(entry: LocalPracticeEntry, initialSection: String? = nil, onFinish: (() -> Void)? = nil) {
    self.entry = entry
    self.onFinish = onFinish
    _reflectionText = State(initialValue: entry.notes ?? "")
    _practiceStage = State(initialValue: PracticeEntryStage.initial(for: entry, section: initialSection))
    let ownerID = entry.studentId
    let courseID = entry.courseId
    _queueItems = Query(filter: #Predicate<SyncQueueItem> { $0.ownerId == ownerID })
    _entryCourses = Query(filter: #Predicate<LocalCourse> { $0.id == courseID })
  }

  var body: some View {
    page
      .navigationTitle(courseTitle)
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(replacesBackButton)
      .toolbar { toolbar }
      .interactiveDismissDisabled(recorder.isRecording || isReflectionTooLong)
      .task {
        isPracticeVisible = true
        if entry.status != .draft, !capturePresentation { await refreshFeedback() }
      }
      .onDisappear(perform: leaveScreen)
      .onChange(of: scenePhase) { _, phase in
        if phase == .background { leftAppWhileRecording() }
        if phase != .active { savePracticeReflection() }
      }
      .onChange(of: recorder.unexpectedStop) { _, reason in
        if let reason { recordingStopped(reason) }
      }
      .onChange(of: entry.notes) { previous, current in
        reflectionText = rebasedReflection(typed: reflectionText, previous: previous, current: current)
      }
      .onChange(of: practiceError) { _, problem in
        if let problem { AccessibilityNotification.Announcement(problem).post() }
      }
      .onChange(of: shownStage) { AccessibilityNotification.ScreenChanged().post() }
      .onChange(of: entry.status) { _, status in
        if status != .draft { practiceStage = status == .reviewed ? .details : .receipt }
      }
      .modifier(EntryDialogs(view: self))
  }

  private var page: some View {
    FlowPage(pageID: "\(shownStage)", showsActions: !reflectionFocused && shownStage != .details) {
      if let step = shownStage.step { PracticeStepBar(current: step) }
      if let practiceError {
        Notice(.problem, title: practiceError) {
          if needsMicrophoneAccess, let settings = URL(string: UIApplication.openSettingsURLString) {
            Button("Open Settings") { openURL(settings) }.buttonStyle(.secondaryCompact)
          }
        }
        .accessibilityIdentifier("practice.error")
      }
      if syncManager.conflictedEntryIDs.contains(entry.id) {
        EntryConflictNotice(reload: reloadServerCopy, duplicate: duplicateAsNewDraft)
      }
      stageContent
    } actions: {
      stageActions
    }
  }

  @ViewBuilder private var stageContent: some View {
    switch shownStage {
    case .record: recordContent
    case .reflect: reflectContent
    case .check: checkContent
    case .receipt: receiptContent
    case .details: detailsContent
    }
  }

  @ViewBuilder private var stageActions: some View {
    switch shownStage {
    case .record: recordActions
    case .reflect: reflectActions
    case .check: checkActions
    case .receipt: receiptActions
    case .details: EmptyView()
    }
  }

  // MARK: - Navigation

  /// The system button would leave a running recording, skip a step back, or drop a text that is too long.
  private var replacesBackButton: Bool {
    recorder.isRecording || onFinish != nil || shownStage == .check || isReflectionTooLong
  }

  private var isReflectionTooLong: Bool { reflectionText.utf16.count > ServerLimits.maxCommentLength }

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    if replacesBackButton {
      ToolbarItem(placement: .topBarLeading) {
        Button(shownStage == .check ? "Back" : "Close", action: practiceBack)
          .accessibilityIdentifier("practice.back")
      }
    }
    ToolbarItem(placement: .topBarTrailing) {
      Menu("Entry actions", systemImage: "ellipsis.circle") { menuItems }
        .disabled(recorder.isRecording || isRequestingMicrophone)
    }
    ToolbarItemGroup(placement: .keyboard) {
      Spacer()
      Button("Done") { reflectionFocused = false }
    }
  }

  @ViewBuilder private var menuItems: some View {
    if canEditPractice {
      Button("Edit details", systemImage: "pencil") { showDetailsEditor = true }
      if shownStage != .record {
        Button(
          entry.kind == .practice ? "Record another passage" : "Add another video", systemImage: "plus"
        ) { goToRecording() }
      }
    }
    Button("Transfer status", systemImage: "arrow.up.arrow.down") { showsSyncQueue = true }
    // Submitted and reviewed entries belong to the course; only its teachers can delete them.
    if entry.status == .draft {
      Button("Delete entry", systemImage: "trash", role: .destructive) { showDeleteConfirmation = true }
    }
  }

  private func leaveScreen() {
    isPracticeVisible = false
    player.stop()
    if recorder.isRecording { finishRecording() }
    // Nothing is queued for an entry that was just deleted.
    if entry.modelContext != nil, !entry.isDeleted { keepReflectionWhenLeaving() }
  }
}

/// Dialogs and sheets of the entry screen, apart from its layout.
private struct EntryDialogs: ViewModifier {
  let view: EntryDetailView

  func body(content: Content) -> some View {
    content
      .confirmationDialog(
        "Stop and save this recording?", isPresented: view.$showRecordingExitConfirmation, titleVisibility: .visible
      ) {
        Button("Stop and save") { view.stopGuidedRecording() }
        if view.retakenArtifactID != nil {
          Button("Delete this recording", role: .destructive, action: view.cancelRetake)
        }
        Button("Keep recording", role: .cancel) {}
      } message: {
        if view.retakenArtifactID != nil { Text("The earlier recording is kept in both cases.") }
      }
      .confirmationDialog(
        view.entry.status == .draft ? "Remove this recording?" : "Withdraw this video?",
        isPresented: Binding(
          get: { view.recordingToRemove != nil }, set: { if !$0 { view.recordingToRemove = nil } }),
        titleVisibility: .visible, presenting: view.recordingToRemove
      ) { artifact in
        Button(view.entry.status == .draft ? "Remove recording" : "Withdraw video", role: .destructive) {
          view.removeRecording(artifact)
        }
        Button("Cancel", role: .cancel) {}
      } message: { artifact in
        if view.entry.status == .draft {
          Text("The recording of \(PlaybackTime.text(artifact.durationSeconds)) and its marks are deleted for good.")
        } else {
          Text("The video and your marks are deleted for good, for your teachers and on your devices. The entry and its feedback stay.")
        }
      }
      .confirmationDialog(
        "Does everyone in this video agree?",
        isPresented: Binding(get: { view.importSource != nil }, set: { if !$0 { view.importSource = nil } }),
        titleVisibility: .visible, presenting: view.importSource
      ) { source in
        Button("Everyone agrees") {
          view.importAgreedAt = Date()
          switch source {
          case .photos: view.showPhotosPicker = true
          case .files: view.showVideoImporter = true
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Everyone who can be seen or heard agrees to a video that only the teachers of this course review. For minors, a parent or guardian has agreed.")
      }
      .confirmationDialog(
        "Delete this entry?", isPresented: view.$showDeleteConfirmation, titleVisibility: .visible
      ) {
        Button("Delete entry", role: .destructive, action: view.deleteEntry)
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("The entry, its recordings and your reflection are deleted for good.")
      }
      .fileImporter(isPresented: view.$showVideoImporter, allowedContentTypes: [.movie]) { result in
        switch result {
        case let .success(url): Task { await view.importLessonVideo(from: url) }
        case let .failure(error): view.report(error)
        }
      }
      .photosPicker(isPresented: view.$showPhotosPicker, selection: view.$pickedVideo, matching: .videos)
      .onChange(of: view.pickedVideo) { _, item in
        guard let item else { return }
        view.pickedVideo = nil
        Task { await view.importLessonVideo(from: item) }
      }
      .fullScreenCover(isPresented: view.$showCameraCapture) {
        TeachingLessonCameraView(
          entry: view.entry, onComplete: view.finishLessonCapture)
      }
      .sheet(isPresented: view.$showDetailsEditor) {
        EntryDetailsEditor(entry: view.entry, save: view.updateDetails)
      }
      .sheet(isPresented: view.$showsSyncQueue) { SyncQueueView() }
  }
}
