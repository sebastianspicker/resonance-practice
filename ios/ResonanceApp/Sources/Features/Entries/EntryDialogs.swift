import SwiftUI

/// Changes what the student entered before recording. Drafts only.
struct EntryDetailsEditor: View {
  let entry: LocalPracticeEntry
  let save: (NewEntryDraft) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var goalText: String
  @State private var practiceDate: Date
  @State private var durationMinutes: String
  @State private var tags: String
  @State private var problem: String?

  init(entry: LocalPracticeEntry, save: @escaping (NewEntryDraft) -> Void) {
    self.entry = entry
    self.save = save
    _goalText = State(initialValue: entry.goalText)
    _practiceDate = State(initialValue: entry.practiceDate)
    _durationMinutes = State(initialValue: entry.durationSeconds.map { String($0 / 60) } ?? "")
    _tags = State(initialValue: entry.tags.joined(separator: ", "))
  }

  var body: some View {
    NavigationStack {
      Form {
        if let problem {
          Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .foregroundStyle(AppTheme.alert)
        }
        Section("Goal") {
          TextField("What are you practising?", text: $goalText, axis: .vertical).lineLimit(2...8)
        }
        Section {
          DatePicker("Date", selection: $practiceDate)
          LabeledContent("Minutes") {
            TextField("Optional", text: $durationMinutes)
              .keyboardType(.numberPad)
              .multilineTextAlignment(.trailing)
              .accessibilityLabel("Practice time in minutes, optional")
          }
          LabeledContent("Tags") {
            TextField("Separate with commas", text: $tags).multilineTextAlignment(.trailing)
          }
        }
      }
      .navigationTitle("Edit details")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Save", action: validateAndSave) }
      }
    }
    .tint(AppTheme.ink)
  }

  private func validateAndSave() {
    let draft = NewEntryDraft(
      courseId: entry.courseId, goalText: goalText, practiceDate: practiceDate, durationMinutes: durationMinutes,
      tags: tags, entryKind: entry.kind, consentConfirmed: false,
      captureProfile: entry.captureProfile ?? .teacherLearner)
    do {
      try draft.validate()
      save(draft)
      dismiss()
    } catch let error as NewEntryDraftValidationError {
      problem = error.message
    } catch {
      problem = ErrorText.message(for: error)
    }
  }
}

struct EntryConflictNotice: View {
  let reload: () -> Void
  let duplicate: () -> Void
  @State private var confirmsReload = false

  var body: some View {
    Notice(
      .problem, title: String(localized: "Changed on another device"),
      message: String(localized: "Your changes here have not been sent. Take the other version, or keep yours as a new draft. Recordings are not copied into the new draft.")
    ) {
      ViewThatFits(in: .horizontal) {
        HStack { buttons }
        VStack(alignment: .leading) { buttons }
      }
    }
    .confirmationDialog("Discard your changes?", isPresented: $confirmsReload, titleVisibility: .visible) {
      Button("Take the other version", role: .destructive, action: reload)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your unsent changes to this entry are deleted from this device.")
    }
  }

  @ViewBuilder private var buttons: some View {
    Button("Keep mine as new draft", action: duplicate).buttonStyle(.primaryCompact)
    Button("Take the other version") { confirmsReload = true }.buttonStyle(.secondaryCompact)
  }
}
