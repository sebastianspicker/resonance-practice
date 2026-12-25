import SwiftUI
import SwiftData

// Selects the signed-in app shell or login surface from the current authentication state.

struct ContentView: View {
    /// How the stored data on this device relates to the signed-in person.
    private enum ProfileState: Equatable {
        case preparing
        case ready(userId: String)
        case ownedByAnotherAccount(userId: String)
        case failed(userId: String, message: String)
    }

    let modelContext: ModelContext
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var syncManager: SyncManager
    @EnvironmentObject var errorReporter: ErrorReporter
    @Environment(\.scenePhase) private var scenePhase
#if RESONANCE_SCREENSHOTS
    @State private var didPrepareScreenshotData = false
#endif
    @State private var profile = ProfileState.preparing

    var body: some View {
        content
            .task {
#if RESONANCE_SCREENSHOTS
                await prepareScreenshotModeIfNeeded()
#endif
                prepareLocalProfile()
            }
            .onChange(of: authManager.session?.userId) {
                syncManager.invalidateProcessing()
                prepareLocalProfile()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active, isReady { syncManager.scheduleProcessing() }
            }
#if RESONANCE_SCREENSHOTS
            .onReceive(appState.networkMonitor.$isOnline) { isOnline in
                if isOnline, ScreenshotScenario.current?.needsOfflineGuidedPracticeState == true {
                    Task { @MainActor in appState.networkMonitor.isOnline = false }
                }
            }
#endif
            .alert("Something went wrong", isPresented: $errorReporter.showErrorAlert) {
                Button("OK") { errorReporter.clear() }
            } message: {
                if let message = errorReporter.lastErrorMessage { Text(verbatim: message) }
            }
            .tint(AppTheme.ink)
    }

    @ViewBuilder private var content: some View {
        if authManager.session == nil {
            LoginView(isServerConfigured: ServiceConfiguration.configuredAPIBaseURL != nil)
        } else {
            switch profile {
            case .preparing:
                ProgressView("Opening your entries")
            case .ready:
                MainSplitView(modelContext: modelContext)
            case let .ownedByAnotherAccount(userId):
                LocalProfileConflictView(
                    unsyncedWork: try? UnsyncedLocalWork.count(in: modelContext),
                    deleteAndContinue: { replaceLocalProfile(with: userId) },
                    signOut: { Task { await appState.signOutKeepingLocalData() } }
                )
            case let .failed(_, message):
                LocalProfileFailureView(
                    message: message, retry: prepareLocalProfile,
                    signOut: { Task { await appState.signOutKeepingLocalData() } }
                )
            }
        }
    }

    private var isReady: Bool {
        guard let userId = authManager.session?.userId else { return false }
        return profile == .ready(userId: userId)
    }

    private func prepareLocalProfile() {
        guard let userId = authManager.session?.userId else {
            profile = .preparing
            return
        }
        do {
            guard try appState.activateLocalProfile(userId: userId) else {
                profile = .ownedByAnotherAccount(userId: userId)
                return
            }
            profile = .ready(userId: userId)
            syncManager.resumeAfterActivation()
        } catch {
            profile = .failed(userId: userId, message: ErrorText.message(for: error))
        }
    }

    private func replaceLocalProfile(with userId: String) {
        Task {
            do {
                try await appState.replaceLocalProfile(with: userId)
                prepareLocalProfile()
            } catch {
                errorReporter.report(error)
            }
        }
    }

#if RESONANCE_SCREENSHOTS
    private func prepareScreenshotModeIfNeeded() async {
        guard let scenario = ScreenshotScenario.current else {
            return
        }
        guard !didPrepareScreenshotData else {
            return
        }
        didPrepareScreenshotData = true

        if !scenario.requiresAuthenticatedSession {
            if authManager.session != nil {
                syncManager.invalidateProcessing()
                authManager.signOut()
            }
            return
        }

        do {
            try await authManager.signInForScreenshot(role: scenario.persona)
            try DemoDataManager(modelContext: modelContext).loadMockUniversityData(roleInCourse: scenario.roleInCourse)
            if scenario.isGuidedPracticeScreen {
                try GuidedPracticeScreenshotFixture.prepare(scenario: scenario, modelContext: modelContext)
                if scenario.needsOfflineGuidedPracticeState {
                    appState.networkMonitor.isOnline = false
                }
            }
        } catch {
            errorReporter.report(error)
        }
    }
#endif
}

/// Someone else's work is on this device. Nothing is deleted without saying what would be lost.
private struct LocalProfileConflictView: View {
    let unsyncedWork: UnsyncedLocalWork?
    let deleteAndContinue: () -> Void
    let signOut: () -> Void
    @State private var confirmsDeletion = false

    var body: some View {
        FlowPage {
            Text("This device holds the work of another account")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Entries and recordings of two people are never mixed. Sign out to leave everything as it is.")
            Notice(.problem, title: UnsyncedWorkText.title(for: unsyncedWork), message: UnsyncedWorkText.advice(for: unsyncedWork))
        } actions: {
            Button("Sign out", action: signOut).buttonStyle(.primaryAction)
            Button("Delete the data and continue", role: .destructive) { confirmsDeletion = true }
                .buttonStyle(.destructiveAction)
        }
        .confirmationDialog(
            "Delete the data of the other account?", isPresented: $confirmsDeletion, titleVisibility: .visible
        ) {
            Button("Delete for good", role: .destructive, action: deleteAndContinue)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: UnsyncedWorkText.title(for: unsyncedWork))
        }
    }
}

private struct LocalProfileFailureView: View {
    let message: String
    let retry: () -> Void
    let signOut: () -> Void

    var body: some View {
        FlowPage {
            Text("Your entries could not be opened")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Nothing has been deleted. Unlock the device and try again.")
            Text(verbatim: message).font(.footnote).foregroundStyle(AppTheme.soft).textSelection(.enabled)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.primaryAction)
            Button("Sign out", action: signOut).buttonStyle(.secondaryAction)
        }
    }
}
