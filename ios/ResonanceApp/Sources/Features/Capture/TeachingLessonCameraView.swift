import SwiftData
import SwiftUI

// Films one teaching lesson: consent and framing, then marks while it runs, then use it or film again.

struct TeachingLessonCameraView: View {
    let entry: LocalPracticeEntry
    let onComplete: (TeachingLessonCaptureResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var syncManager: SyncManager
    @StateObject private var camera = LessonCameraController()
    @State private var profile: CaptureProfile
    @State private var markers: [CaptureMarkerDraft] = []
    @State private var showsGuide = true
    /// Asked again for every take, because different people may be in the room.
    @State private var everyoneAgrees = false
    /// The video was used or deleted by the person.
    @State private var isDecided = false
    @State private var confirmsClosing = false
    @State private var confirmsReplacing = false

    init(
        entry: LocalPracticeEntry,
        onComplete: @escaping (TeachingLessonCaptureResult) -> Void
    ) {
        self.entry = entry
        self.onComplete = onComplete
        _profile = State(initialValue: entry.captureProfile ?? .teacherLearner)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                Color.black
                CameraPreview(camera: camera).accessibilityHidden(true)
                if showsGuide, camera.take == .idle, camera.isSessionReady { FramingGuide(profile: profile) }
            }
            .overlay(alignment: .top) { messages }
            controls
        }
        .foregroundStyle(AppTheme.ink)
        .background(AppTheme.paper.ignoresSafeArea())
        .tint(AppTheme.ink)
        // The surroundings stay dark, so that the picture can be judged.
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .task { await camera.prepare() }
        // The controls and the picture share one screen, which the largest sizes would leave no room for.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onDisappear(perform: leave)
        .onChange(of: camera.remainingSeconds) { previous, current in
            for limit in [120, 30] where previous > limit && current <= limit && camera.take == .recording {
                AccessibilityNotification.Announcement(remainingText).post()
            }
        }
        .confirmationDialog(closingQuestion, isPresented: $confirmsClosing, titleVisibility: .visible) {
            if case .finished = camera.take { Button("Use video", action: useVideo) }
            Button("Delete video", role: .destructive, action: deleteVideo)
            Button(camera.take == .recording ? "Keep filming" : "Cancel", role: .cancel) {}
        }
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack(spacing: AppTheme.Spacing.standard) {
            Button {
                if camera.take.hasUnsavedVideo { confirmsClosing = true } else { dismiss() }
            } label: {
                Text("Close").touchTarget()
            }
            Spacer(minLength: 0)
            if camera.take == .recording || camera.take == .finishing {
                Label { Text(verbatim: PlaybackTime.text(camera.elapsedSeconds)) } icon: { Image(systemName: "circle.fill") }
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(AppTheme.alert)
                    .accessibilityLabel("Filming")
                    .accessibilityValue(Text(verbatim: PlaybackTime.text(camera.elapsedSeconds)))
            }
            Spacer(minLength: 0)
            Button { showsGuide.toggle() } label: {
                Text(showsGuide ? "Hide guide" : "Show guide").touchTarget()
            }
                .opacity(camera.take == .idle ? 1 : 0)
                .disabled(camera.take != .idle)
        }
        .padding(.horizontal, AppTheme.Spacing.standard)
    }

    @ViewBuilder private var messages: some View {
        VStack(spacing: AppTheme.Spacing.small) {
            if let problem = camera.problem {
                Notice(.problem, title: problem) {
                    if camera.needsPermission, let settings = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Settings") { openURL(settings) }.buttonStyle(.secondaryCompact)
                    }
                }
            }
            if let notice = camera.notice { Notice(.information, title: notice) }
            if !camera.hasMicrophone, camera.take == .idle {
                Notice(.waiting, title: String(localized: "The microphone is off. This video will have no sound."))
            }
        }
        .background(AppTheme.paper)
        .padding(AppTheme.Spacing.standard)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            switch camera.take {
            case .idle: preparation
            case .recording, .finishing: filming
            case let .finished(url, seconds): result(url, seconds: seconds)
            }
        }
        .frame(maxWidth: AppTheme.readingWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(AppTheme.Spacing.standard)
    }

    // MARK: - Before

    @ViewBuilder private var preparation: some View {
        Toggle(isOn: $everyoneAgrees) {
            Text("Everyone who can be seen or heard agrees. For minors, a parent or guardian has agreed.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(AppTheme.reviewed)
        Picker("Camera view", selection: $profile) {
            ForEach(CaptureProfile.allCases) { Text(verbatim: $0.label).tag($0) }
        }
        .pickerStyle(.menu)
        Button(action: startFilming) {
            Label { Text("Start filming") } icon: {
                Image(systemName: "circle.fill").foregroundStyle(AppTheme.recordDot)
            }
        }
        .buttonStyle(.primaryAction)
        .disabled(!camera.isSessionReady || camera.problem != nil || !everyoneAgrees)
        .accessibilityHint(everyoneAgrees ? Text("Films until you stop") : Text("Confirm first that everyone agrees"))
        FootNote("One video can be about \(RecordingBudget.expectedMinutes) minutes long.")
    }

    // MARK: - While filming

    @ViewBuilder private var filming: some View {
        HStack(alignment: .firstTextBaseline) {
            if let last = lastMark {
                Text("Mark \(last.letter) at \(PlaybackTime.text(last.timeSeconds)): \(last.note)")
            } else {
                Text("Tap a word to set a mark at this moment.")
            }
            Spacer(minLength: AppTheme.Spacing.small)
            Text(verbatim: remainingText)
                .foregroundStyle(camera.remainingSeconds <= 120 ? AppTheme.waiting : AppTheme.soft)
        }
        .font(.footnote.weight(.semibold))
        ScrollView(.horizontal) {
            HStack(spacing: AppTheme.Spacing.small) {
                ForEach(CaptureMarkerKind.allCases) { kind in
                    Button { addMarker(kind) } label: { Text(verbatim: kind.label) }
                        .buttonStyle(.secondaryCompact)
                }
            }
        }
        .scrollIndicators(.hidden)
        .disabled(camera.take != .recording || markers.count >= ServerLimits.maxMarkers)
        ProgressView(value: camera.audioLevel)
            .tint(AppTheme.ink)
            .accessibilityHidden(true)
        // Stopping is always possible while a file is being written.
        Button(camera.take == .finishing ? "Saving" : "Stop and save", systemImage: "stop.fill", action: camera.stopRecording)
            .buttonStyle(.primaryAction)
            .disabled(camera.take == .finishing)
    }

    private var remainingText: String {
        let left = max(camera.remainingSeconds, 0)
        return left > 120
            ? String(localized: "\(left / 60) minutes left") : String(localized: "\(left) seconds left")
    }

    private var lastMark: TimelineMark? {
        guard let last = markers.last else { return nil }
        return timelineMarks.first { $0.id == last.id }
    }

    private var timelineMarks: [TimelineMark] {
        TimelineMark.lettered(markers.map { (id: $0.id, timeSeconds: $0.timeSeconds, note: $0.kind.label) })
    }

    // MARK: - Afterwards

    @ViewBuilder private func result(_ url: URL, seconds: Int) -> some View {
        Label("Video saved, \(PlaybackTime.text(seconds))", systemImage: "checkmark.circle.fill")
            .font(.headline)
        if !markers.isEmpty { Text("\(markers.count) marks").font(.subheadline).foregroundStyle(AppTheme.soft) }
        Button("Use video", action: useVideo).buttonStyle(.primaryAction)
        Button("Film again") { confirmsReplacing = true }
            .buttonStyle(.secondaryAction)
            .confirmationDialog("Replace the video?", isPresented: $confirmsReplacing, titleVisibility: .visible) {
                Button("Delete and film again", role: .destructive) {
                    camera.discardTake()
                    markers = []
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The video of \(PlaybackTime.text(seconds)) and its marks are deleted for good.")
            }
    }

    private var closingQuestion: String {
        if case .finished = camera.take { return String(localized: "What should happen to the video?") }
        return String(localized: "Stop filming and delete the video?")
    }

    // MARK: - Actions

    private func startFilming() {
        guard camera.startRecording(to: FileStore.createVideoFileURL(entryId: entry.id)) else { return }
        markers = []
        everyoneAgrees = false
    }

    private func addMarker(_ kind: CaptureMarkerKind) {
        guard camera.take == .recording, markers.count < ServerLimits.maxMarkers else { return }
        markers.append(
            CaptureMarkerDraft(id: UUID().uuidString, timeSeconds: camera.elapsedSeconds, kind: kind, note: nil))
        if let mark = lastMark {
            AccessibilityNotification.Announcement(
                String(localized: "Mark \(mark.letter) at \(PlaybackTime.text(mark.timeSeconds)): \(mark.note)")
            ).post()
        }
    }

    private func useVideo() {
        guard case let .finished(url, seconds) = camera.take else { return }
        isDecided = true
        onComplete(TeachingLessonCaptureResult(
            videoURL: url, captureProfile: profile, markers: markers, durationSeconds: seconds))
        dismiss()
    }

    private func deleteVideo() {
        isDecided = true
        camera.discardTake()
        dismiss()
    }

    /// Also runs when the screen is taken away, for example because the session ended. Then nobody chose
    /// to delete the video, so it is kept with the entry.
    private func leave() {
        guard !isDecided else { return camera.stopSession() }
        let (entry, profile, markers) = (entry, profile, markers)
        let (context, sync) = (modelContext, syncManager)
        camera.leave { url, seconds in
            guard entry.modelContext != nil, !entry.isDeleted else {
                FileStore.deleteFileIfExists(atPath: url.path)
                return
            }
            entry.attach(
                TeachingLessonCaptureResult(
                    videoURL: url, captureProfile: profile, markers: markers, durationSeconds: seconds),
                agreedAt: Date(), in: context)
            // Queueing saves the entry as well.
            sync.enqueue(type: .updateEntry, payload: .entry(.init(entryId: entry.id)))
        }
    }
}
