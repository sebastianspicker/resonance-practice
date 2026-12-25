import Foundation

/// Stable codes stored with failed work. The app shows a localized text for them, so no translated or
/// system-provided sentence ends up in the database.
enum SyncErrorCode {
    static let versionConflict = "VERSION_CONFLICT"
    static let recordingNotUploaded = "ARTIFACTS_NOT_UPLOADED"
    static let changeNotSent = "CHANGE_NOT_SENT"
    static let entryNotSynced = "ENTRY_NOT_SYNCED"
    static let fileMissing = "LOCAL_FILE_MISSING"
    static let fileUnreadable = "LOCAL_FILE_UNREADABLE"
    static let fileLocked = "LOCAL_FILE_LOCKED"
    static let invalidLocalData = "LOCAL_DATA_INVALID"
    static let offline = "OFFLINE"
    static let timeout = "TIMEOUT"
    static let network = "NETWORK"
    static let unknown = "UNKNOWN"

    static func code(for error: Error) -> String {
        switch error {
        case let error as APIError: error.error.code
        case let error as SyncError: code(for: error)
        case let error as URLError: code(for: error)
        case is FileStoreError: fileMissing
        default: (error as NSError).domain == "SyncLocal" ? fileMissing : unknown
        }
    }

    private static func code(for error: SyncError) -> String {
        switch error {
        case .payloadParseError, .unknownTaskType, .localFeedbackNotFound, .localCaptureMarkersNotFound,
             .invalidCommandBatchSize:
            invalidLocalData
        case .localFileNotFound: fileMissing
        case .localFileMetadataUnavailable: fileUnreadable
        case .localFileTemporarilyUnavailable: fileLocked
        case .invalidPresignUrl: network
        case .serverConflict: versionConflict
        case .missingServerVersion: entryNotSynced
        case let .commandRejected(code), let .commandRetryable(code): code
        }
    }

    private static func code(for error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: offline
        case .timedOut: timeout
        default: network
        }
    }
}
