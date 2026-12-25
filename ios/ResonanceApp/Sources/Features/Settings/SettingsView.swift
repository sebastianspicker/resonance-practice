import SwiftData
import SwiftUI

// Shows account, privacy, and debug settings; App supplies the sign-out and demo-data actions.

/// Debug-only demo-data hooks supplied by the app composition.
struct SettingsDemoDataActions {
    let load: (_ roleInCourse: String) throws -> Void
    let clear: () throws -> Void
}

struct SettingsView: View {
    let signOut: () async -> Void
    let signOutAndDeleteLocalData: () async -> Void
    let demoData: SettingsDemoDataActions?
    @EnvironmentObject var authManager: AuthManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsSignOut = false
    @State private var confirmsDeletion = false
    @State private var unsyncedWork: UnsyncedLocalWork?

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    if let session = authManager.session {
                        LabeledContent("Signed in as", value: session.displayName)
                    }
                    Button("Sign out") {
                        countUnsyncedWork()
                        confirmsSignOut = true
                    }
                    .confirmationDialog("Sign out?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("Sign out") { Task { await signOut() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(verbatim: keepingMessage)
                    }
                }
                Section {
                    Button("Sign out and delete data", role: .destructive) {
                        countUnsyncedWork()
                        confirmsDeletion = true
                    }
                    .foregroundStyle(AppTheme.alert)
                    .confirmationDialog(
                        "Delete everything on this device?", isPresented: $confirmsDeletion, titleVisibility: .visible
                    ) {
                        Button("Sign out and delete", role: .destructive) { Task { await signOutAndDeleteLocalData() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(verbatim: "\(UnsyncedWorkText.title(for: unsyncedWork)). \(UnsyncedWorkText.advice(for: unsyncedWork))")
                    }
                } footer: {
                    Text("For a device that you hand on or share. It removes entries, recordings and the calendar subscription from this device.")
                }
                Section("Privacy") {
                    Text("Audio recordings are sent to your institution’s server as soon as you are online, lesson videos when you submit the entry. Teachers see an entry only after you submit it. Resonance collects no usage data.")
                        .font(.subheadline)
                }
#if DEBUG
                if let demoData { DemoDataSection(actions: demoData, role: authManager.session?.globalRole) }
#endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(AppTheme.ink)
    }

    private var keepingMessage: String {
        let otherDevices = String(localized: "Signing out also ends your sessions on other devices.")
        guard let unsyncedWork, !unsyncedWork.isEmpty else {
            return String(localized: "Your entries stay on this device for your next sign-in.") + " " + otherDevices
        }
        var sentences = [UnsyncedWorkText.title(for: unsyncedWork) + "."]
        if unsyncedWork.feedbackDrafts > 0 {
            sentences.append(String(localized: "Feedback drafts stay on this device until you send them."))
        }
        if unsyncedWork != UnsyncedLocalWork(feedbackDrafts: unsyncedWork.feedbackDrafts) {
            sentences.append(String(localized: "What is waiting stays on this device and is sent when you sign in here again."))
        }
        return (sentences + [otherDevices]).joined(separator: " ")
    }

    private func countUnsyncedWork() {
        unsyncedWork = try? UnsyncedLocalWork.count(in: modelContext)
    }
}

#if DEBUG
/// Developer tools, not localized.
private struct DemoDataSection: View {
    let actions: SettingsDemoDataActions
    let role: String?
    @State private var result: String?

    var body: some View {
        Section {
            Button { run("Loaded") { try actions.load(role == "teacher" ? "teacher" : "student") } } label: {
                Text(verbatim: "Load demo data")
            }
            Button { run("Cleared") { try actions.clear() } } label: { Text(verbatim: "Clear demo data") }
            if let result { Text(verbatim: result).font(.footnote).foregroundStyle(AppTheme.soft) }
        } header: {
            Text(verbatim: "Debug")
        } footer: {
            Text(verbatim: ServiceConfiguration.apiBaseURL.absoluteString).textSelection(.enabled)
        }
    }

    private func run(_ done: String, _ action: () throws -> Void) {
        do {
            try action()
            result = done
        } catch {
            result = error.localizedDescription
        }
    }
}
#endif
