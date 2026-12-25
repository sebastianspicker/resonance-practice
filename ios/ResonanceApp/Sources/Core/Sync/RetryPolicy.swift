import Foundation

// Defines bounded retry classification and backoff rules for synchronization failures.

/// Stateless retry policy for sync queue items.
///
/// Provides backoff delay calculation and terminal-error classification
/// so `SyncManager` does not embed retry logic inline.
struct RetryPolicy {
    let maxAttempts: Int

    init(maxAttempts: Int = 20) {
        self.maxAttempts = maxAttempts
    }

    /// Exponential back-off capped at 5 minutes: `min(2^retryCount, 300)`.
    func backoffDelay(retryCount: Int) -> TimeInterval {
        min(pow(2.0, Double(retryCount)), 300)
    }

    /// Returns `true` when the error is terminal, so the item should be
    /// marked failed immediately rather than retried.
    func isTerminal(_ error: Error) -> Bool {
        if let apiError = error as? APIError {
            return isTerminalAPIError(apiError)
        }
        if case SyncError.commandRetryable = error {
            return false
        }
        if case SyncError.localFileTemporarilyUnavailable = error {
            return false
        }
        if error is SyncError || error is FileStoreError {
            return true
        }
        if (error as NSError).domain == "SyncLocal", (error as NSError).code == 404 {
            return true
        }
        return false
    }

    // MARK: - Private helpers

    private func isTerminalAPIError(_ error: APIError) -> Bool {
        switch error.error.code {
        case "VALIDATION_ERROR",
             "ENTRY_LOCKED",
             "ENTRY_DELETED",
             "ENTRY_NOT_SUBMITTED",
             "ARTIFACTS_NOT_UPLOADED",
             "CONSENT_REQUIRED",
             "INVALID_TARGET",
             "NOT_FOUND",
             "ENTRY_NOT_FOUND",
             "ARTIFACT_NOT_FOUND",
             "COURSE_NOT_FOUND",
             "ID_CONFLICT",
             "STUDENT_ONLY",
             "TEACHER_ONLY",
             "ENTRY_ACCESS_DENIED",
             "COURSE_ACCESS_DENIED",
             "DEV_AUTH_LOCAL_ONLY",
             "AUTH_NOT_CONFIGURED",
             "INVALID_ROLE",
             "USER_NOT_FOUND",
             "UPLOAD_INVALID",
             "OPERATION_REUSED":
            return true
        default:
            return false
        }
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        precondition(size > 0)
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
