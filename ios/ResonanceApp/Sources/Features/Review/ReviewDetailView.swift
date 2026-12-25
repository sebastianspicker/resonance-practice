import SwiftData
import SwiftUI

// One submission: the recording with the student's words, and the feedback for it.

struct ReviewDetailView: View {
    enum Layout { case columns, stacked }

    /// Whose marks the timeline shows.
    enum MarkSource: Equatable {
        case draft
        case feedback(String)
        case own
    }

    let entry: ReviewQueueEntry
    let layout: Layout
    @ObservedObject var model: ReviewQueueModel
    var presetQueued: Set<String> = []
    var prefill: FeedbackPrefill?
    var isLive = true

    @Environment(\.apiClient) var apiClient
    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var syncManager: SyncManager
    @EnvironmentObject var networkMonitor: NetworkMonitor
    @Query var queueItems: [SyncQueueItem]
    @Query private var writtenFeedback: [LocalFeedback]
    @StateObject var player = RecordingPlayer()
    @StateObject private var editor = FeedbackEditor()
    @StateObject var given = GivenFeedback()
    @State private var shownMarks: MarkSource?
    @State private var captureMarkers: [CaptureMarkerResponse] = []
    @State private var captureMarkersFailed = false
    @State private var writingAnother = false
    @State private var isTyping = false
    /// The version the deletion will be confirmed for.
    @State var deletionVersion: Int?
    @State var reloadedVersion: Int?
    @State var isPreparingDeletion = false
    @State var deletionProblem: String?

    var outbox: ReviewOutbox {
        ReviewOutbox.current(
            items: queueItems, written: writtenFeedback, ownerId: authManager.session?.userId ?? "",
            queued: presetQueued)
    }

    private var isReviewed: Bool { model.scope?.status == .reviewed }

