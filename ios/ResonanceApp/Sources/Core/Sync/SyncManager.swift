import Combine
import Foundation
import os
import UIKit

@MainActor
final class SyncManager: ObservableObject {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "resonance", category: "SyncManager")
    let apiClient: APIClient
    let authManager: AuthManager
    let networkMonitor: NetworkMonitor
    let store: QueueStore
    let retryPolicy: RetryPolicy
    let taskExecutor: TaskExecutor
    let verifiedOwner: () throws -> String?

    var isProcessingQueue = false
    var needsAnotherQueuePass = false
    var activeProcessingTask: Task<Void, Never>?
    var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    var backgroundTaskGeneration: UUID?
    var processingGeneration = 0
    /// Off in capture builds, whose fixed content must never reach a server.
    var startsAutomatically = true
    /// How long related triggers are collected before a pass starts.
    let triggerDelay: Duration
    var scheduledPass: Task<Void, Never>?
    /// Set while the session cannot be renewed, so that passes the app starts itself do not hammer the server.
    var pausedUntil: Date?
    var connectivitySubscription: AnyCancellable?

    @Published var lastSyncedAt: Date?
    @Published var pendingQueueCount: Int = 0
    @Published var failedQueueCount: Int = 0
    @Published var conflictedEntryIDs: Set<String> = []

    init(
        composition: SyncManagerComposition,
        verifiedOwner: @escaping () throws -> String?,
        triggerDelay: Duration
    ) {
        self.authManager = composition.authManager
        self.apiClient = composition.apiClient
        self.networkMonitor = composition.networkMonitor
        self.store = composition.store
        self.retryPolicy = composition.retryPolicy
        self.taskExecutor = composition.taskExecutor
        self.verifiedOwner = verifiedOwner
        self.triggerDelay = triggerDelay
        updateQueueMetrics()
        observeConnectivity()
    }
}
