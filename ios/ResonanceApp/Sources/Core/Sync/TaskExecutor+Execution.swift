import Foundation

// Executes queued API commands and applies their authoritative server results to local records.

extension TaskExecutor {
    /// Executes the dedicated artifact-session path. All entry and feedback
    /// mutations are sent through the typed v1 command batch endpoint.
    /// `freshAccessToken` is asked again after the upload, because a long upload can outlive
    /// the access token captured before it. Returning nil (the owner signed out or changed)
    /// cancels the completion.
    func execute(
        item: SyncQueueItem,
        accessToken: String,
        freshAccessToken: (@MainActor () async -> String?)? = nil
    ) async throws {
        let (taskType, payload) = try taskTypeAndPayload(for: item)
        guard taskType == .syncArtifact else {
            throw SyncError.payloadParseError("Non-artifact work must be sent through sync commands")
        }
        try await executeSyncArtifact(
            item: item,
            payload: payload,
            accessToken: accessToken,
            freshAccessToken: freshAccessToken
        )
    }

    private func executeSyncArtifact(
        item: SyncQueueItem,
        payload: OutboxPayload,
        accessToken: String,
        freshAccessToken: (@MainActor () async -> String?)?
    ) async throws {
        guard let artifactId = payload.artifactID, !artifactId.isEmpty else {
            throw SyncError.payloadParseError("Sync payload is missing artifactId")
        }
        let artifact = try store.fetchArtifact(id: artifactId)
        let entry = try store.fetchEntry(id: artifact.entryId)
        let localFileURL = try FileStore.containedMediaURL(atPath: artifact.localPath)
        let filePreparation = try await prepareArtifactFile(artifactId: artifact.id, at: localFileURL)
        try Task.checkCancellation()
        // The submission of a lesson may have been taken back while its video was read.
        guard item.modelContext != nil, !item.isDeleted else { throw CancellationError() }
        let sessionBaseVersion = try artifactSessionBaseVersion(
            item: item,
            payload: payload,
            entry: entry
        )
        let session: ArtifactSessionCreateResponse
        do {
            session = try await apiClient.createArtifactSession(
                accessToken: accessToken,
                request: ArtifactSessionRequest(
                    operationId: item.id,
                    entryId: entry.id,
                    artifact: artifact,
                    sizeBytes: filePreparation.sizeBytes,
                    checksumSha256: filePreparation.checksumSha256,
                    // Videos of earlier app versions were confirmed with their entry.
                    consentConfirmedAt: artifact.type == .video
                        ? artifact.consentConfirmedAt ?? entry.consentConfirmedAt : nil,
                    baseVersion: sessionBaseVersion
                )
            )
        } catch let error as APIError {
            guard error.error.code == SyncErrorCode.versionConflict,
                  let currentVersion = error.error.currentVersion else { throw error }
            // The server compares versions only while it knows no session for this upload. A recording is
            // added to the entry and overwrites nothing, so the upload may start from the newer version.
            try storeBaseVersion(currentVersion, of: artifact.id, in: item)
            throw SyncError.commandRetryable(SyncErrorCode.versionConflict)
        } catch let error as URLError where Self.neverReachedServer(error) {
            // Without a session the upload can still be taken back.
            try storeBaseVersion(nil, of: artifact.id, in: item)
            throw error
        }
        try Task.checkCancellation()
        entry.adoptVersionAfterUpload(session.currentVersion)

        guard session.completed != true,
              session.artifact.uploadState != UploadState.uploaded.rawValue else {
            markArtifactUploaded(artifact)
            return
        }

        guard let uploadURLString = session.uploadUrl,
              let uploadURL = URL(string: uploadURLString),
              uploadURL.scheme != nil else {
            throw SyncError.invalidPresignUrl("Invalid presign URL for artifact \(artifactId)")
        }

        artifact.uploadState = .uploading
        artifact.syncPhase = .uploading
        store.save()

        try await uploadFile(
            url: uploadURL,
            fileURL: localFileURL,
            requiredHeaders: session.requiredHeaders ?? [:]
        )
        try Task.checkCancellation()
        artifact.syncPhase = .confirming
        store.save()

        var completionAccessToken = accessToken
        if let freshAccessToken {
            guard let token = await freshAccessToken() else { throw CancellationError() }
            completionAccessToken = token
        }
        try Task.checkCancellation()
        let completion = try await apiClient.completeArtifactSession(
            accessToken: completionAccessToken,
            sessionId: session.sessionId
        )
        try Task.checkCancellation()
        entry.adoptVersionAfterUpload(completion.currentVersion)
        markArtifactUploaded(artifact)
        // #lizard forgives: one linear job; its length is sequential steps, not mixed concerns
    }

    private func artifactSessionBaseVersion(
        item: SyncQueueItem,
        payload: OutboxPayload,
        entry: LocalPracticeEntry
    ) throws -> Int {
        if case let .artifact(artifactPayload) = payload, let persistedVersion = artifactPayload.baseVersion {
            return persistedVersion
        }
        let initialVersion = try baseVersion(for: entry)
        guard case let .artifact(artifactPayload) = payload else {
            throw SyncError.payloadParseError("Artifact sync payload is incompatible with its task")
        }
        try storeBaseVersion(initialVersion, of: artifactPayload.artifactId, in: item)
        return initialVersion
    }

    /// Errors that end a request before it is sent. A timeout or a lost connection leaves it open.
    private static func neverReachedServer(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed: true
        default: false
        }
    }

    private func storeBaseVersion(_ version: Int?, of artifactId: String, in item: SyncQueueItem) throws {
        let payload = OutboxPayload.artifact(.init(artifactId: artifactId, baseVersion: version))
        item.payloadJSON = try OutboxEnvelope(taskType: .syncArtifact, payload: payload).encodedJSON()
        store.save()
    }

    private func prepareArtifactFile(
        artifactId: String,
        at localFileURL: URL
    ) async throws -> MediaChecksum.FilePreparation {
        do {
            return try await MediaChecksum.prepare(for: localFileURL)
        } catch let error as SyncError {
            throw error
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            throw SyncError.localFileNotFound("Local file not found for artifact \(artifactId)")
        } catch let error where Self.isFileProtectedWhileLocked(error) {
            throw SyncError.localFileTemporarilyUnavailable(
                "Local file for artifact \(artifactId) is protected until the device is unlocked"
            )
        } catch {
            throw SyncError.localFileMetadataUnavailable(
                "Could not prepare local file for artifact \(artifactId): \(error.localizedDescription)"
            )
        }
    }

    private static func isFileProtectedWhileLocked(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == CocoaError.fileReadNoPermission.rawValue { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EPERM) || nsError.code == Int(EACCES) { return true }
        guard let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isFileProtectedWhileLocked(underlying)
    }

    private func markArtifactUploaded(_ artifact: LocalArtifact) {
        artifact.uploadState = .uploaded
        artifact.syncPhase = .uploaded
        store.save()
    }

    private func uploadFile(url: URL, fileURL: URL, requiredHeaders: [String: String]) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        for (header, value) in requiredHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        // The file cannot be read on a locked device, and the next attempt starts from the beginning.
        ScreenAwake.hold(.upload)
        defer { ScreenAwake.release(.upload) }
        let (_, response) = try await session.upload(for: request, fromFile: fileURL)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw URLError(.badServerResponse)
        }
    }
}
