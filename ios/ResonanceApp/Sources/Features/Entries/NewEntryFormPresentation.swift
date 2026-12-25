import SwiftUI

// The first step of a new entry: the goal, and a few plain rows for everything optional.

struct NewEntryFormPresentation: View {
    let wrapsInNavigationStack: Bool
    let courseTitle: String?
    @Binding var goalText: String
    @Binding var practiceDate: Date
    @Binding var durationMinutes: String
    @Binding var tags: String
    @Binding var entryKind: EntryKind
    @Binding var consentConfirmed: Bool
    @Binding var captureProfile: CaptureProfile
    let validationError: NewEntryDraftValidationError?
    let saveProblem: String?
    var focusedField: FocusState<NewEntryDraftField?>.Binding
    @Binding var confirmDiscard: Bool
    let hasUnsavedChanges: Bool
    let isSaving: Bool
    @Binding var showsCreatedEntry: Bool
    let createdEntry: LocalPracticeEntry?
    let onCancel: () -> Void
    let onSave: () -> Void
    let onRecord: () -> Void
    let onDiscard: () -> Void
    let onEntryFinish: () -> Void

    /// The created entry is stored, so only the form itself has text to lose.
    private var guardsDismissal: Bool { hasUnsavedChanges && !showsCreatedEntry }

    var body: some View {
        Group {
            if wrapsInNavigationStack {
                NavigationStack { form }
            } else {
                form
            }
        }
        .interactiveDismissDisabled(guardsDismissal)
        .background(SwipeDismissGuard(isActive: guardsDismissal) { confirmDiscard = true })
    }

    private var form: some View {
        FlowPage(showsActions: focusedField.wrappedValue == nil) {
            PracticeStepBar(current: .goal)
            Text(entryKind == .practice ? "What are you practising?" : "What will you teach?")
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let saveProblem {
                Notice(.problem, title: String(localized: "Entry not saved"), message: saveProblem)
            }
            goalField
            VStack(alignment: .leading, spacing: 0) {
                SectionRule()
                detailRows
            }
            if entryKind == .teachingLesson {
                NewEntryLessonConsent(consentConfirmed: $consentConfirmed, captureProfile: $captureProfile)
            }
        } actions: {
            Button("Prepare recording", action: onRecord)
                .buttonStyle(.primaryAction)
                .disabled(isSaving)
            Button("Save as draft", action: onSave)
                .buttonStyle(.secondaryAction)
                .disabled(isSaving)
            FootNote("Only you can see it until you submit.")
        }
        .navigationTitle(courseTitle ?? String(localized: "Course unavailable"))
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField.wrappedValue = nil }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
        .confirmationDialog("Discard this entry?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard entry", role: .destructive, action: onDiscard)
            Button("Keep editing", role: .cancel) {}
        }
        .navigationDestination(isPresented: $showsCreatedEntry) {
            if let createdEntry {
                EntryDetailView(
                    entry: createdEntry,
                    initialSection: "guided-record",
                    onFinish: onEntryFinish
                )
            }
        }
    }

    private var goalField: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            TextField("What do you want to work on?", text: $goalText, axis: .vertical)
                .lineLimit(3...8)
                .focused(focusedField, equals: .goal)
                .outlinedField()
                .accessibilityLabel("Goal")
            problem(for: .goal)
        }
    }

    @ViewBuilder private var detailRows: some View {
        NewEntryRow(title: "Kind") {
            Picker("Kind", selection: $entryKind) {
                Text("Practice").tag(EntryKind.practice)
                Text("Teaching lesson").tag(EntryKind.teachingLesson)
            }
            .labelsHidden()
        }
        NewEntryRow(title: "Date") {
            DatePicker("Date", selection: $practiceDate, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
        }
        NewEntryRow(title: "Minutes") {
            TextField("Optional", text: $durationMinutes)
                .keyboardType(.numberPad)
                .focused(focusedField, equals: .duration)
                .accessibilityLabel("Minutes")
        }
        problem(for: .duration)
        NewEntryRow(title: "Tags") {
            TextField("Optional, separated by commas", text: $tags, axis: .vertical)
                .focused(focusedField, equals: .tags)
                .accessibilityLabel("Tags")
        }
        problem(for: .tags)
    }

    @ViewBuilder private func problem(for field: NewEntryDraftField) -> some View {
        if let validationError, validationError.field == field {
            Label { Text(verbatim: validationError.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.alert)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, AppTheme.Spacing.tight)
        }
    }
}

/// Label and control on one ruled line; stacked at the largest text sizes.
private struct NewEntryRow<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppTheme.Spacing.tight))
            : AnyLayout(HStackLayout(spacing: AppTheme.Spacing.standard))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Text(title).accessibilityHidden(true)
                content()
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            }
            .padding(.vertical, AppTheme.Spacing.small)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            SectionRule()
        }
    }
}

/// What has to be settled before a lesson is filmed.
private struct NewEntryLessonConsent: View {
    @Binding var consentConfirmed: Bool
    @Binding var captureProfile: CaptureProfile

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            SectionHeading("Consent")
            Toggle(isOn: $consentConfirmed) {
                Text("Everyone who can be seen or heard has agreed to this recording. For minors, a parent or guardian has agreed.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(AppTheme.reviewed)
            FootNote("Only this course reviews the video. A draft can be saved without consent; filming and submitting need it.")
            NewEntryRow(title: "Camera view") {
                Picker("Camera view", selection: $captureProfile) {
                    ForEach(CaptureProfile.allCases) { Text(verbatim: $0.label).tag($0) }
                }
                .labelsHidden()
            }
        }
        .ruledSection()
    }
}
