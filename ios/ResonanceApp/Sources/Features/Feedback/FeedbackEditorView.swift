import SwiftUI

// The form for one feedback: status, comment and marks.

struct FeedbackEditorView: View {
    @ObservedObject var editor: FeedbackEditor
    @ObservedObject var player: RecordingPlayer
    let recordingCount: Int
    /// True while a text field has the keyboard, so that single keys stay text.
    @Binding var isTyping: Bool
    let play: (FeedbackEditor.Mark) -> Void
    let send: () -> Void

    private enum Field: Hashable {
        case comment
        case note(UUID)
        case time(UUID)
    }

    @FocusState private var focus: Field?
    @State private var editedTimes: Set<UUID> = []
    @State private var confirmsDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.large) {
            statusChoice
            commentField
            markList
            actions
        }
        .onChange(of: focus) { _, focus in isTyping = focus != nil }
        .onDisappear { isTyping = false }
        .onChange(of: editor.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
    }

    private var statusChoice: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading("Status")
            ForEach([FeedbackStatus.accepted, .needsRevision, .nextGoal], id: \.self) { status in
                let isSelected = editor.status == status
                Button { editor.status = status } label: {
                    HStack(spacing: AppTheme.Spacing.medium) {
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                            .accessibilityHidden(true)
                        FeedbackStatusLabel(status: status)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: AppTheme.minimumTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var commentField: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            SectionHeading("Comment")
            TextEditor(text: $editor.comment)
                .focused($focus, equals: .comment)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .outlinedField()
                .accessibilityLabel("Comment")
            let length = editor.commentLength
            if length > ServerLimits.maxCommentLength - 500 {
                let isTooLong = length > ServerLimits.maxCommentLength
                Label {
                    Text(
                        isTooLong
                            ? String(localized: "Too long to send: \(length) of \(ServerLimits.maxCommentLength) characters")
                            : String(localized: "\(length) of \(ServerLimits.maxCommentLength) characters")
                    )
                } icon: {
                    Image(systemName: isTooLong ? "exclamationmark.triangle.fill" : "info.circle")
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isTooLong ? AppTheme.alert : AppTheme.soft)
            }
        }
    }

    private var markList: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            SectionHeading("Marks")
            ForEach(editor.orderedMarks) { mark in
                markRow(mark)
                SectionRule()
            }
            Button(action: setMark) {
                Label("Set mark at \(PlaybackTime.text(player.currentTime))", systemImage: "plus")
                    .monospacedDigit()
            }
            .buttonStyle(.secondaryAction)
            .keyboardShortcut("m", modifiers: .command)
            .disabled(!canSetMark)
            if let hint = markHint {
                Text(verbatim: hint)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func markRow(_ mark: FeedbackEditor.Mark) -> some View {
        let letter = editor.letter(for: mark)
        let time = mark.seconds.map { PlaybackTime.text($0) } ?? mark.time
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            HStack(spacing: AppTheme.Spacing.small) {
                RehearsalMark(letter: letter)
                Button { play(mark) } label: {
                    Label { Text(verbatim: time).monospacedDigit() } icon: { Image(systemName: "play.fill") }
                        .touchTarget()
                }
                .buttonStyle(.plain)
                .disabled(mark.seconds == nil)
                .accessibilityLabel("Play mark \(letter) from \(time)")
                Spacer(minLength: 0)
                iconButton("Change the time of mark \(letter)", symbol: "pencil") {
                    editedTimes.formSymmetricDifference([mark.id])
                }
                iconButton("Remove mark \(letter)", symbol: "trash") { editor.removeMark(mark.id) }
            }
            if editedTimes.contains(mark.id) || mark.seconds == nil {
                TextField("Minutes and seconds", text: binding(mark.id, \.time))
                    .keyboardType(.numbersAndPunctuation)
                    .focused($focus, equals: .time(mark.id))
                    .outlinedField()
                    .accessibilityLabel("Time of mark \(letter)")
            }
            TextField("Note", text: binding(mark.id, \.text), axis: .vertical)
                .focused($focus, equals: .note(mark.id))
                .outlinedField()
                .accessibilityLabel("Note for mark \(letter)")
        }
    }

    private func iconButton(_ label: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).touchTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// By ID, because the rows change their order while a time is edited.
    private func binding(_ id: UUID, _ path: WritableKeyPath<FeedbackEditor.Mark, String>) -> Binding<String> {
        Binding(
            get: { editor.marks.first { $0.id == id }?[keyPath: path] ?? "" },
            set: { value in
                guard let index = editor.marks.firstIndex(where: { $0.id == id }) else { return }
                editor.marks[index][keyPath: path] = value
            }
        )
    }

    private var isRecordingReady: Bool {
        player.recordingID != nil && !player.isLoading && player.errorMessage == nil
    }

    private var isOtherRecording: Bool {
        guard recordingCount > 1, let marked = editor.markedRecordingID else { return false }
        return player.recordingID != marked
    }

    private var canSetMark: Bool {
        isRecordingReady && !isOtherRecording && editor.marks.count < ServerLimits.maxMarkers
    }

    private var markHint: String? {
        if editor.marks.count >= ServerLimits.maxMarkers {
            return String(localized: "Use at most \(ServerLimits.maxMarkers) marks.")
        }
        if isOtherRecording {
            return String(localized: "The marks of one feedback belong to one recording. Send it, then write another for this recording.")
        }
        return isRecordingReady ? nil : String(localized: "Load a recording to set a mark.")
    }

    private func setMark() {
        guard canSetMark, let recordingID = player.recordingID else { return }
        let mark = editor.addMark(at: player.currentTime, recordingID: recordingID)
        focus = .note(mark.id)
        AccessibilityNotification.Announcement(
            String(localized: "Mark \(editor.letter(for: mark)) set at \(PlaybackTime.text(mark.seconds ?? 0))")
        ).post()
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            if let problem = editor.problem {
                Notice(.problem, title: problem)
            }
            Button("Send feedback", action: send)
                .buttonStyle(.primaryAction)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!editor.canSend)
            if editor.status == nil {
                FootNote("Choose a status to send.")
            } else if editor.commentLength == 0 {
                FootNote("Write a comment to send.")
            }
            FootNote("Only the student and the teachers of this course see the feedback.")
            if editor.hasDraft {
                Button("Discard draft", role: .destructive) { confirmsDiscard = true }
                    .buttonStyle(.destructiveAction)
                    .confirmationDialog("Discard this draft?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                        Button("Discard draft", role: .destructive, action: editor.discard)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The comment and marks you wrote for this submission are deleted.")
                    }
            }
        }
    }
}
