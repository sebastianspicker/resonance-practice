import Foundation

// Implements ownership- and generation-guarded queue passes for the sync coordinator.

private struct CommandCollection {
    let candidates: [(item: SyncQueueItem, command: SyncCommand)]
    let handled: Set<String>
    let deferredItemIDs: Set<String>
}

@MainActor
extension SyncManager {
    /// Processes only work still owned by the authenticated profile and current generation.
    func process(items: [SyncQueueItem], ownerId: String, processingGeneration: Int) async {
        let commandItemIDs = await processCommandBatches(
            items,
            ownerId: ownerId,
            processingGeneration: processingGeneration
        )
        await processNonCommandItems(
            items,
            excluding: commandItemIDs,
            ownerId: ownerId,
            processingGeneration: processingGeneration
        )
    }

    private func processNonCommandItems(
        _ items: [SyncQueueItem],
        excluding commandItemIDs: Set<String>,
        ownerId: String,
        processingGeneration: Int
    ) async {
        for item in items {
            // A recording can be removed while an earlier one is still uploading.
            guard item.modelContext != nil else { continue }
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId), item.ownerId == ownerId else {
                return
            }
            guard !commandItemIDs.contains(item.id) else { continue }
            let shouldContinue = await processNonCommandItem(
                item,
                ownerId: ownerId,
                processingGeneration: processingGeneration
            )
            guard shouldContinue else { return }
        }
    }

    private func processNonCommandItem(
        _ item: SyncQueueItem,
        ownerId: String,
        processingGeneration: Int
    ) async -> Bool {
        guard let accessToken = await passAccessToken(
            ownerId: ownerId, processingGeneration: processingGeneration
        ) else {
            Self.logger.warning("Lost auth session mid-sync; aborting remaining items")
            return false
        }
        guard item.modelContext != nil else { return true }
        do {
            item.status = SyncStatus.processing.rawValue
            try await taskExecutor.execute(
                item: item,
                accessToken: accessToken,
                freshAccessToken: { [weak self] in
                    await self?.freshAccessToken(ownerId: ownerId)
                }
            )
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return false }
            guard item.modelContext != nil, !item.isDeleted else { return true }
            store.delete(item)
            return true
        } catch {
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return false }
            guard item.modelContext != nil, !item.isDeleted else { return true }
            if await deferForAccessTokenRejection(error, items: [item], rejectedToken: accessToken) {
                return false
            }
            return handleNonCommandFailure(error, item: item)
        }
    }

    /// Refreshes if needed and returns the access token while this pass is still current.
    func passAccessToken(ownerId: String, processingGeneration: Int) async -> String? {
        let isRenewed = await authManager.refreshIfNeeded()
        guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return nil }
        pausedUntil = isRenewed ? nil : Date().addingTimeInterval(60)
        return isRenewed ? authManager.session?.accessToken : nil
    }

    /// Refreshes if needed and returns the access token only while `ownerId` is still signed in.
    private func freshAccessToken(ownerId: String) async -> String? {
        await authManager.refreshIfNeeded()
        guard let session = authManager.session, session.userId == ownerId else { return nil }
        return session.accessToken
    }

    /// A rejected access token is recoverable: keep the work pending without spending a retry,
    /// refresh, and let the caller stop this pass. Only a rejected refresh token ends the session,
    /// which `AuthManager` decides. The refresh is forced only while the rejected token is still
    /// current, so a token another caller already rotated is not rotated again.
    private func deferForAccessTokenRejection(
        _ error: Error,
        items: [SyncQueueItem],
        rejectedToken: String
    ) async -> Bool {
        guard let apiError = error as? APIError, isAccessTokenRejection(apiError) else { return false }
        for item in items {
            item.queueStatus = .pending
            item.lastError = apiError.error.code
            item.nextAttemptAt = nil
            store.resetArtifactStateForRetryIfNeeded(item: item)
        }
        let isStillCurrent = authManager.session?.accessToken == rejectedToken
        let isRenewed = await authManager.refreshIfNeeded(force: isStillCurrent)
        pausedUntil = Date().addingTimeInterval(isRenewed ? 5 : 60)
        return true
    }

    private func handleNonCommandFailure(_ error: Error, item: SyncQueueItem) -> Bool {
        if let apiError = error as? APIError, isSessionBoundaryError(apiError) {
            item.status = SyncStatus.pending.rawValue
            item.lastError = apiError.error.code
            item.nextAttemptAt = nil
            authManager.signOut(revokingRemoteSession: false)
            return false
        }
        if Self.waitsForUnlock(error) {
            deferUntilUnlock(item, error: error)
            return false
        }
        item.retryCount += 1
        item.lastError = SyncErrorCode.code(for: error)
        if item.retryCount >= retryPolicy.maxAttempts || retryPolicy.isTerminal(error) {
            item.status = SyncStatus.failed.rawValue
            store.updateArtifactFailureIfNeeded(item: item)
            return true
        }
        item.status = SyncStatus.pending.rawValue
        item.nextAttemptAt = Date().addingTimeInterval(retryPolicy.backoffDelay(retryCount: item.retryCount))
        store.resetArtifactStateForRetryIfNeeded(item: item)
        return false
    }

    /// Sends command-compatible work in bounded batches. Media uploads retain
    /// their dedicated presigned-upload path and are handled by the loop above.
    func processCommandBatches(
        _ items: [SyncQueueItem],
        ownerId: String,
        processingGeneration: Int
    ) async -> Set<String> {
        let collected = collectCommands(items, ownerId: ownerId, processingGeneration: processingGeneration)
        var handled = collected.handled
        if !collected.deferredItemIDs.isEmpty {
            needsAnotherQueuePass = true
            handled.formUnion(collected.deferredItemIDs)
        }
        for batch in collected.candidates.chunked(into: 25) {
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return handled }
            guard let batchHandled = await processCommandBatch(
                batch,
                ownerId: ownerId,
                processingGeneration: processingGeneration
            ) else {
                // Another pass right away would ask with the same token and skip the pause.
                needsAnotherQueuePass = false
                // Access token rejected: stop sending batches this pass, and keep every command item
                // out of the non-command path.
                for pair in collected.candidates
                where pair.item.modelContext != nil && pair.item.queueStatus == .processing {
                    pair.item.queueStatus = .pending
                }
                return handled.union(collected.candidates.map(\.item.id))
            }
            handled.formUnion(batchHandled)
        }
        return handled
    }

    private func collectCommands(
        _ items: [SyncQueueItem],
        ownerId: String,
        processingGeneration: Int
    ) -> CommandCollection {
        var candidates: [(item: SyncQueueItem, command: SyncCommand)] = []
        var handled: Set<String> = []
        var entityIDsInWave: Set<String> = []
        var deferredItemIDs: Set<String> = []
        for item in items where isProcessingCurrent(processingGeneration, ownerId: ownerId) && item.ownerId == ownerId {
            do {
                if let entityID = try taskExecutor.commandEntityID(for: item), !entityIDsInWave.insert(entityID).inserted {
                    deferredItemIDs.insert(item.id)
                } else if let command = try taskExecutor.durableCommand(for: item) {
                    // From here on a new edit must not change this item any more.
                    item.queueStatus = .processing
                    candidates.append((item, command))
                }
            } catch {
                handleFailure(error, for: item)
                handled.insert(item.id)
            }
        }
        // The commands must be on disk before the server can see them.
        store.save()
        return CommandCollection(
            candidates: candidates,
            handled: handled,
            deferredItemIDs: deferredItemIDs
        )
    }

    /// Returns the handled item IDs, or nil when there is no usable access token and the pass should stop.
    private func processCommandBatch(
        _ batch: [(item: SyncQueueItem, command: SyncCommand)],
        ownerId: String,
        processingGeneration: Int
    ) async -> Set<String>? {
        guard let accessToken = await passAccessToken(
            ownerId: ownerId, processingGeneration: processingGeneration
        ) else { return nil }
        do {
            let response = try await apiClient.sendSyncCommands(
                accessToken: accessToken,
                commands: batch.map(\.command)
            )
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return [] }
            // Solving a conflict removes work that may just have been sent.
            let batch = batch.filter { $0.item.modelContext != nil }
            return applyCommandResults(response, batch: batch, ownerId: ownerId, processingGeneration: processingGeneration)
        } catch {
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId) else { return [] }
            let batch = batch.filter { $0.item.modelContext != nil }
            if await deferForAccessTokenRejection(
                error, items: batch.map(\.item), rejectedToken: accessToken
            ) {
                return nil
            }
            for pair in batch { handleFailure(error, for: pair.item) }
            return Set(batch.map { $0.item.id })
        }
    }

    private func applyCommandResults(
        _ response: SyncCommandsResponse,
        batch: [(item: SyncQueueItem, command: SyncCommand)],
        ownerId: String,
        processingGeneration: Int
    ) -> Set<String> {
        let results = Dictionary(uniqueKeysWithValues: response.results.map { ($0.operationId, $0) })
        var handled: Set<String> = []
        for pair in batch {
            guard isProcessingCurrent(processingGeneration, ownerId: ownerId), pair.item.ownerId == ownerId else {
                return handled
            }
            guard let result = results[pair.item.id] else {
                handleFailure(SyncError.commandRetryable("Missing result for \(pair.item.id)."), for: pair.item)
                handled.insert(pair.item.id)
                continue
            }
            do {
                switch try taskExecutor.apply(result, for: pair.item) {
                case .finished:
                    store.delete(pair.item)
                case let .sendAgain(payload):
                    try store.replace(pair.item, with: payload)
                    needsAnotherQueuePass = true
                }
                // One save, so the result and the removal of its item cannot be separated by a crash.
                store.save()
            } catch {
                handleFailure(error, for: pair.item)
            }
            handled.insert(pair.item.id)
        }
        return handled
    }

    private func handleFailure(_ error: Error, for item: SyncQueueItem) {
        if Self.waitsForUnlock(error) {
            deferUntilUnlock(item, error: error)
            return
        }
        item.retryCount += 1
        item.lastError = SyncErrorCode.code(for: error)
        if item.retryCount >= retryPolicy.maxAttempts || retryPolicy.isTerminal(error) {
            item.queueStatus = .failed
            store.updateArtifactFailureIfNeeded(item: item)
        } else {
            item.queueStatus = .pending
            item.nextAttemptAt = Date().addingTimeInterval(retryPolicy.backoffDelay(retryCount: item.retryCount))
            store.resetArtifactStateForRetryIfNeeded(item: item)
        }
    }

    /// A locked device is not a failed attempt: the file becomes readable again after unlock.
    private static func waitsForUnlock(_ error: Error) -> Bool {
        if case SyncError.localFileTemporarilyUnavailable = error { return true }
        return false
    }

    /// Retries once a minute without using up the retry budget.
    private func deferUntilUnlock(_ item: SyncQueueItem, error: Error) {
        item.lastError = SyncErrorCode.code(for: error)
        item.queueStatus = .pending
        item.nextAttemptAt = Date().addingTimeInterval(60)
        store.resetArtifactStateForRetryIfNeeded(item: item)
    }

    /// The access token was rejected; a refresh can recover the session.
    private func isAccessTokenRejection(_ error: APIError) -> Bool {
        AuthManager.accessTokenRejectionCodes.contains(error.error.code)
    }

    /// The refresh token or account is gone; the session cannot recover.
    private func isSessionBoundaryError(_ error: APIError) -> Bool {
        AuthManager.refreshRejectionCodes.contains(error.error.code)
    }

    func finishQueuePass(_ items: [SyncQueueItem]) {
        if items.contains(where: { $0.isDeleted || $0.modelContext == nil }) { lastSyncedAt = Date() }
        store.save()
        updateQueueMetrics()
        // A capped ready window may leave FIFO work behind it. Continue inside
        // this processing session so a separate lifecycle event is not required.
        if items.count == QueueStore.maxReadyWindow { needsAnotherQueuePass = true }
    }

    func updateQueueMetrics() {
        let (pending, failed) = store.counts(ownerId: authorizedOwner())
        pendingQueueCount = pending
        failedQueueCount = failed
        conflictedEntryIDs = store.conflictedEntryIDs(ownerId: authorizedOwner())
    }

    func authorizedOwner() -> String? {
        guard let sessionUserId = authManager.session?.userId,
              !sessionUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let storedOwner = try? verifiedOwner(),
              storedOwner == sessionUserId else { return nil }
        return sessionUserId
    }

    func isProcessingCurrent(_ generation: Int, ownerId: String) -> Bool {
        processingGeneration == generation && authorizedOwner() == ownerId
    }
}