    var body: some View {
        page
            .background(AppTheme.paper)
            .foregroundStyle(AppTheme.ink)
            .background { shortcuts }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { actionsMenu }
            }
            .modifier(DeletionConfirmation(view: self))
            .onAppear(perform: openEditor)
            .task { await loadOnce() }
            .onDisappear {
                editor.flush()
                player.stop()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { editor.flush() }
            }
            .onChange(of: editor.marks.count) { shownMarks = nil }
            // Nobody should delete feedback that a colleague added and this screen has not shown.
            .onChange(of: entry.version) { Task { await reloadFeedback() } }
            .onChange(of: syncManager.lastSyncedAt) { Task { await reloadFeedback() } }
            .onChange(of: networkMonitor.isOnline) { _, isOnline in
                if isOnline, given.problem != nil { Task { await reloadFeedback() } }
            }
    }

    // MARK: - Layout

    @ViewBuilder private var page: some View {
        switch layout {
        case .columns:
            HStack(spacing: 0) {
                ScrollView {
                    recordingColumn.padding(AppTheme.Spacing.large)
                }
                .frame(maxWidth: .infinity)
                PaneDivider()
                ScrollView {
                    feedbackColumn.padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(width: 360)
            }
        case .stacked:
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.large) {
                    recordingColumn
                    feedbackColumn.ruledSection()
                }
                .frame(maxWidth: AppTheme.readingWidth)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(entry.studentName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var shortcuts: some View {
        ZStack {
            Button("Play or pause", action: togglePlayCurrent)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(isTyping)
            Button("Back 5 seconds") { player.skip(by: -5) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(isTyping || player.recordingID == nil)
            Button("Forward 5 seconds") { player.skip(by: 5) }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(isTyping || player.recordingID == nil)
            Button("Next submission") { model.step(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous submission") { model.step(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Recording

    private var recordingColumn: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.large) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.tight) {
                // One after the other, the name is the title of the screen.
                if layout == .columns {
                    Text(verbatim: entry.studentName).font(.subheadline.weight(.semibold))
                }
                Text(verbatim: entry.dateAndLength)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(AppTheme.soft)
                Text(verbatim: entry.goalText)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if entry.artifacts.isEmpty {
                Text("This submission has no recording.").foregroundStyle(AppTheme.soft)
            }
            if captureMarkersFailed {
                Notice(.information, title: String(localized: "The student's marks could not be loaded")) {
                    Button("Try again") { Task { await loadCaptureMarkers() } }
                        .buttonStyle(.secondaryCompact)
                }
            }
            ForEach(Array(entry.artifacts.enumerated()), id: \.element.id) { index, artifact in
                recording(artifact, number: entry.artifacts.count > 1 ? index + 1 : nil)
            }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
                SectionHeading("Reflection")
                if let notes = entry.notes, !notes.isEmpty {
                    Text(verbatim: notes)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    Text("No reflection was added.").foregroundStyle(AppTheme.soft)
                }
            }
            .ruledSection()
        }
    }

    private func recording(_ artifact: ArtifactResponse, number: Int?) -> some View {
        let isVideo = artifact.type == ArtifactType.video.rawValue
        let ownMarks = ownMarks(for: artifact)
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            title(isVideo: isVideo, number: number).font(.headline).accessibilityAddTraits(.isHeader)
            RecordingPanel(
                recordingID: artifact.id, isVideo: isVideo,
                expectedDuration: TimeInterval(artifact.durationSeconds), player: player,
                marks: timelineMarks(for: artifact),
                toggle: { toggle(artifact) },
                seek: { seek(artifact, to: $0) },
                playFrom: { play(artifact, from: $0) })
            HStack(spacing: AppTheme.Spacing.medium) {
                skipButton("Back 5 seconds", symbol: "gobackward.5", by: -5, artifact: artifact)
                skipButton("Forward 5 seconds", symbol: "goforward.5", by: 5, artifact: artifact)
            }
            if !ownMarks.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Marks set by the student").font(.subheadline).foregroundStyle(AppTheme.soft)
                    MarkList(
                        marks: ownMarks, recordingID: artifact.id, player: player,
                        isShown: timelineMarks(for: artifact) == ownMarks,
                        play: { mark in
                            shownMarks = .own
                            play(artifact, from: TimeInterval(mark.timeSeconds))
                        })
                }
            }
        }
        .ruledSection()
    }

    private func title(isVideo: Bool, number: Int?) -> Text {
        switch (isVideo, number) {
        case (false, nil): Text("Recording")
        case let (false, number?): Text("Recording \(number)")
        case (true, nil): Text("Video")
        case let (true, number?): Text("Video \(number)")
        }
    }

    private func skipButton(
        _ label: LocalizedStringKey, symbol: String, by seconds: TimeInterval, artifact: ArtifactResponse
    ) -> some View {
        Button { player.skip(by: seconds) } label: {
            Label(label, systemImage: symbol).labelStyle(.iconOnly).font(.title3)
        }
        .buttonStyle(.secondaryCompact)
        .disabled(player.recordingID != artifact.id)
    }

    // MARK: - Playback

    private func load(_ artifact: ArtifactResponse, at time: TimeInterval, thenPlay: Bool) {
        guard isLive else { return }
        let source = RecordingSource(apiClient: apiClient, authManager: authManager)
        let id = artifact.id
        player.load(id, expectedDuration: TimeInterval(artifact.durationSeconds), at: time, thenPlay: thenPlay) {
            try await source.url(artifactID: id)
        }
    }

    private func isLoaded(_ artifact: ArtifactResponse) -> Bool {
        player.recordingID == artifact.id && player.errorMessage == nil
    }

    private func toggle(_ artifact: ArtifactResponse) {
        if isLoaded(artifact) {
            player.togglePlayback()
        } else {
            load(artifact, at: 0, thenPlay: true)
        }
    }

    private func togglePlayCurrent() {
        let current = entry.artifacts.first { $0.id == player.recordingID } ?? entry.artifacts.first
        if let current { toggle(current) }
    }

    private func seek(_ artifact: ArtifactResponse, to time: TimeInterval) {
        if isLoaded(artifact) {
            player.seek(to: time)
        } else {
            load(artifact, at: time, thenPlay: false)
        }
    }

    private func play(_ artifact: ArtifactResponse, from time: TimeInterval) {
        if isLoaded(artifact) {
            player.play(from: time)
        } else {
            load(artifact, at: time, thenPlay: true)
        }
    }

    // MARK: - Marks

    /// The recording that feedback for the entry or for one recording is about.
    private func recording(forTarget targetID: String) -> ArtifactResponse? {
        // A recording that was withdrawn has no substitute: its marks fit no other one.
        targetID == entry.id ? entry.artifacts.first : entry.artifacts.first { $0.id == targetID }
    }

    private func ownMarks(for artifact: ArtifactResponse) -> [TimelineMark] {
        TimelineMark.lettered(
            captureMarkers.filter { $0.artifactId == artifact.id }.map { marker in
                let kind = CaptureMarkerKind(rawValue: marker.kind)?.label ?? marker.kind
                let note = marker.note.map { ": \($0)" } ?? ""
                return (id: marker.id, timeSeconds: marker.timeSeconds, note: kind + note)
            })
    }

    /// The chosen marks, or else the draft, the newest feedback, or the student's own.
    private func timelineMarks(for artifact: ArtifactResponse) -> [TimelineMark] {
        if shownMarks == .own { return ownMarks(for: artifact) }
        // Feedback still on its way first, because it is the newest.
        let answers = (pending.map { (id: $0.feedback.id, target: $0.feedback.targetId, marks: $0.feedback.timelineMarks) }
            + given.items.map { (id: $0.id, target: $0.targetId, marks: $0.timelineMarks) })
            .filter { !$0.marks.isEmpty && recording(forTarget: $0.target)?.id == artifact.id }
        if case let .feedback(id) = shownMarks, let chosen = answers.first(where: { $0.id == id }) {
            return chosen.marks
        }
        let draft = showsEditor ? editor.timelineMarks(recordingID: artifact.id) : []
        if !draft.isEmpty { return draft }
        return answers.first?.marks ?? ownMarks(for: artifact)
    }

    private func markList(_ marks: [TimelineMark], targetID: String, feedbackID: String) -> some View {
        let artifact = recording(forTarget: targetID)
        return VStack(alignment: .leading, spacing: 0) {
            MarkList(
                marks: marks, recordingID: artifact?.id, player: player,
                isShown: artifact.map { timelineMarks(for: $0) == marks } ?? false,
                play: { mark in
                    guard let artifact else { return }
                    shownMarks = .feedback(feedbackID)
                    play(artifact, from: TimeInterval(mark.timeSeconds))
                })
        }
    }

    // MARK: - Feedback

    private var isBeingDeleted: Bool { outbox.deletions[entry.id] == .waiting }

    private var isAnswered: Bool {
        isReviewed || outbox.delivery(for: entry) != nil || !given.items.isEmpty
    }

    private var showsEditor: Bool {
        !isBeingDeleted && (!isAnswered || writingAnother || editor.hasDraft || prefill != nil)
    }

    /// Feedback from this device that the server has not accepted yet.
    private var pending: [(item: SyncQueueItem, feedback: LocalFeedback)] {
        return queueItems.compactMap { item in
            guard item.taskType == .postFeedback, item.ownerId == authManager.session?.userId,
                  let decoded = try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: .postFeedback),
                  case let .feedback(payload) = decoded.envelope.payload,
                  let feedback = writtenFeedback.first(where: { $0.id == payload.feedbackId }),
                  feedback.entryId == entry.id || payload.targetId == entry.id
                    || entry.artifacts.contains(where: { $0.id == payload.targetId })
            else { return nil }
            return (item, feedback)
        }
    }

    private var feedbackColumn: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.large) {
            Text("Feedback")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            answeredNotice
            deletionNotice
            if let problem = given.problem {
                Notice(.information, title: problem) {
                    Button("Try again") { Task { await reloadFeedback() } }
                        .buttonStyle(.secondaryCompact)
                        .disabled(given.isLoading)
                }
            }
            if given.isLoading, given.items.isEmpty {
                ProgressView("Loading feedback").frame(maxWidth: .infinity)
            }
            pendingFeedback
            ForEach(given.items, id: \.id) { item in
                GivenFeedbackView(
                    teacherName: item.teacherName, date: item.createdAt,
                    status: FeedbackStatus(rawValue: item.status) ?? .accepted, comment: item.commentsText
                ) {
                    markList(item.timelineMarks, targetID: item.targetId, feedbackID: item.id)
                }
                .ruledSection()
            }
            if given.nextCursor != nil {
                Button("Load more feedback") { Task { await given.loadMore(using: fetchFeedback) } }
                    .buttonStyle(.secondaryAction)
                    .disabled(given.isLoading)
            }
            if showsEditor {
                FeedbackEditorView(
                    editor: editor, player: player, recordingCount: entry.artifacts.count, isTyping: $isTyping,
                    play: { mark in
                        guard let seconds = mark.seconds,
                              let artifact = recording(forTarget: mark.recordingID ?? entry.id) else { return }
                        shownMarks = .draft
                        play(artifact, from: TimeInterval(seconds))
                    },
                    send: send
                )
            } else if !isBeingDeleted {
                Button("Write another") { writingAnother = true }
                    .buttonStyle(.secondaryAction)
            }
        }
    }

    @ViewBuilder private var answeredNotice: some View {
        if let answered = model.lastAnswered, answered.id != entry.id {
            switch outbox.delivery(for: answered) {
            case .waiting:
                Notice(.waiting, title: String(localized: "Feedback for \(answered.studentName) is waiting to send"))
            case .failed:
                Notice(.problem, title: String(localized: "Feedback for \(answered.studentName) was not sent"))
            case .sent, nil:
                Notice(.information, title: String(localized: "Feedback for \(answered.studentName) was saved"))
            }
        }
    }

    @ViewBuilder private var pendingFeedback: some View {
        let pending = pending
        ForEach(pending, id: \.item.id) { item, feedback in
            VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
                if item.queueStatus == .failed {
                    Notice(
                        .problem, title: String(localized: "Feedback not sent"),
                        message: SyncErrorText.message(for: item.lastError)
                    ) {
                        Button("Try again", action: syncManager.retryFailedItems).buttonStyle(.secondaryCompact)
                    }
                } else {
                    StatusLabel(status: .feedbackQueued)
                }
                GivenFeedbackView(
                    teacherName: feedback.teacherName, date: feedback.createdAt, status: feedback.status,
                    comment: feedback.commentsText
                ) {
                    markList(feedback.timelineMarks, targetID: feedback.targetId, feedbackID: feedback.id)
                }
            }
            .ruledSection()
        }
        if pending.isEmpty, presetQueued.contains(entry.id) {
            StatusLabel(status: .feedbackQueued)
        }
    }

    // MARK: - Actions

    private func openEditor() {
        let ownerId = authManager.session?.userId ?? ""
        let store = isLive ? FeedbackDraftStore(modelContext: modelContext, ownerId: ownerId) : nil
        editor.open(entry: entry, store: store, prefill: prefill)
        // The form stays open while its draft is edited, also when it is emptied.
        if editor.hasDraft { writingAnother = true }
    }

    private func loadOnce() async {
        guard isLive else { return }
        if player.recordingID == nil, let first = entry.artifacts.first {
            load(first, at: 0, thenPlay: false)
        }
        await reloadFeedback()
        await loadCaptureMarkers()
    }

    var fetchFeedback: GivenFeedback.Fetch {
        { [apiClient, authManager, id = entry.id] cursor in
            try await authManager.withAccessToken { token in
                try await apiClient.fetchFeedback(accessToken: token, entryId: id, cursor: cursor)
            }
        }
    }

    func reloadFeedback() async {
        guard isLive else { return }
        await given.reload(using: fetchFeedback)
    }

    /// The submission as it is on the server now.
    func loadEntry() async throws -> EntryResponse {
        try await authManager.withAccessToken { [apiClient, id = entry.id] token in
            try await apiClient.fetchEntry(accessToken: token, entryId: id)
        }
    }

    private func loadCaptureMarkers() async {
        guard (entry.captureMarkerCount ?? 0) > 0 else { return }
        captureMarkersFailed = false
        do {
            captureMarkers = try await loadEntry().captureMarkers ?? []
        } catch {
            if !Task.isCancelled { captureMarkersFailed = true }
        }
    }

    private func send() {
        guard isLive else { return }
        let sent = editor.send(
            entry: entry, teacherName: authManager.session?.displayName ?? "",
            modelContext: modelContext, syncManager: syncManager)
        guard sent else { return }
        writingAnother = false
        advance()
    }

    /// Confirms in place and moves on to the next submission that has no answer yet.
    private func advance() {
        guard !isReviewed else {
            AccessibilityNotification.Announcement(String(localized: "Feedback saved")).post()
            return
        }
        let current = outbox
        let next = model.next(after: entry) { current.needsAnswer($0) }
        model.lastAnswered = entry
        if let next {
            model.selection = next
            AccessibilityNotification.Announcement(
                String(localized: "Feedback for \(entry.studentName) saved. Next: \(next.studentName)")
            ).post()
        } else {
            AccessibilityNotification.Announcement(
                model.hasMore
                    ? String(localized: "Feedback for \(entry.studentName) was saved")
                    : String(localized: "Feedback for \(entry.studentName) saved. No other submission is waiting.")
            ).post()
        }
    }
}
